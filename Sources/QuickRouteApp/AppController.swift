import AppKit
import Foundation
@preconcurrency import KeyboardShortcuts
import Observation
import QuickRouteAdapters
import QuickRouteCapture
import QuickRouteCore
import SwiftUI
import UniformTypeIdentifiers

/// 基于 `NSWorkspace.shared.open` 的外部链接与本地文件打开器。
struct SystemWorkspaceOpener: WorkspaceOpening {
    @discardableResult
    func open(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }
}

/// `P5` 设置窗口单层导航目标。
enum SettingsSelection: Hashable {
    case general
    case mediaHosting
    case agentAccess
    case permissionsAndAbout
    case destination(UUID)
}

/// `~/.local/bin/dandrift` CLI 软链安装状态。
enum CLISymlinkInstallState: Equatable {
    case installedCurrent
    case installedOtherTarget
    case notInstalled
    case conflictRegularFile
}

/// `QuickRouteApp` 主应用协调器：负责服务装配、全局热键响应、悬浮窗调度与真实多出口分发闭环。
@MainActor
@Observable
final class AppController {
    static let shared = AppController()

    let environment: QuickRouteEnvironment
    let keychainStore: KeychainStore
    let configStore: ConfigStore
    let retryQueueStore: RetryQueueStore
    let tempMediaStore: TempMediaStore
    let httpTransport: URLSessionHTTPTransport
    let screenshotService: ScreenshotService
    let screenFrameCapturer: any ScreenFrameCapturing
    let windowListProvider: any WindowListProviding
    let screenshotExportService: ScreenshotExportService
    let clipboardService: ClipboardService
    let workspaceOpener: SystemWorkspaceOpener
    let permissionManager: PermissionManager
    let launchAtLoginManager: any LaunchAtLoginManaging
    let launchAtLoginState: LaunchAtLoginState
    private(set) var adapterRegistry: AdapterRegistry
    let coordinator: PublishCoordinator
    let panelState: CapturePanelState

    private(set) var appSettings: AppSettings
    private(set) var destinations: [DestinationConfig]
    private(set) var isMediaHostConfigured: Bool = false
    private(set) var storedRetryCount: Int = 0
    private(set) var pendingRetryItems: [PendingRetryItem] = []
    private(set) var activePendingRetryItem: PendingRetryItem?
    private(set) var retryingQueueItemIDs: Set<UUID> = []
    private(set) var recentReceipts: [RecentReceiptRecord] = []
    private(set) var lastWarningNotices: [String] = []
    private(set) var lastReceivedCallbackURL: URL?
    private(set) var isAgentSocketRunning: Bool = false
    private(set) var agentSocketErrorMessage: String?
    private(set) var cliSymlinkInstallState: CLISymlinkInstallState = .notInstalled

    var permissionGuidanceMessage: String?
    var transientToastMessage: String?
    var isImagePreviewOpen: Bool = false
    var imagePreviewState = ImagePreviewZoomState()
    var isQueuePopoverPresented: Bool = false
    var requestedSettingsSelection: SettingsSelection?

    var currentPreviewImage: AttachmentImage? {
        guard let currentID = imagePreviewState.currentImageID else {
            return nil
        }
        return panelState.images.first(where: { $0.id == currentID })
    }

    var displayPendingRetryCount: Int {
        storedRetryCount
    }

    var configDirectoryPath: String {
        configStore.directoryURL.path
    }

    var cachesDirectoryPath: String {
        tempMediaStore.tmpDirectory.deletingLastPathComponent().path
    }

    var runtimeBundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? environment.bundleIdentifier
    }

    var agentSocketPath: String {
        environment.agentSocketURL().path
    }

    var bundledCLIExecutablePath: String {
        let helperURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/dandrift", isDirectory: false)
        if FileManager.default.isExecutableFile(atPath: helperURL.path) {
            return helperURL.path
        }
        if let sibling = Bundle.main.executableURL?
            .deletingLastPathComponent()
            .appendingPathComponent("dandrift", isDirectory: false),
           FileManager.default.isExecutableFile(atPath: sibling.path) {
            return sibling.path
        }
        return helperURL.path
    }

    var isBundledCLIExecutableAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: bundledCLIExecutablePath)
    }

    var installedCLISymlinkPath: String {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".local/bin/dandrift", isDirectory: false)
            .path
    }

    private var hasBootstrapped = false
    private var bootstrapTask: Task<Void, Never>?
    private var isCapturingScreenshot = false
    private var panelWindow: CapturePanelWindow?
    private var imagePreviewWindow: ImagePreviewWindow?
    private var settingsWindow: NSWindow?
    private var queueWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private let screenshotOverlayController = ScreenshotOverlayController()
    private let screenshotFeedbackHUD = ScreenshotFeedbackHUD()
    private let xOAuthSessionController = XOAuthSessionController()
    private let jikeWebSessionLoginController = JikeWebSessionLoginController()
    private let xTokenRefreshCoordinator = XTokenRefreshCoordinator()
    private let jikeTokenRefreshCoordinator = JikeTokenRefreshCoordinator()
    private let agentSocketController = AgentSocketController()
    @ObservationIgnored
    private lazy var jikeTopicSuggestionCoordinator = JikeTopicSuggestionCoordinator(
        panelState: panelState
    ) { [weak self] destination, content, limit in
        guard let self else {
            return []
        }
        return try await self.fetchJikeDraftSuggestions(
            for: destination,
            content: content,
            limit: limit
        )
    }
    private var toastTask: Task<Void, Never>?
    private var autoCloseTask: Task<Void, Never>?
    private var appActiveObserver: NSObjectProtocol?

    init(
        environment: QuickRouteEnvironment = .current,
        launchAtLoginManager: any LaunchAtLoginManaging = SystemLaunchAtLoginManager()
    ) {
        let keychain = KeychainStore(service: environment.keychainService)
        let configStore = ConfigStore(
            directoryURL: environment.applicationSupportDirectoryURL(),
            keychain: keychain
        )
        let retryQueueStore = RetryQueueStore(
            directoryURL: environment.applicationSupportDirectoryURL()
        )
        let tempMediaStore = TempMediaStore(
            tmpDirectory: environment.tmpMediaDirectoryURL(),
            retryDirectory: environment.retryMediaDirectoryURL()
        )
        let httpTransport = URLSessionHTTPTransport()
        let clipboardService = ClipboardService()
        let workspaceOpener = SystemWorkspaceOpener()
        let initialSettings = AppSettings()
        let initialMediaHost = R2MediaHost(
            settings: initialSettings.mediaHosting,
            keychain: keychain,
            httpTransport: httpTransport
        )
        let initialMediaHostReady = initialMediaHost.isConfigured

        let xTokenRefreshCoordinator = XTokenRefreshCoordinator()
        let jikeTokenRefreshCoordinator = JikeTokenRefreshCoordinator()
        let dependencies = AdapterDependencies(
            keychain: keychain,
            httpTransport: httpTransport,
            clipboard: clipboardService,
            workspace: workspaceOpener,
            mediaHost: initialMediaHost,
            xTokenRefreshCoordinator: xTokenRefreshCoordinator,
            jikeTokenRefreshCoordinator: jikeTokenRefreshCoordinator
        )
        let adapterRegistry = AdapterRegistry(dependencies: dependencies)
        let coordinator = PublishCoordinator(
            adapters: [],
            retryQueueStore: retryQueueStore,
            tempMediaStore: tempMediaStore
        )

        self.environment = environment
        self.keychainStore = keychain
        self.configStore = configStore
        self.retryQueueStore = retryQueueStore
        self.tempMediaStore = tempMediaStore
        self.httpTransport = httpTransport
        self.screenshotService = ScreenshotService(tempMediaStore: tempMediaStore)
        self.screenFrameCapturer = ScreenCaptureKitFrameCapturer()
        self.windowListProvider = CGWindowListProvider()
        self.screenshotExportService = ScreenshotExportService(
            tempMediaStore: tempMediaStore,
            clipboardService: clipboardService
        )
        self.clipboardService = clipboardService
        self.workspaceOpener = workspaceOpener
        self.permissionManager = PermissionManager()
        self.launchAtLoginManager = launchAtLoginManager
        self.launchAtLoginState = LaunchAtLoginState(manager: launchAtLoginManager)
        self.adapterRegistry = adapterRegistry
        self.coordinator = coordinator
        self.appSettings = initialSettings
        self.destinations = []
        self.isMediaHostConfigured = initialMediaHostReady
        self.panelState = CapturePanelState(
            destinations: [],
            settings: initialSettings,
            retryQueueStore: retryQueueStore,
            isMediaHostConfigured: initialMediaHostReady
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

    /// 记录通过 `quickroute://` 或 `quickroute-dev://` 传入的外部回调 URL（供 OAuth 接入复用）。
    func handleIncomingURLs(_ urls: [URL]) {
        guard let first = urls.first(where: {
            guard let scheme = $0.scheme?.lowercased() else { return false }
            return scheme == "quickroute" || scheme == "quickroute-dev"
        }) else {
            return
        }
        lastReceivedCallbackURL = first
        showToast("已接收回调：\(first.host ?? "oauth")")
    }

    /// 退出应用前冲刷防抖草稿落盘并关闭本地 Agent Socket。
    func prepareForTermination() {
        autoCloseTask?.cancel()
        toastTask?.cancel()
        jikeTopicSuggestionCoordinator.cancel()
        agentSocketController.stop()
        isAgentSocketRunning = false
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

    /// 打开 `P5` 设置与权限窗口（`Cmd+,` 或菜单栏入口），支持直达指定分栏或出口详情。
    func openSettingsWindow(selecting selection: SettingsSelection? = nil) {
        permissionManager.refresh()
        refreshLaunchAtLoginStatus()
        if let selection {
            requestedSettingsSelection = selection
        }

        if let window = panelWindow, window.isVisible, !panelState.hasContent {
            hidePanelPreservingDraft()
        }

        let window = ensureSettingsWindow()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// 打开 `P4` 待重试队列与最近回执独立浮窗（菜单栏入口）。
    func openQueueWindow() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.ensureBootstrappedReady()
            await self.refreshRetryQueue()

            let window = self.ensureQueueWindow()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// 打开 `P6` 首次启动 3 步引导窗口（首次启动自动弹出，或由菜单栏/设置页手动复测）。
    func openOnboardingWindow() {
        permissionManager.refresh()

        if let window = panelWindow, window.isVisible, !panelState.hasContent {
            hidePanelPreservingDraft()
        }

        let window = ensureOnboardingWindow()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// 标记首次引导已完成并落盘，同时关闭引导窗口。
    func completeOnboarding() {
        var updated = appSettings
        updated.hasCompletedOnboarding = true
        appSettings = updated
        persistSettingsAsync(updated)
        onboardingWindow?.orderOut(nil)
    }

    /// 在首次引导第 3 步选择并启用本地 Markdown 根目录。
    func configureOnboardingMarkdownRoot(path: String, bookmarkData: Data?) async {
        await ensureBootstrappedReady()

        if var existing = destinations.first(where: { $0.kind == .markdown }),
           case var .markdown(mdSettings) = existing.settings {
            mdSettings.rootDirectoryPath = path
            mdSettings.bookmarkData = bookmarkData
            existing.settings = .markdown(mdSettings)
            existing.isEnabled = true
            await saveDestination(existing)
            return
        }

        let newMarkdown = DestinationConfig(
            kind: .markdown,
            name: "Markdown",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 0,
            settings: .markdown(
                MarkdownDestinationSettings(
                    rootDirectoryPath: path,
                    bookmarkData: bookmarkData
                )
            )
        )
        await saveDestination(newMarkdown)
    }

    /// 使用系统默认应用或浏览器打开回执中的外链/本地文件。
    func openReceiptURL(_ url: URL) {
        if url.isFileURL {
            if !workspaceOpener.open(url) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } else {
            _ = workspaceOpener.open(url)
        }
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

    /// 刷新系统登录项真实状态，并在初始化完成后同步消除 `AppSettings.launchAtLogin` 漂移。
    func refreshLaunchAtLoginStatus() {
        launchAtLoginState.refresh()
        guard hasBootstrapped else { return }
        if launchAtLoginState.syncSettingsIfNeeded(&appSettings) {
            persistSettingsAsync(appSettings)
        }
    }

    /// 开启或关闭开机自启动，并将最终系统状态同步持久化到 `AppSettings.launchAtLogin`。
    func setLaunchAtLoginEnabled(_ enabled: Bool) {
        _ = launchAtLoginState.setEnabled(enabled)
        if launchAtLoginState.syncSettingsIfNeeded(&appSettings) {
            persistSettingsAsync(appSettings)
        }
    }

    /// 打开 macOS「系统设置 → 通用 → 登录项」以便用户批准或管理登录项。
    func openSystemLoginItemsSettings() {
        _ = launchAtLoginState.openSystemSettingsLoginItems()
    }

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        var updated = appSettings
        mutate(&updated)
        appSettings = updated
        if case .editing = panelState.phase {
            jikeTopicSuggestionCoordinator.cancel()
            panelState.beginNewSession(
                destinations: destinations,
                settings: updated,
                isMediaHostConfigured: isMediaHostConfigured
            )
            if panelWindow?.isVisible == true {
                jikeTopicSuggestionCoordinator.handlePanelPresented()
            }
        }
        persistSettingsAsync(updated)
    }

    /// 更新窗口吸附截图默认阴影开关并持久化，不重置正在编辑中的捕捉浮窗草稿。
    func updateScreenshotWindowShadowEnabled(_ enabled: Bool) {
        guard appSettings.screenshotWindowShadowEnabled != enabled else { return }
        var updated = appSettings
        updated.screenshotWindowShadowEnabled = enabled
        appSettings = updated
        persistSettingsAsync(updated)
    }

    // MARK: - Local Agent Bridge (CLI & MCP)

    /// 更新本地 Agent 接入设置（开关或策略），即时启停 Socket 监听并持久化。
    func updateAgentAccessSettings(_ mutate: (inout AgentAccessSettings) -> Void) {
        var updated = appSettings
        mutate(&updated.agentAccess)
        appSettings = updated
        syncAgentSocketServerState()
        persistSettingsAsync(updated)
    }

    func syncAgentSocketServerState() {
        let status = agentSocketController.sync(
            isEnabled: appSettings.agentAccess.isEnabled,
            socketURL: environment.agentSocketURL(),
            controller: self
        )
        isAgentSocketRunning = status.isRunning
        agentSocketErrorMessage = status.errorMessage
    }

    func refreshCLISymlinkState() {
        let linkPath = installedCLISymlinkPath
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: linkPath, isDirectory: &isDir) ||
            (try? fm.attributesOfItem(atPath: linkPath)) != nil else {
            cliSymlinkInstallState = .notInstalled
            return
        }

        guard let attrs = try? fm.attributesOfItem(atPath: linkPath),
              let fileType = attrs[.type] as? FileAttributeType else {
            cliSymlinkInstallState = .notInstalled
            return
        }

        guard fileType == .typeSymbolicLink else {
            cliSymlinkInstallState = .conflictRegularFile
            return
        }

        let resolvedTarget = URL(fileURLWithPath: linkPath).resolvingSymlinksInPath().standardizedFileURL.path
        let currentTarget = URL(fileURLWithPath: bundledCLIExecutablePath).resolvingSymlinksInPath().standardizedFileURL.path
        cliSymlinkInstallState = (resolvedTarget == currentTarget) ? .installedCurrent : .installedOtherTarget
    }

    @discardableResult
    func installCLISymlink() throws -> String {
        let sourcePath = bundledCLIExecutablePath
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: sourcePath) else {
            throw AdapterError.fileSystemError(reason: "未找到内置 CLI 可执行文件：\(sourcePath)")
        }

        let linkURL = URL(fileURLWithPath: installedCLISymlinkPath, isDirectory: false)
        let binDir = linkURL.deletingLastPathComponent()
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)

        if let attrs = try? fm.attributesOfItem(atPath: linkURL.path),
           let fileType = attrs[.type] as? FileAttributeType {
            guard fileType == .typeSymbolicLink else {
                refreshCLISymlinkState()
                throw AdapterError.fileSystemError(
                    reason: "目标路径已存在非软链文件（\(linkURL.path)），请手动检查后重试。"
                )
            }
            try fm.removeItem(at: linkURL)
        }

        try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: sourcePath)
        refreshCLISymlinkState()
        showToast("已安装 CLI 软链到 ~/.local/bin/dandrift")
        return linkURL.path
    }

    func copyTextToClipboard(_ text: String, toast: String? = nil) {
        do {
            try clipboardService.writeText(text)
            if let toast {
                showToast(toast)
            }
        } catch {
            showToast("复制失败：\(error.localizedDescription)")
        }
    }

    func copyMCPConfigToClipboard() {
        let json = AgentSkillTemplate.mcpClientConfigJSON(cliExecutablePath: bundledCLIExecutablePath)
        copyTextToClipboard(json, toast: "已复制 MCP 配置 JSON")
    }

    func copyAgentSkillToClipboard() {
        copyTextToClipboard(resolvedAgentSkillMarkdown(), toast: "已复制 SKILL.md")
    }

    func openAgentSkillFile() {
        if let resourceURL = Bundle.main.url(forResource: "SKILL", withExtension: "md"),
           FileManager.default.fileExists(atPath: resourceURL.path) {
            if !workspaceOpener.open(resourceURL) {
                NSWorkspace.shared.activateFileViewerSelecting([resourceURL])
            }
            return
        }

        let supportSkillURL = configStore.directoryURL.appendingPathComponent("SKILL.md", isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: configStore.directoryURL, withIntermediateDirectories: true)
            try AgentSkillTemplate.skillMarkdown.write(to: supportSkillURL, atomically: true, encoding: .utf8)
            if !workspaceOpener.open(supportSkillURL) {
                NSWorkspace.shared.activateFileViewerSelecting([supportSkillURL])
            }
        } catch {
            showToast("打开 SKILL.md 失败：\(error.localizedDescription)")
        }
    }

    func publishFromAgent(
        text: String,
        imagePaths: [String],
        targets: [DestinationConfig],
        jikeTopicID: String?
    ) async throws -> PublishExecutionSummary {
        let images = try await importImagesFromAgent(paths: imagePaths)
        let payload = CapturePayload(text: text, images: images, jikeTopicID: jikeTopicID)
        do {
            let summary = try await coordinator.publish(
                payload: payload,
                destinationIDs: targets.map(\.id),
                cleanupTempMediaOnSuccess: appSettings.cleanupTempMediaOnSuccess
            )
            recentReceipts = await coordinator.recentReceipts
            await refreshRetryQueue()
            return summary
        } catch {
            await cleanupUnreferencedTempFiles(images.map(\.localURL))
            throw error
        }
    }

    func stageDraftFromAgent(
        text: String,
        imagePaths: [String],
        targets: [DestinationConfig]?,
        jikeTopicID: String?
    ) async throws -> AgentStageDraftResult {
        guard panelState.canAcceptAgentStagedDraft else {
            throw AgentBridgeError.draftConflict()
        }

        let images = try await importImagesFromAgent(paths: imagePaths)
        do {
            autoCloseTask?.cancel()
            jikeTopicSuggestionCoordinator.cancel()
            activePendingRetryItem = nil
            lastWarningNotices = []

            try panelState.stageAgentDraft(
                text: text,
                images: images,
                selectedDestinationIDs: targets?.map(\.id),
                jikeTopicID: jikeTopicID,
                destinations: destinations,
                settings: appSettings,
                isMediaHostConfigured: isMediaHostConfigured
            )
        } catch CapturePanelState.AgentStageDraftError.draftConflict {
            await cleanupUnreferencedTempFiles(images.map(\.localURL))
            throw AgentBridgeError.draftConflict()
        } catch CapturePanelState.AgentStageDraftError.emptyPayload {
            await cleanupUnreferencedTempFiles(images.map(\.localURL))
            throw AgentBridgeError.invalidRequest("正文与图片不能同时为空。")
        } catch {
            await cleanupUnreferencedTempFiles(images.map(\.localURL))
            throw error
        }

        showAndFocusPanel(forceNewSession: false)
        NSApp.activate(ignoringOtherApps: true)

        let selectedIDs = panelState.enabledDestinations
            .map(\.id)
            .filter { panelState.selectedDestinationIDs.contains($0) }
            .map(\.uuidString)

        return AgentStageDraftResult(
            outcome: "staged_in_panel",
            destinationIDs: selectedIDs,
            imageCount: images.count,
            jikeTopicID: panelState.selectedJikeTopicID
        )
    }

    func retryFromAgent(itemID: UUID) async throws -> PublishExecutionSummary {
        let summary = try await coordinator.retry(
            itemID: itemID,
            cleanupTempMediaOnSuccess: appSettings.cleanupTempMediaOnSuccess
        )
        recentReceipts = await coordinator.recentReceipts
        await refreshRetryQueue()
        return summary
    }

    private func importImagesFromAgent(paths: [String]) async throws -> [AttachmentImage] {
        var imported: [AttachmentImage] = []
        do {
            for path in paths {
                let sourceURL = URL(fileURLWithPath: path)
                guard let data = try? Data(contentsOf: sourceURL), NSImage(data: data) != nil else {
                    throw AgentBridgeError.invalidRequest("图片文件无效或不可解码：\(path)")
                }
                let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
                let mimeType = UTType(filenameExtension: ext)?.preferredMIMEType ?? "image/png"
                let tempURL = try await tempMediaStore.saveTemporaryImage(
                    data: data,
                    fileExtension: ext,
                    preferredFileName: sourceURL.lastPathComponent
                )
                imported.append(AttachmentImage(localURL: tempURL, mimeType: mimeType, createdAt: Date()))
            }
            return imported
        } catch {
            await cleanupUnreferencedTempFiles(imported.map(\.localURL))
            throw error
        }
    }

    private func resolvedAgentSkillMarkdown() -> String {
        if let resourceURL = Bundle.main.url(forResource: "SKILL", withExtension: "md"),
           let content = try? String(contentsOf: resourceURL, encoding: .utf8),
           !content.isEmpty {
            return content
        }
        return AgentSkillTemplate.skillMarkdown
    }

    /// 保存 Cloudflare R2 图床配置及 Keychain 凭据，并立即重建共享 `AdapterDependencies` 与适配器实例。
    /// - Parameters:
    ///   - accessKeyID: 传 `nil` 时保持 Keychain 中原有 Access Key ID 不变，避免未加载占位态误覆盖。
    ///   - secretAccessKey: 传 `nil` 时保持 Keychain 中原有 Secret Access Key 不变。
    func saveMediaHostingConfiguration(
        _ mediaSettings: MediaHostingSettings,
        accessKeyID: String?,
        secretAccessKey: String?
    ) async throws {
        if let accessKeyID {
            try saveKeychainSecret(
                accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines),
                forKey: mediaSettings.accessKeyIDKeychainKey
            )
        }
        if let secretAccessKey {
            try saveKeychainSecret(
                secretAccessKey.trimmingCharacters(in: .whitespacesAndNewlines),
                forKey: mediaSettings.secretAccessKeyKeychainKey
            )
        }

        var updated = appSettings
        updated.mediaHosting = mediaSettings
        appSettings = updated
        try await configStore.saveSettings(updated)
        await refreshMediaHostAndAdapters()
    }

    /// 保存当前 R2 图床配置与已变更凭据后执行轻量上传测试，返回脱敏后的诊断摘要。
    func testMediaHostingConnection(
        _ mediaSettings: MediaHostingSettings,
        accessKeyID: String?,
        secretAccessKey: String?
    ) async throws -> String {
        try await saveMediaHostingConfiguration(
            mediaSettings,
            accessKeyID: accessKeyID,
            secretAccessKey: secretAccessKey
        )
        let host = makeR2MediaHost(for: appSettings.mediaHosting)
        return try await host.testConnection()
    }

    // MARK: - Destination Configuration & Keychain

    func isDestinationSupported(_ kind: DestinationKind) -> Bool {
        adapterRegistry.supports(kind)
    }

    func saveDestination(_ destination: DestinationConfig) async {
        var updated = destinations
        if let index = updated.firstIndex(where: { $0.id == destination.id }) {
            updated[index] = destination
        } else {
            updated.append(destination)
        }
        updated.sort {
            if $0.sortOrder == $1.sortOrder {
                return $0.id.uuidString < $1.id.uuidString
            }
            return $0.sortOrder < $1.sortOrder
        }
        await persistAndSyncDestinations(updated)
    }

    @discardableResult
    func addCustomWebhookDestination() async -> DestinationConfig {
        let nextOrder = (destinations.map(\.sortOrder).max() ?? -1) + 1
        let existingCustomCount = destinations.filter { $0.kind == .customWebhook }.count
        let defaultName = existingCustomCount == 0 ? "自定义 HTTP" : "自定义 HTTP \(existingCustomCount + 1)"

        let newConfig = DestinationConfig(
            kind: .customWebhook,
            name: defaultName,
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: nextOrder,
            settings: .customWebhook(
                CustomWebhookSettings(
                    method: .post,
                    endpointURL: "",
                    headers: [
                        CustomWebhookSettings.HeaderEntry(
                            key: "Content-Type",
                            value: "application/json",
                            isSecret: false
                        )
                    ],
                    mediaUploadStep: CustomWebhookSettings.MediaUploadStep(),
                    bodyTemplate: "{\n  \"text\": {{text_json}},\n  \"tags\": {{tags_json_array}},\n  \"images\": {{image_urls_json_array}},\n  \"created_at\": \"{{created_at_iso}}\"\n}"
                )
            )
        )

        var updated = destinations
        updated.append(newConfig)
        await persistAndSyncDestinations(updated)
        return destinations.first(where: { $0.id == newConfig.id }) ?? newConfig
    }

    func deleteDestination(id: UUID) async {
        guard let target = destinations.first(where: { $0.id == id }),
              target.kind == .customWebhook else {
            return
        }

        if case let .customWebhook(webhookSettings) = target.settings {
            for entry in webhookSettings.headers where entry.isSecret {
                if let key = entry.keychainKey, !key.isEmpty {
                    try? keychainStore.delete(forKey: key)
                }
            }
        }

        var updated = destinations.filter { $0.id != id }
        updated = reindexedSortOrders(updated)
        await persistAndSyncDestinations(updated)
    }

    func moveDestination(id: UUID, offset: Int) async {
        var ordered = destinations.sorted {
            if $0.sortOrder == $1.sortOrder {
                return $0.id.uuidString < $1.id.uuidString
            }
            return $0.sortOrder < $1.sortOrder
        }

        guard let currentIndex = ordered.firstIndex(where: { $0.id == id }) else {
            return
        }
        let targetIndex = currentIndex + offset
        guard targetIndex >= 0, targetIndex < ordered.count, targetIndex != currentIndex else {
            return
        }

        let item = ordered.remove(at: currentIndex)
        ordered.insert(item, at: targetIndex)
        ordered = reindexedSortOrders(ordered)
        await persistAndSyncDestinations(ordered)
    }

    func testDestinationConnection(_ destination: DestinationConfig) async throws -> String {
        guard let adapter = adapterRegistry.makeAdapter(for: destination) else {
            throw AdapterError.invalidConfiguration(reason: "未找到可用的出口适配器，请检查出口配置。")
        }
        return try await adapter.testConnection()
    }

    /// 拉取 Typefully API v2 可用的 Social Set 账号列表。
    func fetchTypefullySocialSets(for destination: DestinationConfig) async throws -> [TypefullySocialSetOption] {
        guard let adapter = adapterRegistry.makeAdapter(for: destination) as? XAdapter else {
            throw AdapterError.invalidConfiguration(reason: "出口配置类型与 X 适配器不匹配。")
        }
        return try await adapter.fetchTypefullySocialSets()
    }

    /// 拉取 Buffer GraphQL API 可用的发布渠道列表（已置顶 X 渠道）。
    func fetchBufferChannels(for destination: DestinationConfig) async throws -> [BufferChannelOption] {
        guard let adapter = adapterRegistry.makeAdapter(for: destination) as? XAdapter else {
            throw AdapterError.invalidConfiguration(reason: "出口配置类型与 X 适配器不匹配。")
        }
        return try await adapter.fetchBufferChannels()
    }

    /// 发起 X OAuth 2.0 PKCE 授权登录并将 Access/Refresh Token 加密写入 Keychain。
    @discardableResult
    func authorizeXDestination(_ destination: DestinationConfig) async throws -> XOAuthTokenResponse {
        guard destination.kind == .x, case let .x(xSettings) = destination.settings else {
            throw AdapterError.invalidConfiguration(reason: "出口配置类型与 X 适配器不匹配。")
        }

        await saveDestination(destination)

        return try await xOAuthSessionController.authorize(
            clientID: xSettings.clientID,
            redirectURI: xSettings.oauthRedirectURI,
            httpTransport: httpTransport,
            keychain: keychainStore,
            accessTokenKeychainKey: XOAuthPKCE.defaultAccessTokenKeychainKey,
            refreshTokenKeychainKey: XOAuthPKCE.defaultRefreshTokenKeychainKey,
            presentationWindow: settingsWindow
        )
    }

    /// 清除 Keychain 中保存的 X OAuth 2.0 Access/Refresh Token。
    func clearXCredentials(for destination: DestinationConfig) throws {
        guard destination.kind == .x else {
            return
        }
        try XOAuthPKCE.clearTokens(
            keychain: keychainStore,
            accessTokenKeychainKey: XOAuthPKCE.defaultAccessTokenKeychainKey,
            refreshTokenKeychainKey: XOAuthPKCE.defaultRefreshTokenKeychainKey
        )
    }

    /// 仅查询当前进程内 Keychain 内存缓存的 X OAuth 2.0 授权状态，绝不触发系统钥匙串读取。
    func cachedXCredentialsLookup(for destination: DestinationConfig) -> KeychainCacheLookup {
        guard destination.kind == .x else {
            return .knownMissing
        }
        return cachedKeychainSecretIfLoaded(forKey: XOAuthPKCE.defaultAccessTokenKeychainKey)
    }

    /// 按需检查 Keychain 中是否已保存有效的 X OAuth 2.0 Access Token，透传授权取消/失败错误。
    func checkXCredentialsStatus(for destination: DestinationConfig) -> KeychainReadResult {
        guard destination.kind == .x else {
            return .notFound
        }
        return loadKeychainSecretResult(forKey: XOAuthPKCE.defaultAccessTokenKeychainKey)
    }

    /// 检查 Keychain 中是否已保存有效的 X OAuth 2.0 Access Token。
    func hasXCredentials(for destination: DestinationConfig) -> Bool {
        guard destination.kind == .x,
              let token = loadKeychainSecretResult(forKey: XOAuthPKCE.defaultAccessTokenKeychainKey).value else {
            return false
        }
        return !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 检查 Keychain 中是否已保存 X OAuth 2.0 Refresh Token。
    func hasXRefreshToken(for destination: DestinationConfig) -> Bool {
        guard destination.kind == .x,
              let token = loadKeychainSecretResult(forKey: XOAuthPKCE.defaultRefreshTokenKeychainKey).value else {
            return false
        }
        return !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Jike Web Session Credentials & Topic Suggestions

    /// 发起内置 `WKWebView` 扫码登录即刻并写入 Keychain。
    @discardableResult
    func authorizeJikeDestination(_ destination: DestinationConfig) async throws -> JikeWebSessionTokens {
        guard destination.kind == .jike, case let .jike(jikeSettings) = destination.settings else {
            throw AdapterError.invalidConfiguration(reason: "出口配置类型与即刻适配器不匹配。")
        }

        await saveDestination(destination)

        return try await jikeWebSessionLoginController.login(
            keychain: keychainStore,
            accessTokenKeychainKey: jikeSettings.accessTokenKeychainKey,
            refreshTokenKeychainKey: jikeSettings.refreshTokenKeychainKey,
            presentationWindow: settingsWindow
        )
    }

    /// 清除 Keychain 中保存的即刻网页会话 Access/Refresh Token。
    func clearJikeCredentials(for destination: DestinationConfig) throws {
        guard destination.kind == .jike, case let .jike(jikeSettings) = destination.settings else {
            return
        }
        try keychainStore.delete(forKey: jikeSettings.accessTokenKeychainKey)
        try keychainStore.delete(forKey: jikeSettings.refreshTokenKeychainKey)
    }

    /// 仅查询当前进程内 Keychain 内存缓存的即刻 Access Token，绝不触发系统钥匙串读取。
    func cachedJikeAccessTokenLookup(for destination: DestinationConfig) -> KeychainCacheLookup {
        guard destination.kind == .jike, case let .jike(jikeSettings) = destination.settings else {
            return .knownMissing
        }
        return cachedKeychainSecretIfLoaded(forKey: jikeSettings.accessTokenKeychainKey)
    }

    /// 仅查询当前进程内 Keychain 内存缓存的即刻 Refresh Token，绝不触发系统钥匙串读取。
    func cachedJikeRefreshTokenLookup(for destination: DestinationConfig) -> KeychainCacheLookup {
        guard destination.kind == .jike, case let .jike(jikeSettings) = destination.settings else {
            return .knownMissing
        }
        return cachedKeychainSecretIfLoaded(forKey: jikeSettings.refreshTokenKeychainKey)
    }

    /// 按需读取 Keychain 中保存的即刻 Access Token 状态，透传授权取消/失败错误。
    func checkJikeAccessTokenStatus(for destination: DestinationConfig) -> KeychainReadResult {
        guard destination.kind == .jike, case let .jike(jikeSettings) = destination.settings else {
            return .notFound
        }
        return loadKeychainSecretResult(forKey: jikeSettings.accessTokenKeychainKey)
    }

    /// 按需拉取即刻推荐圈子列表（设置页默认圈子挑选与浮窗防抖推荐共用）。
    func fetchJikeDraftSuggestions(
        for destination: DestinationConfig,
        content: String,
        limit: Int = 5
    ) async throws -> [JikeTopicOption] {
        guard let adapter = adapterRegistry.makeAdapter(for: destination) as? JikeAdapter else {
            throw AdapterError.invalidConfiguration(reason: "出口配置类型与即刻适配器不匹配。")
        }
        return try await adapter.fetchDraftSuggestions(content: content, limit: limit)
    }

    func saveKeychainSecret(_ value: String, forKey key: String) throws {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "Keychain 键名不能为空。")
        }
        if value.isEmpty {
            try keychainStore.delete(forKey: trimmedKey)
        } else {
            try keychainStore.set(value, forKey: trimmedKey)
        }
    }

    /// 仅查询当前进程内 Keychain 内存缓存，绝不触发系统读取或授权弹窗。
    func cachedKeychainSecretIfLoaded(forKey key: String) -> KeychainCacheLookup {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            return .knownMissing
        }
        return keychainStore.cacheLookup(forKey: trimmedKey)
    }

    /// 按需读取 Keychain 凭据并透传错误状态，避免将授权拒绝误判为空值。
    func loadKeychainSecretResult(forKey key: String) -> KeychainReadResult {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            return .notFound
        }
        return keychainStore.readResult(forKey: trimmedKey)
    }

    func loadKeychainSecret(forKey key: String) -> String? {
        loadKeychainSecretResult(forKey: key).value
    }

    // MARK: - Queue Management

    func refreshRetryQueue() async {
        let items = (try? await retryQueueStore.loadRetryItems()) ?? []
        pendingRetryItems = items
        storedRetryCount = items.count
    }

    func retryQueueItem(id: UUID) async {
        guard !retryingQueueItemIDs.contains(id) else { return }
        retryingQueueItemIDs.insert(id)
        defer { retryingQueueItemIDs.remove(id) }

        do {
            let summary = try await coordinator.retry(
                itemID: id,
                cleanupTempMediaOnSuccess: appSettings.cleanupTempMediaOnSuccess
            )
            recentReceipts = await coordinator.recentReceipts

            if activePendingRetryItem?.id == id {
                activePendingRetryItem = summary.pendingRetryItem
                if case .partialFailure = panelState.phase {
                    await refreshRetryQueue()
                    await panelState.applyPublishResults(summary.results, pendingRetryCount: storedRetryCount)
                    if case .allSucceeded = panelState.phase {
                        lastWarningNotices = Self.extractWarningMessages(from: summary.results, destinations: destinations)
                        scheduleAutoCloseAfterSuccess()
                    }
                    return
                }
            }

            await refreshRetryQueue()
            if summary.pendingRetryItem == nil {
                showToast("待重试项已发送成功")
            } else {
                showToast("部分出口仍发送失败，已更新错误摘要")
            }
        } catch {
            await refreshRetryQueue()
            showToast("重试失败：\(error.localizedDescription)")
        }
    }

    func deleteRetryQueueItem(id: UUID) async {
        _ = try? await coordinator.deleteRetryItem(id: id)
        if activePendingRetryItem?.id == id {
            activePendingRetryItem = nil
            if case .partialFailure = panelState.phase {
                await panelState.stashToQueueAndClose()
            }
        }
        await refreshRetryQueue()
    }

    // MARK: - Panel Actions

    func toggleDestination(id: UUID) {
        panelState.toggleDestination(id: id)
        syncSelectionSettingsFromPanel()
        jikeTopicSuggestionCoordinator.handleDestinationSelectionChanged()
    }

    func selectJikeTopic(id: String?) {
        jikeTopicSuggestionCoordinator.selectTopic(id: id)
    }

    func handleCaptureTextChangedForJikeTopics() {
        jikeTopicSuggestionCoordinator.handleTextChanged()
    }

    func removeImage(id: UUID) {
        let targetURL = panelState.images.first(where: { $0.id == id })?.localURL
        panelState.removeImage(id: id)
        syncImagePreviewWithPanelImages()
        if let targetURL {
            cleanupUnreferencedTempFileAsync(targetURL)
        }
    }

    /// 按拖拽源与目标缩略图 ID 调整浮窗内图片顺序并触发草稿持久化。
    @discardableResult
    func reorderImage(draggingID: UUID, targetID: UUID) -> Bool {
        let reordered = panelState.reorderImage(draggingID: draggingID, targetID: targetID)
        if reordered {
            syncImagePreviewWithPanelImages()
        }
        return reordered
    }

    // MARK: - Independent Image Preview Window

    func openImagePreview(for image: AttachmentImage) {
        let orderedIDs = panelState.images.map(\.id)
        guard orderedIDs.contains(image.id) else {
            return
        }

        let initialPixelSize = resolvedPreviewPixelSize(for: image)
        imagePreviewState = ImagePreviewZoomState(
            imageIDs: orderedIDs,
            currentImageID: image.id,
            imageSize: initialPixelSize,
            viewportSize: imagePreviewState.viewportSize
        )
        isImagePreviewOpen = true

        let window = ensureImagePreviewWindow()
        window.present(
            on: panelWindow?.screen,
            title: previewWindowTitle(for: image)
        )
    }

    func closeImagePreview(restorePanelFocus: Bool = true) {
        guard isImagePreviewOpen || (imagePreviewWindow?.isVisible ?? false) else {
            return
        }
        isImagePreviewOpen = false
        imagePreviewWindow?.orderOut(nil)
        imagePreviewState.zoomToFit()

        if restorePanelFocus, let panelWindow, panelWindow.isVisible {
            panelWindow.orderFrontRegardless()
            panelWindow.makeKey()
            panelWindow.focusTextEditor()
        }
    }

    func selectPreviousPreviewImage() {
        guard imagePreviewState.selectPrevious() else { return }
        if let current = currentPreviewImage {
            imagePreviewState.updateImageSize(resolvedPreviewPixelSize(for: current))
            imagePreviewWindow?.updateTitle(previewWindowTitle(for: current))
        }
    }

    func selectNextPreviewImage() {
        guard imagePreviewState.selectNext() else { return }
        if let current = currentPreviewImage {
            imagePreviewState.updateImageSize(resolvedPreviewPixelSize(for: current))
            imagePreviewWindow?.updateTitle(previewWindowTitle(for: current))
        }
    }

    func zoomInPreview() {
        imagePreviewState.zoomIn()
    }

    func zoomOutPreview() {
        imagePreviewState.zoomOut()
    }

    func zoomPreviewToFit() {
        imagePreviewState.zoomToFit()
    }

    func zoomPreviewToActualSize() {
        imagePreviewState.zoomToActualSize()
    }

    func togglePreviewDoubleClickZoom() {
        imagePreviewState.toggleDoubleClickZoom()
    }

    func applyPreviewScrollZoom(factor: Double) {
        imagePreviewState.applyMagnificationFactor(factor)
    }

    func applyPreviewMagnification(factor: Double, baseScale: Double) {
        imagePreviewState.applyMagnificationFactor(factor, from: baseScale)
    }

    func setPreviewPanOffset(_ offset: PreviewOffset) {
        imagePreviewState.setPanOffset(offset)
    }

    func updatePreviewViewportSize(_ size: PreviewSize) {
        imagePreviewState.updateViewportSize(size)
    }

    func updatePreviewImageSize(_ size: PreviewSize) {
        imagePreviewState.updateImageSize(size)
    }

    func deleteCurrentPreviewImage() {
        guard let currentID = imagePreviewState.currentImageID else { return }
        removeImage(id: currentID)
    }

    func copyCurrentPreviewImage() {
        guard let image = currentPreviewImage else { return }
        copyImageToClipboard(image)
    }

    private func syncImagePreviewWithPanelImages() {
        guard isImagePreviewOpen else { return }
        let previousID = imagePreviewState.currentImageID
        let nextID = imagePreviewState.syncImages(panelState.images.map(\.id))
        guard let nextID, let nextImage = panelState.images.first(where: { $0.id == nextID }) else {
            closeImagePreview(restorePanelFocus: panelWindow?.isVisible ?? false)
            return
        }
        if previousID != nextID {
            imagePreviewState.updateImageSize(resolvedPreviewPixelSize(for: nextImage))
        }
        imagePreviewWindow?.updateTitle(previewWindowTitle(for: nextImage))
    }

    private func previewWindowTitle(for image: AttachmentImage) -> String {
        let filename = resolvedDisplayURL(for: image).lastPathComponent
        if let idx = imagePreviewState.currentIndex, imagePreviewState.imageCount > 1 {
            return "\(filename) (\(idx + 1)/\(imagePreviewState.imageCount))"
        }
        return filename
    }

    private func resolvedPreviewPixelSize(for image: AttachmentImage) -> PreviewSize {
        let url = resolvedDisplayURL(for: image)
        guard let nsImage = NSImage(contentsOf: url) else {
            return .zero
        }
        return ImagePreviewView.extractPixelSize(from: nsImage)
    }

    func handleEscapeInPanel() {
        if isImagePreviewOpen {
            closeImagePreview(restorePanelFocus: true)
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
        cancelJikeTopicSuggestionsFetch()
        activePendingRetryItem = nil
        lastWarningNotices = []
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.panelState.confirmDiscard()
            self.hidePanelWindow()
            await self.cleanupUnreferencedTempFiles(imageURLs)
        }
    }

    func stashFailedToQueueAndClose() {
        autoCloseTask?.cancel()
        cancelJikeTopicSuggestionsFetch()
        activePendingRetryItem = nil
        lastWarningNotices = []
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.panelState.stashToQueueAndClose()
            await self.refreshRetryQueue()
            self.hidePanelWindow()
        }
    }

    func resolvedDisplayURL(for image: AttachmentImage) -> URL {
        if let migrated = activePendingRetryItem?.payload.images.first(where: { $0.id == image.id })?.localURL,
           FileManager.default.fileExists(atPath: migrated.path) {
            return migrated
        }
        return image.localURL
    }

    func copyImageToClipboard(_ image: AttachmentImage) {
        do {
            try clipboardService.writeImage(at: resolvedDisplayURL(for: image))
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

    /// 真实并发派发与失败重试入口：调用 `PublishCoordinator.publish(...)` 或 `retryFailed(item:)`。
    func submit() {
        submitPanel()
    }

    /// 驱动 `CapturePanelState` 执行真实并发路由发送与局部失败重试闭环。
    func submitPanel() {
        guard panelState.isSubmittable else { return }
        let targets = panelState.destinationsToDispatch
        guard !targets.isEmpty else { return }

        let isRetryAttempt: Bool = if case .partialFailure = panelState.phase {
            true
        } else {
            false
        }
        let existingRetryItem = activePendingRetryItem
        let currentPayload = panelState.payload

        autoCloseTask?.cancel()
        cancelJikeTopicSuggestionsFetch()
        lastWarningNotices = []
        syncSelectionSettingsFromPanel()
        panelState.beginSubmitting()

        Task { @MainActor [weak self] in
            guard let self else { return }

            do {
                let summary: PublishExecutionSummary
                if isRetryAttempt, let existingRetryItem {
                    summary = try await self.coordinator.retryFailed(
                        item: existingRetryItem,
                        cleanupTempMediaOnSuccess: self.appSettings.cleanupTempMediaOnSuccess
                    )
                } else {
                    summary = try await self.coordinator.publish(
                        payload: currentPayload,
                        destinationIDs: targets,
                        cleanupTempMediaOnSuccess: self.appSettings.cleanupTempMediaOnSuccess
                    )
                }

                self.activePendingRetryItem = summary.pendingRetryItem
                self.recentReceipts = await self.coordinator.recentReceipts
                await self.refreshRetryQueue()
                await self.panelState.applyPublishResults(summary.results, pendingRetryCount: self.storedRetryCount)
                self.lastWarningNotices = Self.extractWarningMessages(
                    from: summary.results,
                    destinations: self.destinations
                )

                if case .allSucceeded = self.panelState.phase {
                    let candidateURLs = (existingRetryItem?.payload.images ?? currentPayload.images).map(\.localURL)
                    await self.cleanupUnreferencedTempFiles(candidateURLs)
                    self.scheduleAutoCloseAfterSuccess()
                }
            } catch let adapterError as AdapterError {
                await self.recoverFromCoordinatorError(adapterError, targetIDs: targets)
            } catch {
                await self.recoverFromCoordinatorError(
                    .serverError(statusCode: -1, bodySnippet: error.localizedDescription),
                    targetIDs: targets
                )
            }
        }
    }

    func availableMaxEditorHeight(currentEditorHeight: CGFloat) -> CGFloat {
        if let panelWindow {
            return panelWindow.availableMaxEditorHeight(currentEditorHeight: currentEditorHeight)
        }
        return CGFloat(CaptureEditorResizeMetrics.defaultManualMaxHeight)
    }

    func updateManualEditorHeight(_ height: CGFloat, currentEditorHeight: CGFloat) {
        let maxHeight = Double(availableMaxEditorHeight(currentEditorHeight: currentEditorHeight))
        panelState.setManualEditorHeight(Double(height), maxHeight: maxHeight)
        panelWindow?.updateSizePreservingTopEdge()
    }

    func commitManualEditorHeight(_ height: CGFloat, currentEditorHeight: CGFloat) {
        let maxHeight = Double(availableMaxEditorHeight(currentEditorHeight: currentEditorHeight))
        panelState.setManualEditorHeight(Double(height), maxHeight: maxHeight)
        syncSelectionSettingsFromPanel()
        syncPanelSize()
    }

    func resetManualEditorHeight() {
        panelState.resetManualEditorHeight()
        syncSelectionSettingsFromPanel()
        syncPanelSize()
    }

    func focusPanelEditor() {
        panelWindow?.focusTextEditor()
    }

    func syncPanelSize() {
        panelWindow?.updateSizePreservingTopEdge()
        DispatchQueue.main.async { [weak self] in
            self?.panelWindow?.updateSizePreservingTopEdge()
        }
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
                AppController.shared.refreshLaunchAtLoginStatus()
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
        var needsSaveConfig = false

        if !configExists || loadedConfig.destinations.isEmpty {
            loadedConfig.destinations = Self.defaultPresetDestinations()
            needsSaveConfig = true
        }

        launchAtLoginState.refresh()
        if launchAtLoginState.syncSettingsIfNeeded(&loadedConfig.settings) {
            needsSaveConfig = true
        }

        if needsSaveConfig {
            loadedConfig = (try? await configStore.save(loadedConfig)) ?? loadedConfig
        }

        self.appSettings = loadedConfig.settings
        self.destinations = loadedConfig.destinations.sorted {
            if $0.sortOrder == $1.sortOrder {
                return $0.id.uuidString < $1.id.uuidString
            }
            return $0.sortOrder < $1.sortOrder
        }

        await refreshMediaHostAndAdapters()
        await refreshRetryQueue()

        self.panelState.beginNewSession(
            destinations: self.destinations,
            settings: loadedConfig.settings,
            isMediaHostConfigured: self.isMediaHostConfigured
        )
        await self.panelState.restoreDraft()
        syncAgentSocketServerState()
        refreshCLISymlinkState()

        if !loadedConfig.settings.hasCompletedOnboarding {
            openOnboardingWindow()
        }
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
            let outcome = try await screenshotOverlayController.startSession(
                using: screenFrameCapturer,
                windowListProvider: windowListProvider,
                exportService: screenshotExportService,
                initialWindowShadowEnabled: appSettings.screenshotWindowShadowEnabled,
                onShadowPreferenceChanged: { [weak self] enabled in
                    self?.updateScreenshotWindowShadowEnabled(enabled)
                }
            )
            switch outcome {
            case let .sendToCapturePanel(image):
                if case .allSucceeded = panelState.phase {
                    autoCloseTask?.cancel()
                    await panelState.confirmDiscard()
                }
                let shouldBeginFresh = (!wasVisible && !hadContent) || panelState.isClosed
                if shouldBeginFresh {
                    jikeTopicSuggestionCoordinator.cancel()
                    panelState.beginNewSession(destinations: destinations, settings: appSettings)
                }
                let added = panelState.addImage(image)
                if !added {
                    await cleanupUnreferencedTempFiles([image.localURL])
                }
                permissionGuidanceMessage = nil
                showAndFocusPanel(forceNewSession: false)

            case let .copiedToClipboard(pixelSize):
                permissionGuidanceMessage = nil
                screenshotFeedbackHUD.show(
                    message: "已复制到剪贴板 (\(pixelSize.displayText))",
                    systemImage: "doc.on.doc.fill"
                )

            case let .savedToFile(url, pixelSize):
                permissionGuidanceMessage = nil
                screenshotFeedbackHUD.show(
                    message: "已保存截图：\(url.lastPathComponent) (\(pixelSize.displayText))",
                    systemImage: "checkmark.circle.fill"
                )

            case .cancelled:
                // 取消截图时不弹出空浮窗；仅在原面板已有草稿时恢复显示
                if wasVisible && hadContent {
                    showAndFocusPanel(forceNewSession: false)
                }
            }
        } catch AdapterError.unauthorized {
            permissionManager.refresh()
            permissionGuidanceMessage = "未授予「屏幕录制」权限，无法定格截屏；仍可输入文字或 Cmd+V 贴图。"
            let shouldBeginFresh = panelState.isClosed || !panelState.hasContent
            showAndFocusPanel(forceNewSession: shouldBeginFresh)
        } catch {
            if wasVisible && hadContent {
                showAndFocusPanel(forceNewSession: false)
                showToast(error.localizedDescription)
            } else {
                screenshotFeedbackHUD.show(
                    message: error.localizedDescription,
                    systemImage: "exclamationmark.triangle.fill"
                )
            }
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
                continue
            }
        }
        syncImagePreviewWithPanelImages()
    }

    private func showAndFocusPanel(forceNewSession: Bool) {
        if forceNewSession {
            jikeTopicSuggestionCoordinator.cancel()
            activePendingRetryItem = nil
            lastWarningNotices = []
            panelState.beginNewSession(destinations: destinations, settings: appSettings)
        }
        let window = ensurePanelWindow()
        window.presentAndFocus()
        jikeTopicSuggestionCoordinator.handlePanelPresented()
    }

    private func hidePanelPreservingDraft() {
        autoCloseTask?.cancel()
        cancelJikeTopicSuggestionsFetch()
        if case .allSucceeded = panelState.phase {
            lastWarningNotices = []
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
        closeImagePreview(restorePanelFocus: false)
        isQueuePopoverPresented = false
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
                guard let self else { return false }
                return self.isImagePreviewOpen || self.isQueuePopoverPresented
            },
            onCloseLightbox: { [weak self] in
                if self?.isImagePreviewOpen == true {
                    self?.closeImagePreview(restorePanelFocus: true)
                } else {
                    self?.isQueuePopoverPresented = false
                }
            }
        )
    }

    private func ensureImagePreviewWindow() -> ImagePreviewWindow {
        let actions = ImagePreviewWindow.KeyActions(
            onClose: { [weak self] in
                self?.closeImagePreview(restorePanelFocus: true)
            },
            onPreviousImage: { [weak self] in
                self?.selectPreviousPreviewImage()
            },
            onNextImage: { [weak self] in
                self?.selectNextPreviewImage()
            },
            onZoomIn: { [weak self] in
                self?.zoomInPreview()
            },
            onZoomOut: { [weak self] in
                self?.zoomOutPreview()
            },
            onZoomToFit: { [weak self] in
                self?.zoomPreviewToFit()
            },
            onZoomToActualSize: { [weak self] in
                self?.zoomPreviewToActualSize()
            },
            onScrollZoom: { [weak self] factor in
                self?.applyPreviewScrollZoom(factor: factor)
            },
            onCopyImage: { [weak self] in
                self?.copyCurrentPreviewImage()
            },
            onDeleteImage: { [weak self] in
                self?.deleteCurrentPreviewImage()
            }
        )

        if let existing = imagePreviewWindow {
            existing.updateActions(actions)
            return existing
        }

        let window = ImagePreviewWindow(
            rootView: ImagePreviewView(controller: self),
            keyActions: actions
        )
        self.imagePreviewWindow = window
        return window
    }

    private func ensureSettingsWindow() -> NSWindow {
        if let existing = settingsWindow {
            return existing
        }

        let hosting = NSHostingController(rootView: SettingsView(controller: self))
        let window = NSWindow(contentViewController: hosting)
        window.title = "\(environment.displayName) 设置"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.titlebarAppearsTransparent = true
        window.setContentSize(NSSize(width: 780, height: 560))
        window.isReleasedWhenClosed = false
        window.level = .normal
        window.center()
        self.settingsWindow = window
        return window
    }

    private func ensureQueueWindow() -> NSWindow {
        if let existing = queueWindow {
            return existing
        }

        let hosting = NSHostingController(
            rootView: QueuePopoverView(controller: self)
                .background(Color(nsColor: .windowBackgroundColor))
        )
        let window = NSWindow(contentViewController: hosting)
        window.title = "待重试与最近回执"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.level = .normal
        window.center()
        self.queueWindow = window
        return window
    }

    private func ensureOnboardingWindow() -> NSWindow {
        let contentView = OnboardingView(controller: self) { [weak self] in
            self?.onboardingWindow?.orderOut(nil)
        }

        if let existing = onboardingWindow {
            existing.contentViewController = NSHostingController(rootView: contentView)
            existing.center()
            return existing
        }

        let hosting = NSHostingController(rootView: contentView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "欢迎使用 \(environment.displayName)"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.level = .normal
        window.center()
        self.onboardingWindow = window
        return window
    }

    private func persistAndSyncDestinations(_ updated: [DestinationConfig]) async {
        let sanitized: [DestinationConfig]
        do {
            sanitized = try await configStore.saveDestinations(updated)
        } catch {
            sanitized = updated
            showToast("保存出口配置失败：\(error.localizedDescription)")
        }

        self.destinations = sanitized
        await refreshMediaHostAndAdapters()

        if case .editing = panelState.phase {
            jikeTopicSuggestionCoordinator.cancel()
            panelState.beginNewSession(
                destinations: sanitized,
                settings: appSettings,
                isMediaHostConfigured: isMediaHostConfigured
            )
            if panelWindow?.isVisible == true {
                jikeTopicSuggestionCoordinator.handlePanelPresented()
            }
        }
    }

    private func makeR2MediaHost(for settings: MediaHostingSettings) -> R2MediaHost {
        R2MediaHost(
            settings: settings,
            keychain: keychainStore,
            httpTransport: httpTransport
        )
    }

    private func refreshMediaHostAndAdapters() async {
        let mediaHost = makeR2MediaHost(for: appSettings.mediaHosting)
        let configured = mediaHost.isConfigured
        let dependencies = AdapterDependencies(
            keychain: keychainStore,
            httpTransport: httpTransport,
            clipboard: clipboardService,
            workspace: workspaceOpener,
            mediaHost: mediaHost,
            xTokenRefreshCoordinator: xTokenRefreshCoordinator,
            jikeTokenRefreshCoordinator: jikeTokenRefreshCoordinator
        )
        let newRegistry = AdapterRegistry(dependencies: dependencies)
        self.adapterRegistry = newRegistry
        self.isMediaHostConfigured = configured
        self.panelState.setMediaHostConfigured(configured)

        let adapters = newRegistry.makeAdapters(for: destinations, enabledOnly: false)
        await coordinator.replaceAdapters(adapters)
    }

    private func cancelJikeTopicSuggestionsFetch() {
        jikeTopicSuggestionCoordinator.cancel()
    }

    private func reindexedSortOrders(_ list: [DestinationConfig]) -> [DestinationConfig] {
        list.enumerated().map { index, item in
            var copy = item
            copy.sortOrder = index
            return copy
        }
    }

    private func recoverFromCoordinatorError(_ error: AdapterError, targetIDs: [UUID]) async {
        var fallbackResults: [UUID: Result<PublishReceipt, AdapterError>] = [:]
        for id in targetIDs {
            fallbackResults[id] = .failure(error)
        }
        await refreshRetryQueue()
        await panelState.applyPublishResults(fallbackResults, pendingRetryCount: storedRetryCount)
        showToast(error.errorDescription ?? error.localizedDescription)
    }

    private static func extractWarningMessages(
        from results: [UUID: Result<PublishReceipt, AdapterError>],
        destinations: [DestinationConfig]
    ) -> [String] {
        let names = Dictionary(uniqueKeysWithValues: destinations.map { ($0.id, $0.name) })
        var messages: [String] = []
        for (id, result) in results {
            if case let .success(receipt) = result,
               case let .warning(message) = receipt.status {
                let prefix = names[id].map { "\($0)：" } ?? ""
                messages.append("\(prefix)\(message)")
            }
        }
        return messages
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
                self.lastWarningNotices = []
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

    private func showToast(_ message: String) {
        toastTask?.cancel()
        transientToastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled, let self else { return }
            self.transientToastMessage = nil
        }
    }

    private static func defaultPresetDestinations() -> [DestinationConfig] {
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
                settings: .x(XDestinationSettings(mode: .webIntent))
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
