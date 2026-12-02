import AppKit
import Foundation
import QuickRouteCapture
import QuickRouteCore
import UniformTypeIdentifiers

/// 交互式全屏定格截图协调器：负责抓取多屏定格帧、展示蒙层窗口、驱动状态机及执行多出口导出。
@MainActor
final class ScreenshotOverlayController {
    private var windows: [UInt32: ScreenshotOverlayWindow] = [:]
    private var framesByDisplayID: [UInt32: CapturedDisplayFrame] = [:]
    private var session: ScreenshotSessionState?
    private var exportService: ScreenshotExportService?
    private var continuation: CheckedContinuation<InteractiveScreenshotOutcome, Error>?
    private var isPresentingSavePanel = false

    var isActive: Bool {
        continuation != nil
    }

    /// 启动一次多屏交互式定格截图会话并异步返回用户最终选择的结果。
    func startSession(
        using capturer: any ScreenFrameCapturing,
        exportService: ScreenshotExportService
    ) async throws -> InteractiveScreenshotOutcome {
        guard continuation == nil else {
            return .cancelled
        }

        let frames = try await capturer.captureAllDisplays(
            excludingProcessID: Int32(ProcessInfo.processInfo.processIdentifier)
        )
        let descriptors = frames.map(\.displayDescriptor)
        let initialState = ScreenshotSessionState(displays: descriptors)

        self.framesByDisplayID = Dictionary(uniqueKeysWithValues: frames.map { ($0.displayID, $0) })
        self.exportService = exportService
        self.session = initialState

        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            self.presentOverlayWindows(frames: frames, initialState: initialState)
        }
    }

    // MARK: - Overlay Lifecycle

    private func presentOverlayWindows(
        frames: [CapturedDisplayFrame],
        initialState: ScreenshotSessionState
    ) {
        let callbacks = ScreenshotOverlayCanvasView.Callbacks(
            onBeginSelection: { [weak self] displayID, point in
                self?.handleBeginSelection(displayID: displayID, at: point)
            },
            onBeginMove: { [weak self] displayID, point in
                self?.handleBeginMove(displayID: displayID, at: point)
            },
            onBeginResize: { [weak self] displayID, handle in
                self?.handleBeginResize(displayID: displayID, handle: handle)
            },
            onMouseDragged: { [weak self] displayID, point in
                self?.handleMouseDragged(displayID: displayID, to: point)
            },
            onMouseUp: { [weak self] displayID in
                self?.handleMouseUp(displayID: displayID)
            },
            onDoubleClickCommit: { [weak self] in
                self?.handleCommit(.sendToCapturePanel)
            },
            onCancel: { [weak self] in
                self?.handleCancel()
            },
            onSave: { [weak self] in
                self?.handleCommit(.saveToFile)
            },
            onCopy: { [weak self] in
                self?.handleCommit(.copyToClipboard)
            },
            onSendToCapturePanel: { [weak self] in
                self?.handleCommit(.sendToCapturePanel)
            }
        )

        let keyActions = ScreenshotOverlayWindow.KeyActions(
            onEscape: { [weak self] in
                self?.handleCancel()
            },
            onEnter: { [weak self] in
                self?.handleCommit(.sendToCapturePanel)
            },
            onCopy: { [weak self] in
                self?.handleCommit(.copyToClipboard)
            },
            onSave: { [weak self] in
                self?.handleCommit(.saveToFile)
            }
        )

        var createdWindows: [UInt32: ScreenshotOverlayWindow] = [:]
        for frame in frames {
            let window = ScreenshotOverlayWindow(
                frame: frame,
                canvasCallbacks: callbacks,
                keyActions: keyActions
            )
            window.canvasView.updateSession(initialState)
            createdWindows[frame.displayID] = window
        }
        self.windows = createdWindows

        NSApp.activate(ignoringOtherApps: true)
        let mouseLocation = NSEvent.mouseLocation
        var keyTargetWindow: ScreenshotOverlayWindow?

        for window in createdWindows.values {
            if NSMouseInRect(mouseLocation, window.frame, false) {
                keyTargetWindow = window
            } else {
                window.orderFrontRegardless()
            }
        }

        let primaryWindow = keyTargetWindow ?? createdWindows.values.first
        primaryWindow?.makeKeyAndOrderFront(nil)
        primaryWindow?.makeFirstResponder(primaryWindow?.canvasView)
        NSCursor.crosshair.set()
    }

    private func broadcastSessionUpdate() {
        guard let session else { return }
        for window in windows.values {
            window.canvasView.updateSession(session)
        }
    }

    // MARK: - Interaction Handlers

    private func handleBeginSelection(displayID: UInt32, at point: ScreenshotPoint) {
        guard !isPresentingSavePanel, var session else { return }
        session.beginSelection(displayID: displayID, at: point)
        self.session = session
        broadcastSessionUpdate()
    }

    private func handleBeginMove(displayID: UInt32, at point: ScreenshotPoint) {
        guard !isPresentingSavePanel,
              var session,
              session.activeDisplayID == displayID else {
            return
        }
        session.beginMove(at: point)
        self.session = session
        broadcastSessionUpdate()
    }

    private func handleBeginResize(displayID: UInt32, handle: ResizeHandle) {
        guard !isPresentingSavePanel,
              var session,
              session.activeDisplayID == displayID else {
            return
        }
        session.beginResize(handle: handle)
        self.session = session
        broadcastSessionUpdate()
    }

    private func handleMouseDragged(displayID: UInt32, to point: ScreenshotPoint) {
        guard !isPresentingSavePanel,
              var session,
              session.activeDisplayID == displayID else {
            return
        }

        switch session.interaction {
        case .drawing:
            session.updateSelection(to: point)
        case .moving:
            session.updateMove(to: point)
        case .resizing:
            session.updateResize(to: point)
        case .none:
            return
        }

        self.session = session
        broadcastSessionUpdate()
    }

    private func handleMouseUp(displayID: UInt32) {
        guard !isPresentingSavePanel,
              var session,
              session.activeDisplayID == displayID else {
            return
        }
        session.endInteraction()
        self.session = session
        broadcastSessionUpdate()
    }

    // MARK: - Exit Actions

    private func handleCancel() {
        guard !isPresentingSavePanel else { return }
        session?.cancel()
        finish(with: .success(.cancelled))
    }

    private func handleCommit(_ action: ScreenshotExitAction) {
        guard !isPresentingSavePanel,
              var currentSession = session,
              currentSession.phase == .adjusting,
              let displayID = currentSession.activeDisplayID,
              let selection = currentSession.selection,
              let frame = framesByDisplayID[displayID],
              let exportService else {
            return
        }

        switch action {
        case .saveToFile:
            presentSavePanelAndExport(
                frame: frame,
                selection: selection,
                exportService: exportService
            )

        case .copyToClipboard:
            guard currentSession.commit(action: .copyToClipboard) else { return }
            self.session = currentSession
            do {
                let outcome = try exportService.exportToClipboard(from: frame, selection: selection)
                finish(with: .success(outcome))
            } catch {
                finish(with: .failure(error))
            }

        case .sendToCapturePanel:
            guard currentSession.commit(action: .sendToCapturePanel) else { return }
            self.session = currentSession
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let outcome = try await exportService.exportToCapturePanel(from: frame, selection: selection)
                    self.finish(with: .success(outcome))
                } catch {
                    self.finish(with: .failure(error))
                }
            }
        }
    }

    private func presentSavePanelAndExport(
        frame: CapturedDisplayFrame,
        selection: SelectionRect,
        exportService: ScreenshotExportService
    ) {
        isPresentingSavePanel = true
        // 暂降蒙层窗口层级，确保系统 NSSavePanel 置顶可见并正常交互
        for window in windows.values {
            window.level = .normal
        }

        let savePanel = NSSavePanel()
        savePanel.title = "保存截图"
        savePanel.allowedContentTypes = [.png]
        savePanel.canCreateDirectories = true
        savePanel.isExtensionHidden = false
        savePanel.nameFieldStringValue = exportService.defaultFileName()

        NSApp.activate(ignoringOtherApps: true)
        let response = savePanel.runModal()
        isPresentingSavePanel = false

        guard response == .OK, let destinationURL = savePanel.url else {
            // 用户取消保存面板：恢复定格蒙层层级并保持当前选区继续微调
            for window in windows.values {
                window.level = .screenSaver
            }
            if let activeID = session?.activeDisplayID, let activeWindow = windows[activeID] {
                activeWindow.makeKeyAndOrderFront(nil)
                activeWindow.makeFirstResponder(activeWindow.canvasView)
            }
            return
        }

        guard var currentSession = session, currentSession.commit(action: .saveToFile) else {
            finish(with: .success(.cancelled))
            return
        }
        self.session = currentSession

        do {
            let outcome = try exportService.exportToFile(
                from: frame,
                selection: selection,
                destinationURL: destinationURL
            )
            finish(with: .success(outcome))
        } catch {
            finish(with: .failure(error))
        }
    }

    private func finish(with result: Result<InteractiveScreenshotOutcome, Error>) {
        let cont = continuation
        continuation = nil

        for window in windows.values {
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
        framesByDisplayID.removeAll()
        session = nil
        exportService = nil
        isPresentingSavePanel = false
        NSCursor.arrow.set()

        cont?.resume(with: result)
    }
}
