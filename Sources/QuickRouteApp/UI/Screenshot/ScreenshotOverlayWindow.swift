import AppKit
import QuickRouteCapture
import SwiftUI

/// 单块显示器的全屏无边框置顶定格蒙层窗口。
@MainActor
final class ScreenshotOverlayWindow: NSWindow {
    struct KeyActions {
        var onEscape: () -> Void
        var onEnter: () -> Void
        var onCopy: () -> Void
        var onSave: () -> Void
    }

    let displayID: UInt32
    let canvasView: ScreenshotOverlayCanvasView
    private var keyActions: KeyActions

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(
        frame: CapturedDisplayFrame,
        canvasCallbacks: ScreenshotOverlayCanvasView.Callbacks,
        keyActions: KeyActions
    ) {
        self.displayID = frame.displayID
        self.keyActions = keyActions
        self.canvasView = ScreenshotOverlayCanvasView(frame: frame, callbacks: canvasCallbacks)

        super.init(
            contentRect: frame.frameInGlobalScreenSpace.cgRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        self.level = .screenSaver
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.isOpaque = true
        self.backgroundColor = .black
        self.hasShadow = false
        self.isReleasedWhenClosed = false
        self.acceptsMouseMovedEvents = true
        self.contentView = canvasView
    }

    override func cancelOperation(_ sender: Any?) {
        keyActions.onEscape()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleScreenshotShortcut(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if handleScreenshotShortcut(event) {
            return
        }
        super.keyDown(with: event)
    }

    private func handleScreenshotShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()

        if event.keyCode == 53 && flags.isEmpty {
            keyActions.onEscape()
            return true
        }

        if (event.keyCode == 36 || event.keyCode == 76) && flags.isEmpty {
            keyActions.onEnter()
            return true
        }

        if flags == .command && key == "c" {
            keyActions.onCopy()
            return true
        }

        if flags == .command && key == "s" {
            keyActions.onSave()
            return true
        }

        return false
    }
}

/// 负责渲染定格全屏图像、暗化遮罩、选区框、8 控制点、尺寸徽标及底部悬浮工具栏的 AppKit 画布视图。
@MainActor
final class ScreenshotOverlayCanvasView: NSView {
    struct Callbacks {
        var onMouseMoved: (UInt32, ScreenshotPoint) -> Void
        var onMouseExited: (UInt32) -> Void
        var onBeginSelection: (UInt32, ScreenshotPoint) -> Void
        var onBeginMove: (UInt32, ScreenshotPoint) -> Void
        var onBeginResize: (UInt32, ResizeHandle) -> Void
        var onMouseDragged: (UInt32, ScreenshotPoint) -> Void
        var onMouseUp: (UInt32) -> Void
        var onDoubleClickCommit: () -> Void
        var onToggleShadow: () -> Void
        var onCancel: () -> Void
        var onSave: () -> Void
        var onCopy: () -> Void
        var onSendToCapturePanel: () -> Void
    }

    private static let defaultToolbarSize = ScreenshotSize(width: 348, height: 42)
    private static let handleDrawRadius: CGFloat = 4.5

    let capturedFrame: CapturedDisplayFrame
    private let frozenNSImage: NSImage
    private let callbacks: Callbacks
    private let toolbarHostingView: NSHostingView<AnyView>
    private var currentSession: ScreenshotSessionState?
    private var trackingArea: NSTrackingArea?
    private var renderedShadowToggleState: (show: Bool, enabled: Bool)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(frame capturedFrame: CapturedDisplayFrame, callbacks: Callbacks) {
        self.capturedFrame = capturedFrame
        self.callbacks = callbacks
        let logicalNSSize = capturedFrame.logicalSize.cgSize
        self.frozenNSImage = NSImage(cgImage: capturedFrame.image, size: logicalNSSize)

        let initialToolbar = Self.makeToolbarView(
            showShadowToggle: false,
            isShadowEnabled: true,
            callbacks: callbacks
        )
        let hosting = NSHostingView(rootView: AnyView(initialToolbar))
        hosting.isHidden = true
        self.toolbarHostingView = hosting
        self.renderedShadowToggleState = (show: false, enabled: true)

        super.init(frame: NSRect(origin: .zero, size: logicalNSSize))
        self.wantsLayer = true
        addSubview(toolbarHostingView)
    }

    private static func makeToolbarView(
        showShadowToggle: Bool,
        isShadowEnabled: Bool,
        callbacks: Callbacks
    ) -> ScreenshotToolbarView<EmptyView> {
        ScreenshotToolbarView(
            showShadowToggle: showShadowToggle,
            isShadowEnabled: isShadowEnabled,
            onToggleShadow: callbacks.onToggleShadow,
            onCancel: callbacks.onCancel,
            onSave: callbacks.onSave,
            onCopy: callbacks.onCopy,
            onSendToCapturePanel: callbacks.onSendToCapturePanel
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateSession(_ session: ScreenshotSessionState) {
        self.currentSession = session
        updateToolbarPlacement(for: session)
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        // 1. 绘制全屏定格帧（使用 respectFlipped 确保在 isFlipped == true 下正向渲染）
        frozenNSImage.draw(
            in: bounds,
            from: .zero,
            operation: .copy,
            fraction: 1.0,
            respectFlipped: true,
            hints: nil
        )

        // 1b. 悬停预选窗口高亮（尚未按下拖拽或处于单击判定阈值内）
        if let currentSession,
           let hoverTarget = currentSession.hoverPreviewTarget,
           hoverTarget.displayID == capturedFrame.displayID {
            drawHoveredWindowHighlight(hoverTarget, session: currentSession)
            return
        }

        let activeSelection: SelectionRect? = {
            guard let currentSession,
                  currentSession.activeDisplayID == capturedFrame.displayID,
                  let sel = currentSession.selection,
                  !sel.isEmpty else {
                return nil
            }
            return sel
        }()

        guard let selection = activeSelection, let session = currentSession else {
            NSColor.black.withAlphaComponent(0.42).setFill()
            bounds.fill()
            return
        }

        let selRect = selection.cgRect
        let previewShadowStyle = session.phase == .adjusting ? session.activeShadowStyle : nil
        let cornerRadius: CGFloat = {
            guard let previewShadowStyle else { return 0 }
            return min(CGFloat(previewShadowStyle.cornerRadius), min(selRect.width, selRect.height) / 2.0)
        }()
        let selectionPath: NSBezierPath = cornerRadius > 0
            ? NSBezierPath(roundedRect: selRect, xRadius: cornerRadius, yRadius: cornerRadius)
            : NSBezierPath(rect: selRect)

        // 2. 压暗未选区，高亮透出选区内部
        NSColor.black.withAlphaComponent(0.42).setFill()
        let maskPath = NSBezierPath(rect: bounds)
        maskPath.append(selectionPath)
        maskPath.windingRule = .evenOdd
        maskPath.fill()

        // 2b. 若开启窗口阴影，在选区外侧黑暗蒙层区域实时合成柔和 macOS 外投影预览
        if let previewShadowStyle {
            NSGraphicsContext.saveGraphicsState()
            let outerClip = NSBezierPath(rect: bounds)
            outerClip.append(selectionPath)
            outerClip.windingRule = .evenOdd
            outerClip.addClip()

            if let cgContext = NSGraphicsContext.current?.cgContext {
                let shadowColor = CGColor(
                    colorSpace: CGColorSpaceCreateDeviceRGB(),
                    components: [0, 0, 0, CGFloat(previewShadowStyle.shadowOpacity)]
                ) ?? CGColor(gray: 0, alpha: CGFloat(previewShadowStyle.shadowOpacity))
                cgContext.setShadow(
                    offset: CGSize(width: 0, height: -CGFloat(previewShadowStyle.shadowOffsetY)),
                    blur: CGFloat(previewShadowStyle.shadowBlurRadius),
                    color: shadowColor
                )
            }
            NSColor.black.setFill()
            selectionPath.fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        // 3. 绘制高对比度双层选区边框
        NSColor.black.withAlphaComponent(0.35).setStroke()
        let outerRect = selRect.insetBy(dx: -0.5, dy: -0.5)
        let outerBorder = cornerRadius > 0
            ? NSBezierPath(roundedRect: outerRect, xRadius: cornerRadius + 0.5, yRadius: cornerRadius + 0.5)
            : NSBezierPath(rect: outerRect)
        outerBorder.lineWidth = 1.0
        outerBorder.stroke()

        NSColor.white.withAlphaComponent(0.96).setStroke()
        selectionPath.lineWidth = 1.5
        selectionPath.stroke()

        // 4. 在微调阶段绘制 8 个控制点（四角 + 四边）
        if session.phase == .adjusting {
            drawResizeHandles(for: selection)
        }

        // 5. 绘制选区外侧实时 W × H 像素尺寸徽标
        if let pixelSize = session.activePixelSize {
            drawPixelSizeBadge(text: pixelSize.displayText, for: selection)
        }
    }

    private func drawHoveredWindowHighlight(_ target: WindowSnapTarget, session: ScreenshotSessionState) {
        let hoverRect = target.bounds.cgRect

        NSColor.black.withAlphaComponent(0.42).setFill()
        let maskPath = NSBezierPath(rect: bounds)
        maskPath.appendRect(hoverRect)
        maskPath.windingRule = .evenOdd
        maskPath.fill()

        NSColor.white.withAlphaComponent(0.85).setStroke()
        let innerBorder = NSBezierPath(rect: hoverRect.insetBy(dx: 0.5, dy: 0.5))
        innerBorder.lineWidth = 1.0
        innerBorder.stroke()

        NSColor.controlAccentColor.withAlphaComponent(0.95).setStroke()
        let accentBorder = NSBezierPath(rect: hoverRect)
        accentBorder.lineWidth = 2.5
        accentBorder.stroke()

        if let pixelSize = session.hoverPreviewPixelSize {
            drawPixelSizeBadge(text: pixelSize.displayText, for: target.bounds)
        }
    }

    private func drawResizeHandles(for selection: SelectionRect) {
        let radius = Self.handleDrawRadius
        for handle in ResizeHandle.allCases {
            let center = handle.position(in: selection)
            let knobRect = NSRect(
                x: CGFloat(center.x) - radius,
                y: CGFloat(center.y) - radius,
                width: radius * 2,
                height: radius * 2
            )
            let knobPath = NSBezierPath(ovalIn: knobRect)
            NSColor.white.setFill()
            knobPath.fill()

            NSColor.controlAccentColor.setStroke()
            knobPath.lineWidth = 1.6
            knobPath.stroke()
        }
    }

    private func drawPixelSizeBadge(text: String, for selection: SelectionRect) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let attrString = NSAttributedString(string: text, attributes: attributes)
        let textSize = attrString.size()
        let badgeSize = ScreenshotSize(
            width: ceil(Double(textSize.width)) + 16,
            height: 22
        )
        let displayBounds = SelectionRect(bounds)
        let badgeFrame = ScreenshotToolbarLayout.computeSizeBadgeFrame(
            for: selection,
            badgeSize: badgeSize,
            in: displayBounds
        ).cgRect

        let pillPath = NSBezierPath(roundedRect: badgeFrame, xRadius: 6, yRadius: 6)
        NSColor(white: 0.08, alpha: 0.84).setFill()
        pillPath.fill()

        NSColor.white.withAlphaComponent(0.16).setStroke()
        pillPath.lineWidth = 1.0
        pillPath.stroke()

        let textOrigin = NSPoint(
            x: badgeFrame.midX - textSize.width / 2,
            y: badgeFrame.midY - textSize.height / 2
        )
        attrString.draw(at: textOrigin)
    }

    // MARK: - Toolbar Placement

    private func updateToolbarPlacement(for session: ScreenshotSessionState) {
        guard session.isToolbarVisible,
              session.activeDisplayID == capturedFrame.displayID,
              let selection = session.selection else {
            toolbarHostingView.isHidden = true
            return
        }

        let desiredToggleState = (show: session.canToggleWindowShadow, enabled: session.isWindowShadowEnabled)
        if renderedShadowToggleState?.show != desiredToggleState.show
            || renderedShadowToggleState?.enabled != desiredToggleState.enabled {
            toolbarHostingView.rootView = AnyView(
                Self.makeToolbarView(
                    showShadowToggle: desiredToggleState.show,
                    isShadowEnabled: desiredToggleState.enabled,
                    callbacks: callbacks
                )
            )
            renderedShadowToggleState = desiredToggleState
        }

        toolbarHostingView.layoutSubtreeIfNeeded()
        let fitting = toolbarHostingView.fittingSize
        let resolvedToolbarSize: ScreenshotSize
        if fitting.width > 40 && fitting.height > 20 {
            resolvedToolbarSize = ScreenshotSize(fitting)
        } else {
            resolvedToolbarSize = Self.defaultToolbarSize
        }

        let result = ScreenshotToolbarLayout.computeToolbarFrame(
            for: selection,
            toolbarSize: resolvedToolbarSize,
            in: SelectionRect(bounds)
        )
        toolbarHostingView.frame = result.frame.cgRect
        toolbarHostingView.isHidden = false
    }

    // MARK: - Mouse & Cursor Handling

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if currentSession?.phase == .idle {
            callbacks.onMouseMoved(capturedFrame.displayID, ScreenshotPoint(point))
        }
        updateCursor(at: point)
    }

    override func mouseExited(with event: NSEvent) {
        if currentSession?.phase == .idle {
            callbacks.onMouseExited(capturedFrame.displayID)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        let point = convert(event.locationInWindow, from: nil)
        let screenshotPoint = ScreenshotPoint(point)

        guard let session = currentSession else { return }

        switch session.phase {
        case .idle:
            if session.hoverPreviewTarget?.displayID == capturedFrame.displayID {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.crosshair.set()
            }
            callbacks.onBeginSelection(capturedFrame.displayID, screenshotPoint)

        case .adjusting:
            switch session.hitTest(at: screenshotPoint, on: capturedFrame.displayID) {
            case let .handle(handle):
                cursor(for: handle).set()
                callbacks.onBeginResize(capturedFrame.displayID, handle)
            case .interior:
                if event.clickCount == 2 {
                    callbacks.onDoubleClickCommit()
                    return
                }
                NSCursor.closedHand.set()
                callbacks.onBeginMove(capturedFrame.displayID, screenshotPoint)
            case .outside:
                NSCursor.crosshair.set()
                callbacks.onBeginSelection(capturedFrame.displayID, screenshotPoint)
            }

        case .selecting, .committed, .cancelled:
            break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        callbacks.onMouseDragged(capturedFrame.displayID, ScreenshotPoint(point))
        if let session = currentSession,
           session.phase == .selecting,
           session.pendingSnapWindow == nil {
            NSCursor.crosshair.set()
        }
    }

    override func mouseUp(with event: NSEvent) {
        callbacks.onMouseUp(capturedFrame.displayID)
        let point = convert(event.locationInWindow, from: nil)
        if currentSession?.phase == .idle {
            callbacks.onMouseMoved(capturedFrame.displayID, ScreenshotPoint(point))
        }
        updateCursor(at: point)
    }

    private func updateCursor(at point: NSPoint) {
        if !toolbarHostingView.isHidden, toolbarHostingView.frame.contains(point) {
            NSCursor.arrow.set()
            return
        }

        guard let session = currentSession else {
            NSCursor.crosshair.set()
            return
        }

        if session.phase == .idle {
            if session.hoverPreviewTarget?.displayID == capturedFrame.displayID {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.crosshair.set()
            }
            return
        }

        guard session.phase == .adjusting else {
            NSCursor.crosshair.set()
            return
        }

        switch session.hitTest(at: ScreenshotPoint(point), on: capturedFrame.displayID) {
        case let .handle(handle):
            cursor(for: handle).set()
        case .interior:
            NSCursor.openHand.set()
        case .outside:
            NSCursor.crosshair.set()
        }
    }

    private func cursor(for handle: ResizeHandle) -> NSCursor {
        switch handle {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft, .bottomRight:
            if #available(macOS 15.0, *) {
                return .frameResize(position: .topLeft, directions: .all)
            }
            return .crosshair
        case .topRight, .bottomLeft:
            if #available(macOS 15.0, *) {
                return .frameResize(position: .topRight, directions: .all)
            }
            return .crosshair
        }
    }
}
