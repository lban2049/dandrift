import AppKit
import Foundation
import QuickRouteCapture
import QuickRouteCore
import UniformTypeIdentifiers

/// 交互式全屏定格截图协调器：负责抓取多屏定格帧、展示蒙层窗口、驱动选区与标注状态机及执行多出口合成导出。
@MainActor
final class ScreenshotOverlayController {
    private var windows: [UInt32: ScreenshotOverlayWindow] = [:]
    private var framesByDisplayID: [UInt32: CapturedDisplayFrame] = [:]
    private var session: ScreenshotSessionState?
    private var annotationState = AnnotationCanvasState()
    private var rememberedAnnotationStyle: AnnotationStyle = .default
    private var isShiftPressed = false
    private var exportService: ScreenshotExportService?
    private var continuation: CheckedContinuation<InteractiveScreenshotOutcome, Error>?
    private var isPresentingSavePanel = false
    private var onShadowPreferenceChanged: ((Bool) -> Void)?

    var isActive: Bool {
        continuation != nil
    }

    /// 启动一次多屏交互式定格截图会话并异步返回用户最终选择的结果。
    func startSession(
        using capturer: any ScreenFrameCapturing,
        windowListProvider: any WindowListProviding = CGWindowListProvider(),
        exportService: ScreenshotExportService,
        initialWindowShadowEnabled: Bool = true,
        onShadowPreferenceChanged: ((Bool) -> Void)? = nil
    ) async throws -> InteractiveScreenshotOutcome {
        guard continuation == nil else {
            return .cancelled
        }

        let currentPID = Int32(ProcessInfo.processInfo.processIdentifier)
        let frames = try await capturer.captureAllDisplays(excludingProcessID: currentPID)
        let visibleWindows = windowListProvider.visibleWindows(excludingProcessID: currentPID)
        let snapResolver = WindowSnapResolver(
            frames: frames,
            windows: visibleWindows,
            excludingProcessID: currentPID
        )
        let descriptors = frames.map(\.displayDescriptor)
        let initialState = ScreenshotSessionState(
            displays: descriptors,
            snapResolver: snapResolver,
            initialWindowShadowEnabled: initialWindowShadowEnabled
        )

        self.framesByDisplayID = Dictionary(uniqueKeysWithValues: frames.map { ($0.displayID, $0) })
        self.exportService = exportService
        self.session = initialState
        self.annotationState = AnnotationCanvasState(initialStyle: rememberedAnnotationStyle)
        self.isShiftPressed = false
        self.onShadowPreferenceChanged = onShadowPreferenceChanged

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
            onMouseMoved: { [weak self] displayID, point in
                self?.handleMouseMoved(displayID: displayID, at: point)
            },
            onMouseExited: { [weak self] displayID in
                self?.handleMouseExited(displayID: displayID)
            },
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
            onToggleShadow: { [weak self] in
                self?.handleToggleShadow()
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
            },
            onToggleAnnotationTool: { [weak self] tool in
                self?.handleToggleAnnotationTool(tool)
            },
            onSelectAnnotationColor: { [weak self] color in
                self?.handleSelectAnnotationColor(color)
            },
            onSelectAnnotationSizeTier: { [weak self] sizeTier in
                self?.handleSelectAnnotationSizeTier(sizeTier)
            },
            onSelectMosaicKind: { [weak self] kind in
                self?.handleSelectMosaicKind(kind)
            },
            onSelectMosaicDrawMode: { [weak self] mode in
                self?.handleSelectMosaicDrawMode(mode)
            },
            onUndoAnnotation: { [weak self] in
                self?.handleUndoAnnotation()
            },
            onRedoAnnotation: { [weak self] in
                self?.handleRedoAnnotation()
            },
            onBeginAnnotationDraw: { [weak self] displayID, point, shiftPressed in
                self?.handleBeginAnnotationDraw(displayID: displayID, at: point, isShiftPressed: shiftPressed)
            },
            onBeginAnnotationMove: { [weak self] displayID, id, point in
                self?.handleBeginAnnotationMove(displayID: displayID, id: id, at: point)
            },
            onSelectAnnotationID: { [weak self] displayID, id in
                self?.handleSelectAnnotationID(displayID: displayID, id: id)
            },
            onShiftModifierChanged: { [weak self] displayID, shiftPressed in
                self?.handleShiftModifierChanged(displayID: displayID, isShiftPressed: shiftPressed)
            },
            onCommitTextAnnotation: { [weak self] displayID, origin, content, maxWidth, style, editingID in
                self?.handleCommitTextAnnotation(
                    displayID: displayID,
                    origin: origin,
                    content: content,
                    maxWidth: maxWidth,
                    style: style,
                    editingExistingID: editingID
                )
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
            },
            onUndo: { [weak self] in
                self?.handleUndoAnnotation()
            },
            onRedo: { [weak self] in
                self?.handleRedoAnnotation()
            },
            onDeleteSelectedAnnotation: { [weak self] in
                self?.handleDeleteSelectedAnnotation() ?? false
            },
            onCommitInlineTextEdit: { [weak self] in
                self?.commitActiveInlineTextIfNeeded()
            },
            onCancelInlineTextEdit: { [weak self] in
                self?.commitActiveInlineTextIfNeeded()
            },
            isEditingInlineText: { [weak self] in
                self?.isAnyWindowEditingInlineText() ?? false
            }
        )

        var createdWindows: [UInt32: ScreenshotOverlayWindow] = [:]
        for frame in frames {
            let window = ScreenshotOverlayWindow(
                frame: frame,
                canvasCallbacks: callbacks,
                keyActions: keyActions
            )
            window.canvasView.updateSession(initialState, annotationState: annotationState)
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

        if let primaryWindow, var updatedSession = session {
            let windowPoint = primaryWindow.convertPoint(fromScreen: mouseLocation)
            let localPoint = primaryWindow.canvasView.convert(windowPoint, from: nil)
            updatedSession.updateHover(displayID: primaryWindow.displayID, at: ScreenshotPoint(localPoint))
            self.session = updatedSession
            broadcastSessionUpdate()
            if updatedSession.hoverPreviewTarget?.displayID == primaryWindow.displayID {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
    }

    private func broadcastSessionUpdate() {
        guard let session else { return }
        for window in windows.values {
            window.canvasView.updateSession(session, annotationState: annotationState)
        }
    }

    private func isAnyWindowEditingInlineText() -> Bool {
        windows.values.contains { $0.canvasView.isEditingInlineText }
    }

    private func commitActiveInlineTextIfNeeded() {
        guard let activeDisplayID = session?.activeDisplayID,
              let canvas = windows[activeDisplayID]?.canvasView else {
            for window in windows.values where window.canvasView.isEditingInlineText {
                window.canvasView.commitInlineTextIfNeeded()
            }
            return
        }
        canvas.commitInlineTextIfNeeded()
    }

    // MARK: - Selection & Window Snap Handlers

    private func handleMouseMoved(displayID: UInt32, at point: ScreenshotPoint) {
        guard !isPresentingSavePanel, var session, session.phase == .idle else {
            return
        }
        let previousHover = session.hoveredWindow
        session.updateHover(displayID: displayID, at: point)
        guard session.hoveredWindow != previousHover else {
            return
        }
        self.session = session
        broadcastSessionUpdate()
    }

    private func handleMouseExited(displayID: UInt32) {
        guard !isPresentingSavePanel,
              var session,
              session.phase == .idle,
              session.hoveredWindow?.displayID == displayID else {
            return
        }
        session.clearHover()
        self.session = session
        broadcastSessionUpdate()
    }

    private func handleToggleShadow() {
        guard !isPresentingSavePanel, var session, session.canToggleWindowShadow else {
            return
        }
        session.toggleWindowShadow()
        let nextEnabled = session.isWindowShadowEnabled
        self.session = session
        onShadowPreferenceChanged?(nextEnabled)
        broadcastSessionUpdate()
    }

    private func handleBeginSelection(displayID: UInt32, at point: ScreenshotPoint) {
        guard !isPresentingSavePanel, var session else { return }
        annotationState.resetForNewSelection()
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
              let session,
              session.activeDisplayID == displayID else {
            return
        }

        if annotationState.isDrawing {
            annotationState.updateDrawing(
                to: point,
                isAspectLocked: isShiftPressed,
                in: session.selection
            )
            broadcastSessionUpdate()
            return
        }

        if annotationState.isMovingSelection {
            annotationState.updateMoveSelectedAnnotation(to: point)
            broadcastSessionUpdate()
            return
        }

        var updatedSession = session
        switch updatedSession.interaction {
        case .drawing:
            updatedSession.updateSelection(to: point)
        case .moving:
            updatedSession.updateMove(to: point)
        case .resizing:
            updatedSession.updateResize(to: point)
        case .none:
            return
        }

        self.session = updatedSession
        broadcastSessionUpdate()
    }

    private func handleMouseUp(displayID: UInt32) {
        guard !isPresentingSavePanel,
              let session,
              session.activeDisplayID == displayID else {
            return
        }

        if annotationState.isDrawing {
            _ = annotationState.finishDrawing()
            broadcastSessionUpdate()
            return
        }

        if annotationState.isMovingSelection {
            _ = annotationState.endMoveSelectedAnnotation()
            broadcastSessionUpdate()
            return
        }

        var updatedSession = session
        updatedSession.endInteraction()
        self.session = updatedSession
        broadcastSessionUpdate()
    }

    // MARK: - Annotation Handlers

    private func handleToggleAnnotationTool(_ tool: AnnotationTool) {
        guard !isPresentingSavePanel else { return }
        commitActiveInlineTextIfNeeded()
        annotationState.toggleTool(tool)
        broadcastSessionUpdate()
    }

    private func handleSelectAnnotationColor(_ color: AnnotationColorPreset) {
        guard !isPresentingSavePanel else { return }
        if isAnyWindowEditingInlineText() {
            annotationState.setColor(color, applyToSelected: false)
            rememberedAnnotationStyle = annotationState.currentStyle
            if let activeID = session?.activeDisplayID {
                windows[activeID]?.canvasView.updateInlineTextStyle(color: color)
            }
            return
        }
        annotationState.setColor(color, applyToSelected: true)
        rememberedAnnotationStyle = annotationState.currentStyle
        broadcastSessionUpdate()
    }

    private func handleSelectAnnotationSizeTier(_ sizeTier: AnnotationSizeTier) {
        guard !isPresentingSavePanel else { return }
        if isAnyWindowEditingInlineText() {
            annotationState.setSizeTier(sizeTier, applyToSelected: false)
            rememberedAnnotationStyle = annotationState.currentStyle
            if let activeID = session?.activeDisplayID {
                windows[activeID]?.canvasView.updateInlineTextStyle(sizeTier: sizeTier)
            }
            return
        }
        annotationState.setSizeTier(sizeTier, applyToSelected: true)
        rememberedAnnotationStyle = annotationState.currentStyle
        broadcastSessionUpdate()
    }

    private func handleSelectMosaicKind(_ kind: AnnotationMosaicKind) {
        guard !isPresentingSavePanel else { return }
        annotationState.setMosaicKind(kind, applyToSelected: true)
        rememberedAnnotationStyle = annotationState.currentStyle
        broadcastSessionUpdate()
    }

    private func handleSelectMosaicDrawMode(_ mode: AnnotationMosaicDrawMode) {
        guard !isPresentingSavePanel else { return }
        annotationState.setMosaicDrawMode(mode)
        rememberedAnnotationStyle = annotationState.currentStyle
        broadcastSessionUpdate()
    }

    private func handleUndoAnnotation() {
        guard !isPresentingSavePanel, !isAnyWindowEditingInlineText() else { return }
        if annotationState.undo() {
            broadcastSessionUpdate()
        }
    }

    private func handleRedoAnnotation() {
        guard !isPresentingSavePanel, !isAnyWindowEditingInlineText() else { return }
        if annotationState.redo() {
            broadcastSessionUpdate()
        }
    }

    private func handleDeleteSelectedAnnotation() -> Bool {
        guard !isPresentingSavePanel, !isAnyWindowEditingInlineText() else { return false }
        let deleted = annotationState.deleteSelectedAnnotation()
        if deleted {
            broadcastSessionUpdate()
        }
        return deleted
    }

    private func handleBeginAnnotationDraw(
        displayID: UInt32,
        at point: ScreenshotPoint,
        isShiftPressed: Bool
    ) {
        guard !isPresentingSavePanel,
              let session,
              session.phase == .adjusting,
              session.activeDisplayID == displayID else {
            return
        }
        self.isShiftPressed = isShiftPressed
        annotationState.beginDrawing(at: point, isAspectLocked: isShiftPressed, in: session.selection)
        broadcastSessionUpdate()
    }

    private func handleBeginAnnotationMove(
        displayID: UInt32,
        id: UUID,
        at point: ScreenshotPoint
    ) {
        guard !isPresentingSavePanel,
              let session,
              session.phase == .adjusting,
              session.activeDisplayID == displayID else {
            return
        }
        annotationState.selectAnnotation(id: id)
        _ = annotationState.beginMoveSelectedAnnotation(at: point)
        broadcastSessionUpdate()
    }

    private func handleSelectAnnotationID(displayID: UInt32, id: UUID?) {
        guard !isPresentingSavePanel,
              let session,
              session.phase == .adjusting,
              session.activeDisplayID == displayID else {
            return
        }
        annotationState.selectAnnotation(id: id)
        broadcastSessionUpdate()
    }

    private func handleShiftModifierChanged(displayID: UInt32, isShiftPressed: Bool) {
        self.isShiftPressed = isShiftPressed
        guard let session,
              session.activeDisplayID == displayID,
              annotationState.isDrawing else {
            return
        }
        annotationState.setAspectLocked(isShiftPressed, in: session.selection)
        broadcastSessionUpdate()
    }

    private func handleCommitTextAnnotation(
        displayID: UInt32,
        origin: ScreenshotPoint,
        content: String,
        maxWidth: Double?,
        style: AnnotationStyle,
        editingExistingID: UUID?
    ) {
        guard let session,
              session.phase == .adjusting,
              session.activeDisplayID == displayID else {
            return
        }
        _ = annotationState.commitTextAnnotation(
            origin: origin,
            content: content,
            maxWidth: maxWidth,
            style: style,
            editingExistingID: editingExistingID
        )
        rememberedAnnotationStyle = annotationState.currentStyle
        broadcastSessionUpdate()
    }

    // MARK: - Exit Actions

    private func handleCancel() {
        guard !isPresentingSavePanel else { return }
        session?.cancel()
        finish(with: .success(.cancelled))
    }

    private func handleCommit(_ action: ScreenshotExitAction) {
        guard !isPresentingSavePanel else { return }
        commitActiveInlineTextIfNeeded()

        guard var currentSession = session,
              currentSession.phase == .adjusting,
              let displayID = currentSession.activeDisplayID,
              let selection = currentSession.selection,
              let frame = framesByDisplayID[displayID],
              let exportService else {
            return
        }

        let annotations = annotationState.items
        let shadowStyle = currentSession.activeShadowStyle

        switch action {
        case .saveToFile:
            presentSavePanelAndExport(
                frame: frame,
                selection: selection,
                annotations: annotations,
                shadowStyle: shadowStyle,
                exportService: exportService
            )

        case .copyToClipboard:
            guard currentSession.commit(action: .copyToClipboard) else { return }
            self.session = currentSession
            do {
                let outcome = try exportService.exportToClipboard(
                    from: frame,
                    selection: selection,
                    annotations: annotations,
                    shadowStyle: shadowStyle
                )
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
                    let outcome = try await exportService.exportToCapturePanel(
                        from: frame,
                        selection: selection,
                        annotations: annotations,
                        shadowStyle: shadowStyle
                    )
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
        annotations: [AnnotationItem],
        shadowStyle: ScreenshotShadowStyle?,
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
            // 用户取消保存面板：恢复定格蒙层层级并保持当前选区与标注继续微调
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
                destinationURL: destinationURL,
                annotations: annotations,
                shadowStyle: shadowStyle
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
        annotationState = AnnotationCanvasState(initialStyle: rememberedAnnotationStyle)
        isShiftPressed = false
        exportService = nil
        isPresentingSavePanel = false
        onShadowPreferenceChanged = nil
        NSCursor.arrow.set()

        cont?.resume(with: result)
    }
}
