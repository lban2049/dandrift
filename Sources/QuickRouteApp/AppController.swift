import AppKit
import Foundation
@preconcurrency import KeyboardShortcuts
import Observation
import QuickRouteCapture
import QuickRouteCore
import SwiftUI
import UniformTypeIdentifiers

/// `QuickRouteApp` 主应用协调器：负责服务装配、全局热键响应、悬浮窗调度与 M2 模拟分发闭环。
@MainActor
@Observable
final class AppController {
    static let shared = AppController()

    let keychainStore: KeychainStore
    let configStore: ConfigStore
    let retryQueueStore: RetryQueueStore
    let tempMediaStore: TempMediaStore
    let screenshotService: ScreenshotService
    let clipboardService: ClipboardService
    let permissionManager: PermissionManager
    let panelState: CapturePanelState

    private(set) var appSettings: AppSettings
    private(set) var destinations: [DestinationConfig]
    private(set) var storedRetryCount: Int = 0
    private(set) var recentReceipts: [RecentReceiptRecord] = []
    private(set) var lastReceivedCallbackURL: URL?

    var permissionGuidanceMessage: String?
    var transientToastMessage: String?
    var lightboxImage: AttachmentImage?

    var displayPendingRetryCount: Int {
        max(panelState.pendingRetryCount, storedRetryCount)
    }

    var configDirectoryPath: String {
        configStore.directoryURL.path
    }

    private var hasBootstrapped = false
    private var bootstrapTask: Task<Void, Never>?
    private var isCapturingScreenshot = false
    private var panelWindow: CapturePanelWindow?
    private var settingsWindow: NSWindow?
    private var toastTask: Task<Void, Never>?
    private var autoCloseTask: Task<Void, Never>?
    private var appActiveObserver: NSObjectProtocol?

    init() {
        let keychain = KeychainStore()
        let configStore = ConfigStore(keychain: keychain)
        let retryQueueStore = RetryQueueStore()
        let tempMediaStore = TempMediaStore()
        let initialSettings = AppSettings()

        self.keychainStore = keychain
        self.configStore = configStore
        self.retryQueueStore = retryQueueStore
        self.tempMediaStore = tempMediaStore
        self.screenshotService = ScreenshotService(tempMediaStore: tempMediaStore)
        self.clipboardService = ClipboardService()
        self.permissionManager = PermissionManager()
        self.appSettings = initialSettings
        self.destinations = []
        self.panelState = CapturePanelState(
            destinations: [],
            settings: initialSettings,
            retryQueueStore: retryQueueStore
        )
    }

    // MARK: - Lifecycle & Bootstrap

    /// 启动初始化：注册双全局热键、预置默认演示出口并恢复本地草稿。
    func bootstrapIfNeeded() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        registerGlobalHotkeys()
        observeApplicationActivation()

        bootstrapTask = Task { [weak self] in
            guard let self else { return }
            await self.loadInitialConfigurationAndDraft()
        }
    }

    /// 记录通过 `quickroute://` 传入的外部回调 URL（供 M3 OAuth 接入复用）。
    func handleIncomingURLs(_ urls: [URL]) {
        guard let first = urls.first(where: { $0.scheme?.lowercased() == "quickroute" }) else {
            return
        }
        lastReceivedCallbackURL = first
        showToast("已接收回调：\(first.host ?? "oauth")")
    }

    /// 退出应用前冲刷防抖草稿落盘。
    func prepareForTermination() {
        autoCloseTask?.cancel()
        toastTask?.cancel()
        Task {
            await panelState.flushPendingDraftSave()
        }
    }

    // MARK: - Hotkey & Menu Actions

    /// 处理文字捕捉全局热键（打开/聚焦；已显示且聚焦时隐藏并保留草稿）。
    func handleTextCaptureHotkey() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.ensureBootstrappedReady()

            if let window = self.panelWindow, window.isVisible {
                if window.isKeyWindow {
                    self.hidePanelPreservingDraft()
                } else {
                    self.showAndFocusPanel(forceNewSession: false)
                }
            } else {
                self.openTextCapture()
            }
        }
    }

    /// 从菜单栏或快捷键打开文字捕捉悬浮窗。
    func openTextCapture() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.ensureBootstrappedReady()

            if case .allSucceeded = self.panelState.phase {
                self.autoCloseTask?.cancel()
                await self.panelState.confirmDiscard()
            }

            let shouldBeginFreshSession = self.panelState.isClosed || !self.panelState.hasContent
            self.showAndFocusPanel(forceNewSession: shouldBeginFreshSession)
        }
    }

    /// 处理截图捕捉快捷键或点击 `[+ 截图]`：未授权时引导授权；已显示时先隐藏再截图追加。
    func triggerScreenshotCapture() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.ensureBootstrappedReady()
            await self.performInteractiveScreenshotCapture()
        }
    }

    /// 打开 M2 轻量设置与权限窗口（`Cmd+,` 或菜单栏入口）。
    func openSettingsWindow() {
        permissionManager.refresh()

        if let window = panelWindow, window.isVisible, !panelState.hasContent {
            hidePanelPreservingDraft()
        }

        let window = ensureSettingsWindow()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func revealConfigDirectoryInFinder() {
        let dirURL = configStore.directoryURL
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([dirURL])
    }

    func refreshPermissionAndClearNoticeIfGranted() {
        if permissionManager.refresh() {
            permissionGuidanceMessage = nil
            showToast("屏幕录制权限已就绪")
        }
    }

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        var updated = appSettings
        mutate(&updated)
        appSettings = updated
        panelState.beginNewSession(destinations: destinations, settings: updated)
        persistSettingsAsync(updated)
    }

    // MARK: - Panel Actions

    func toggleDestination(id: UUID) {
        panelState.toggleDestination(id: id)
        syncSelectionSettingsFromPanel()
    }

    func toggleDestination(shortcutNumber: Int) {
        panelState.toggleDestination(shortcutNumber: shortcutNumber)
        syncSelectionSettingsFromPanel()
    }

    @discardableResult
    func removeLastImage() -> Bool {
        guard let removed = panelState.removeLastImage() else {
            return false
        }
        cleanupUnreferencedTempFileAsync(removed.localURL)
        return true
    }

    func removeImage(id: UUID) {
        let targetURL = panelState.images.first(where: { $0.id == id })?.localURL
        panelState.removeImage(id: id)
        if let targetURL {
            cleanupUnreferencedTempFileAsync(targetURL)
        }
    }

    func handleEscapeInPanel() {
        if lightboxImage != nil {
            lightboxImage = nil
            return
        }

        if case .allSucceeded = panelState.phase {
            autoCloseTask?.cancel()
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.panelState.confirmDiscard()
                self.hidePanelWindow()
            }
            return
        }

        panelState.handleEscape()
        if panelState.isClosed {
            hidePanelWindow()
        }
    }

    func confirmDiscardDraft() {
        let imageURLs = panelState.images.map(\.localURL)
        autoCloseTask?.cancel()
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.panelState.confirmDiscard()
            self.hidePanelWindow()
            await self.cleanupUnreferencedTempFiles(imageURLs)
        }
    }

    func stashFailedToQueueAndClose() {
        autoCloseTask?.cancel()
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.panelState.stashToQueueAndClose()
            self.hidePanelWindow()
        }
    }

    func copyBackupToClipboard() {
        let firstImageURL = panelState.images.first?.localURL
        do {
            try clipboardService.writeTextAndImage(text: panelState.text, imageURL: firstImageURL)
            if firstImageURL != nil {
                showToast("已复制正文与首图到剪贴板")
            } else {
                showToast("已复制正文到剪贴板")
            }
        } catch {
            showToast("复制失败：\(error.localizedDescription)")
        }
    }

    func copyImageToClipboard(_ image: AttachmentImage) {
        do {
            try clipboardService.writeImage(at: image.localURL)
            showToast("已复制图片到剪贴板")
        } catch {
            showToast("复制图片失败：\(error.localizedDescription)")
        }
    }

    /// 优先尝试粘贴剪贴板图片；若剪贴板无图则返回 `false` 交给系统粘贴文本。
    @discardableResult
    func pasteImageFromClipboardIfAvailable() -> Bool {
        let imageDatas = clipboardService.readImages()
        guard !imageDatas.isEmpty else {
            return false
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.appendImageDatas(imageDatas)
        }
        return true
    }

    func pastePlainTextIntoFocusedEditor() {
        guard let plainText = clipboardService.readText(), !plainText.isEmpty,
              let window = panelWindow,
              let textView = window.firstResponder as? QuickRouteTextView else {
            return
        }
        textView.insertPlainText(plainText)
    }

    func importDroppedImageFile(at url: URL) async {
        guard url.isFileURL else { return }
        let ext = url.pathExtension.lowercased()
        if let utType = UTType(filenameExtension: ext), !utType.conforms(to: .image) {
            return
        }
        guard let data = try? Data(contentsOf: url), NSImage(data: data) != nil else {
            return
        }
        await appendImageDatas([data], preferredFileName: url.lastPathComponent)
    }

    func importDroppedImageData(_ data: Data) async {
        guard NSImage(data: data) != nil else { return }
        await appendImageDatas([data])
    }

    /// M2 模拟发送流程：驱动 `CapturePanelState` 的 submitting -> allSucceeded 状态流转并清理临时图。
    func submitPanel() {
        guard panelState.isSubmittable else { return }
        let targets = panelState.destinationsToDispatch
        guard !targets.isEmpty else { return }

        autoCloseTask?.cancel()
        syncSelectionSettingsFromPanel()
        panelState.beginSubmitting()

        let currentImages = panelState.images
        let destinationMap = Dictionary(uniqueKeysWithValues: panelState.destinations.map { ($0.id, $0) })

        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .milliseconds(320))

            var results: [UUID: Result<PublishReceipt, AdapterError>] = [:]
            var newRecords: [RecentReceiptRecord] = []
            let now = Date()

            for id in targets {
                guard let config = destinationMap[id] else { continue }
                let status = Self.simulatedPublishStatus(for: config, hasImages: !currentImages.isEmpty)
                let receipt = PublishReceipt(destinationID: id, status: status, finishedAt: now)
                results[id] = .success(receipt)
                newRecords.append(
                    RecentReceiptRecord(
                        destinationID: id,
                        destinationName: config.name,
                        status: status,
                        finishedAt: now
                    )
                )
            }

            let imageURLs = currentImages.map(\.localURL)
            await self.panelState.applyPublishResults(results, pendingRetryCount: self.storedRetryCount)
            self.appendRecentReceipts(newRecords)

            if case .allSucceeded = self.panelState.phase {
                await self.cleanupUnreferencedTempFiles(imageURLs)
                self.scheduleAutoCloseAfterSuccess()
            }
        }
    }

    func focusPanelEditor() {
        panelWindow?.focusTextEditor()
    }

    func syncPanelSize() {
        panelWindow?.updateSizePreservingTopEdge()
    }

    // MARK: - Private Flows

    private func registerGlobalHotkeys() {
        KeyboardShortcuts.onKeyUp(for: .textCapture) {
            Task { @MainActor in
                AppController.shared.handleTextCaptureHotkey()
            }
        }
        KeyboardShortcuts.onKeyUp(for: .screenshotCapture) {
            Task { @MainActor in
                AppController.shared.triggerScreenshotCapture()
            }
        }
    }

    private func observeApplicationActivation() {
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                AppController.shared.permissionManager.refresh()
            }
        }
    }

    private func ensureBootstrappedReady() async {
        bootstrapIfNeeded()
        await bootstrapTask?.value
    }

    private func loadInitialConfigurationAndDraft() async {
        let configExists = FileManager.default.fileExists(atPath: configStore.configFileURL.path)
        var loadedConfig = (try? await configStore.load()) ?? StoredConfiguration()

        if !configExists || loadedConfig.destinations.isEmpty {
            loadedConfig.destinations = Self.defaultDemoDestinations()
            loadedConfig = (try? await configStore.save(loadedConfig)) ?? loadedConfig
        }

        self.appSettings = loadedConfig.settings
        self.destinations = loadedConfig.destinations
        self.storedRetryCount = (try? await retryQueueStore.loadRetryItems().count) ?? 0

        self.panelState.beginNewSession(
            destinations: loadedConfig.destinations,
            settings: loadedConfig.settings
        )
        await self.panelState.restoreDraft()
    }

    private func performInteractiveScreenshotCapture() async {
        guard !isCapturingScreenshot else { return }
        isCapturingScreenshot = true
        defer { isCapturingScreenshot = false }

        permissionManager.refresh()
        if !permissionManager.hasScreenRecordingAccess {
            let granted = permissionManager.requestScreenRecordingAccess()
            if !granted {
                permissionGuidanceMessage = "未授予「屏幕录制」权限，无法框选截图；仍可输入文字或 Cmd+V 贴图。"
                let shouldBeginFresh = panelState.isClosed || !panelState.hasContent
                showAndFocusPanel(forceNewSession: shouldBeginFresh)
                return
            }
        }

        let wasVisible = panelWindow?.isVisible ?? false
        let hadContent = panelState.hasContent

        if wasVisible {
            await panelState.flushPendingDraftSave()
            hidePanelWindow()
            try? await Task.sleep(for: .milliseconds(120))
        }

        do {
            let result = try await screenshotService.captureInteractive()
            switch result {
            case let .captured(image):
                if case .allSucceeded = panelState.phase {
                    autoCloseTask?.cancel()
                    await panelState.confirmDiscard()
                }
                let shouldBeginFresh = (!wasVisible && !hadContent) || panelState.isClosed
                if shouldBeginFresh {
                    panelState.beginNewSession(destinations: destinations, settings: appSettings)
                }
                let added = panelState.addImage(image)
                if !added {
                    await cleanupUnreferencedTempFiles([image.localURL])
                }
                permissionGuidanceMessage = nil
                showAndFocusPanel(forceNewSession: false)

            case .cancelled:
                // 取消截图时不弹出空浮窗；仅在原面板已有草稿时恢复显示
                if wasVisible && hadContent {
                    showAndFocusPanel(forceNewSession: false)
                }
            }
        } catch {
            if wasVisible && hadContent {
                showAndFocusPanel(forceNewSession: false)
            }
            showToast(error.localizedDescription)
        }
    }

    private func appendImageDatas(_ datas: [Data], preferredFileName: String? = nil) async {
        for data in datas {
            guard let url = try? await tempMediaStore.saveTemporaryImage(
                data: data,
                fileExtension: "png",
                preferredFileName: preferredFileName
            ) else {
                continue
            }

            let attachment = AttachmentImage(
                localURL: url,
                mimeType: "image/png",
                createdAt: Date()
            )
            let added = panelState.addImage(attachment)
            if !added {
                await cleanupUnreferencedTempFiles([url])
                break
            }
        }
    }

    private func showAndFocusPanel(forceNewSession: Bool) {
        if forceNewSession {
            panelState.beginNewSession(destinations: destinations, settings: appSettings)
        }
        let window = ensurePanelWindow()
        window.presentAndFocus()
    }

    private func hidePanelPreservingDraft() {
        autoCloseTask?.cancel()
        if case .allSucceeded = panelState.phase {
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.panelState.confirmDiscard()
                self.hidePanelWindow()
            }
            return
        }

        Task {
            await panelState.flushPendingDraftSave()
        }
        hidePanelWindow()
    }

    private func hidePanelWindow() {
        lightboxImage = nil
        panelWindow?.orderOut(nil)
    }

    private func ensurePanelWindow() -> CapturePanelWindow {
        let actions = makeWindowKeyActions()
        if let existing = panelWindow {
            existing.updateActions(actions)
            return existing
        }

        let contentView = CapturePanelView(controller: self)
        let window = CapturePanelWindow(rootView: contentView, keyActions: actions)
        self.panelWindow = window
        return window
    }

    private func makeWindowKeyActions() -> CapturePanelWindow.KeyActions {
        CapturePanelWindow.KeyActions(
            onEscape: { [weak self] in
                self?.handleEscapeInPanel()
            },
            onSubmit: { [weak self] in
                self?.submitPanel()
            },
            onToggleDestination: { [weak self] number in
                self?.toggleDestination(shortcutNumber: number)
            },
            onRemoveLastImage: { [weak self] in
                self?.removeLastImage() ?? false
            },
            onCopyBackup: { [weak self] in
                self?.copyBackupToClipboard()
            },
            onOpenSettings: { [weak self] in
                self?.openSettingsWindow()
            },
            onPasteImageIfAvailable: { [weak self] in
                self?.pasteImageFromClipboardIfAvailable() ?? false
            },
            onPastePlainText: { [weak self] in
                self?.pastePlainTextIntoFocusedEditor()
            },
            onResignKey: { [weak self] in
                guard let self else { return }
                self.panelState.handleClickOutside()
                if self.panelState.isClosed {
                    self.hidePanelWindow()
                }
            },
            isLightboxOpen: { [weak self] in
                self?.lightboxImage != nil
            },
            onCloseLightbox: { [weak self] in
                self?.lightboxImage = nil
            }
        )
    }

    private func ensureSettingsWindow() -> NSWindow {
        if let existing = settingsWindow {
            return existing
        }

        let hosting = NSHostingController(rootView: SettingsView(controller: self))
        let window = NSWindow(contentViewController: hosting)
        window.title = "QuickRoute 设置与权限"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.center()
        self.settingsWindow = window
        return window
    }

    private func syncSelectionSettingsFromPanel() {
        appSettings = panelState.settings
        persistSettingsAsync(panelState.settings)
    }

    private func persistSettingsAsync(_ settings: AppSettings) {
        Task {
            try? await configStore.saveSettings(settings)
        }
    }

    private func scheduleAutoCloseAfterSuccess() {
        autoCloseTask?.cancel()
        autoCloseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled, let self else { return }
            if case .allSucceeded = self.panelState.phase {
                await self.panelState.confirmDiscard()
                self.hidePanelWindow()
            }
        }
    }

    private func cleanupUnreferencedTempFileAsync(_ url: URL) {
        Task {
            await cleanupUnreferencedTempFiles([url])
        }
    }

    private func cleanupUnreferencedTempFiles(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        var referenced = (try? await retryQueueStore.allReferencedMediaURLs()) ?? []
        for activeImage in panelState.images {
            referenced.insert(activeImage.localURL.resolvingSymlinksInPath().standardizedFileURL)
        }
        try? await tempMediaStore.cleanupTemporaryFiles(
            urls,
            referencedURLs: referenced,
            cleanupEnabled: appSettings.cleanupTempMediaOnSuccess
        )
    }

    private func appendRecentReceipts(_ newRecords: [RecentReceiptRecord]) {
        guard !newRecords.isEmpty else { return }
        recentReceipts.insert(contentsOf: newRecords, at: 0)
        if recentReceipts.count > 10 {
            recentReceipts = Array(recentReceipts.prefix(10))
        }
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        transientToastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled, let self else { return }
            self.transientToastMessage = nil
        }
    }

    private static func simulatedPublishStatus(
        for config: DestinationConfig,
        hasImages: Bool
    ) -> PublishStatus {
        switch config.kind {
        case .markdown:
            return .published(remoteURL: nil)
        case .flomo:
            if hasImages {
                return .warning(message: "M2 模拟：flomo 仅发送文字")
            }
            return .published(remoteURL: nil)
        case .x:
            return .handedOff(message: "M2 模拟：已准备发帖")
        case .jike:
            return .handedOff(message: "M2 模拟：文案已复制")
        case .customWebhook:
            return .published(remoteURL: nil)
        }
    }

    private static func defaultDemoDestinations() -> [DestinationConfig] {
        [
            DestinationConfig(
                kind: .markdown,
                name: "Markdown",
                isEnabled: true,
                isPublicChannel: false,
                sortOrder: 0,
                settings: .markdown(MarkdownDestinationSettings())
            ),
            DestinationConfig(
                kind: .flomo,
                name: "flomo",
                isEnabled: true,
                isPublicChannel: false,
                sortOrder: 1,
                settings: .flomo(FlomoDestinationSettings())
            ),
            DestinationConfig(
                kind: .x,
                name: "X",
                isEnabled: true,
                isPublicChannel: true,
                sortOrder: 2,
                settings: .x(XDestinationSettings())
            ),
            DestinationConfig(
                kind: .jike,
                name: "即刻",
                isEnabled: true,
                isPublicChannel: true,
                sortOrder: 3,
                settings: .jike(JikeDestinationSettings())
            )
        ]
    }
}
