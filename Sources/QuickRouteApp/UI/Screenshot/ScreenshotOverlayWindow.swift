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
        var onUndo: () -> Void
        var onRedo: () -> Void
        var onDeleteSelectedAnnotation: () -> Bool
        var onCommitInlineTextEdit: () -> Void
        var onCancelInlineTextEdit: () -> Void
        var isEditingInlineText: () -> Bool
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
        if keyActions.isEditingInlineText() {
            keyActions.onCancelInlineTextEdit()
        } else {
            keyActions.onEscape()
        }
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

        // 行内文字编辑激活时，保留普通输入、换行、退格与文本内快捷键，仅拦截 Esc 与 ⌘Return 结束编辑
        if keyActions.isEditingInlineText() {
            if event.keyCode == 53 && flags.isEmpty {
                keyActions.onCancelInlineTextEdit()
                return true
            }
            if (event.keyCode == 36 || event.keyCode == 76) && flags.contains(.command) {
                keyActions.onCommitInlineTextEdit()
                return true
            }
            return false
        }

        if event.keyCode == 53 && flags.isEmpty {
            keyActions.onEscape()
            return true
        }

        if (event.keyCode == 36 || event.keyCode == 76) && flags.isEmpty {
            keyActions.onEnter()
            return true
        }

        if (event.keyCode == 51 || event.keyCode == 117) && flags.isEmpty {
            if keyActions.onDeleteSelectedAnnotation() {
                return true
            }
        }

        if flags == .command && key == "c" {
            keyActions.onCopy()
            return true
        }

        if flags == .command && key == "s" {
            keyActions.onSave()
            return true
        }

        if flags == .command && key == "z" {
            keyActions.onUndo()
            return true
        }

        if flags == [.command, .shift] && key == "z" {
            keyActions.onRedo()
            return true
        }

        return false
    }
}

/// 负责渲染定格全屏图像、暗化遮罩、选区框、实时标注层、8 控制点、尺寸徽标及底部悬浮工具栏的 AppKit 画布视图。
@MainActor
final class ScreenshotOverlayCanvasView: NSView, NSTextViewDelegate {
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
        var onToggleAnnotationTool: (AnnotationTool) -> Void
        var onSelectAnnotationColor: (AnnotationColorPreset) -> Void
        var onSelectAnnotationSizeTier: (AnnotationSizeTier) -> Void
        var onSelectMosaicKind: (AnnotationMosaicKind) -> Void
        var onSelectMosaicDrawMode: (AnnotationMosaicDrawMode) -> Void
        var onUndoAnnotation: () -> Void
        var onRedoAnnotation: () -> Void
        var onBeginAnnotationDraw: (UInt32, ScreenshotPoint, Bool) -> Void
        var onBeginAnnotationMove: (UInt32, UUID, ScreenshotPoint) -> Void
        var onSelectAnnotationID: (UInt32, UUID?) -> Void
        var onShiftModifierChanged: (UInt32, Bool) -> Void
        var onCommitTextAnnotation: (UInt32, ScreenshotPoint, String, Double?, AnnotationStyle, UUID?) -> Void
    }

    private struct ToolbarRenderState: Equatable {
        var showShadowToggle: Bool
        var isShadowEnabled: Bool
        var activeTool: AnnotationTool?
        var selectedAnnotationID: UUID?
        var selectedAnnotationTool: AnnotationTool?
        var style: AnnotationStyle
        var canUndo: Bool
        var canRedo: Bool
        var isEditingInlineText: Bool
        var styleBarPlacement: ToolbarStyleBarPlacement

        var hasStyleBar: Bool {
            activeTool != nil || selectedAnnotationID != nil || isEditingInlineText
        }

        var effectiveStyleTool: AnnotationTool? {
            if isEditingInlineText {
                return .text
            }
            return activeTool ?? selectedAnnotationTool
        }
    }

    private struct InlineTextSession {
        let editingID: UUID?
        let origin: ScreenshotPoint
        let maxWidth: Double
        var style: AnnotationStyle
    }

    private static let defaultToolbarSize = ScreenshotSize(width: 520, height: 42)
    private static let handleDrawRadius: CGFloat = 4.5

    let capturedFrame: CapturedDisplayFrame
    private let frozenNSImage: NSImage
    private let callbacks: Callbacks
    private let toolbarHostingView: NSHostingView<AnyView>
    private var currentSession: ScreenshotSessionState?
    private var currentAnnotationState = AnnotationCanvasState()
    private var trackingArea: NSTrackingArea?
    private var renderedToolbarState: ToolbarRenderState?
    private var inlineTextEditor: InlineAnnotationTextView?
    private var inlineTextSession: InlineTextSession?

    var isEditingInlineText: Bool {
        inlineTextEditor != nil
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(frame capturedFrame: CapturedDisplayFrame, callbacks: Callbacks) {
        self.capturedFrame = capturedFrame
        self.callbacks = callbacks
        let logicalNSSize = capturedFrame.logicalSize.cgSize
        self.frozenNSImage = NSImage(cgImage: capturedFrame.image, size: logicalNSSize)

        let initialToolbarState = ToolbarRenderState(
            showShadowToggle: false,
            isShadowEnabled: true,
            activeTool: nil,
            selectedAnnotationID: nil,
            selectedAnnotationTool: nil,
            style: .default,
            canUndo: false,
            canRedo: false,
            isEditingInlineText: false,
            styleBarPlacement: .below
        )
        let initialToolbar = Self.makeToolbarView(
            state: initialToolbarState,
            callbacks: callbacks
        )
        let hosting = NSHostingView(rootView: AnyView(initialToolbar))
        hosting.isHidden = true
        self.toolbarHostingView = hosting
        self.renderedToolbarState = initialToolbarState

        super.init(frame: NSRect(origin: .zero, size: logicalNSSize))
        self.wantsLayer = true
        addSubview(toolbarHostingView)
    }

    private static func makeToolbarView(
        state: ToolbarRenderState,
        callbacks: Callbacks
    ) -> ScreenshotToolbarView<ScreenshotAnnotationToolbarSlot, ScreenshotAnnotationStyleBar> {
        ScreenshotToolbarView(
            hasAnnotationTools: true,
            hasStyleBar: state.hasStyleBar,
            styleBarPlacement: state.styleBarPlacement,
            showShadowToggle: state.showShadowToggle,
            isShadowEnabled: state.isShadowEnabled,
            onToggleShadow: callbacks.onToggleShadow,
            onCancel: callbacks.onCancel,
            onSave: callbacks.onSave,
            onCopy: callbacks.onCopy,
            onSendToCapturePanel: callbacks.onSendToCapturePanel,
            annotationSlot: {
                ScreenshotAnnotationToolbarSlot(
                    activeTool: state.activeTool,
                    canUndo: state.canUndo,
                    canRedo: state.canRedo,
                    onToggleTool: callbacks.onToggleAnnotationTool,
                    onUndo: callbacks.onUndoAnnotation,
                    onRedo: callbacks.onRedoAnnotation
                )
            },
            styleBarSlot: {
                ScreenshotAnnotationStyleBar(
                    style: state.style,
                    effectiveTool: state.effectiveStyleTool,
                    isDrawingMosaicToolActive: state.activeTool == .mosaic,
                    onSelectColor: callbacks.onSelectAnnotationColor,
                    onSelectSizeTier: callbacks.onSelectAnnotationSizeTier,
                    onSelectMosaicKind: callbacks.onSelectMosaicKind,
                    onSelectMosaicDrawMode: callbacks.onSelectMosaicDrawMode
                )
            }
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateSession(_ session: ScreenshotSessionState, annotationState: AnnotationCanvasState) {
        self.currentSession = session
        self.currentAnnotationState = annotationState

        if session.phase != .adjusting || session.activeDisplayID != capturedFrame.displayID {
            discardInlineTextWithoutCommit()
        } else if let editor = inlineTextEditor, window?.firstResponder !== editor {
            window?.makeFirstResponder(editor)
        }

        updateToolbarPlacement(for: session, annotationState: annotationState)
        needsDisplay = true
    }

    /// 在行内文字编辑过程中响应工具栏颜色/字号调整，即时刷新输入框样式并保持输入焦点。
    func updateInlineTextStyle(color: AnnotationColorPreset? = nil, sizeTier: AnnotationSizeTier? = nil) {
        guard let editor = inlineTextEditor, var textSession = inlineTextSession else { return }
        if let color {
            textSession.style.color = color
        }
        if let sizeTier {
            textSession.style.sizeTier = sizeTier
        }
        inlineTextSession = textSession
        applyStyle(textSession.style, to: editor)
        resizeInlineTextEditor(editor, maxWidth: textSession.maxWidth)
        if window?.firstResponder !== editor {
            window?.makeFirstResponder(editor)
        }
        if let currentSession {
            updateToolbarPlacement(for: currentSession, annotationState: currentAnnotationState)
        }
        needsDisplay = true
    }

    /// 将当前尚未结束的行内文本输入提交为正式标注并关闭编辑框。
    func commitInlineTextIfNeeded() {
        guard let editor = inlineTextEditor, let textSession = inlineTextSession else { return }
        let rawText = editor.string
        let origin = textSession.origin
        let maxWidth = textSession.maxWidth
        let style = textSession.style
        let editingID = textSession.editingID

        editor.delegate = nil
        editor.removeFromSuperview()
        inlineTextEditor = nil
        inlineTextSession = nil
        window?.makeFirstResponder(self)

        callbacks.onCommitTextAnnotation(
            capturedFrame.displayID,
            origin,
            rawText,
            maxWidth,
            style,
            editingID
        )
    }

    /// 结束当前行内文字编辑：非空则保留提交，纯空白则自动丢弃。
    func finishOrDiscardInlineTextEdit() {
        commitInlineTextIfNeeded()
    }

    private func discardInlineTextWithoutCommit() {
        guard let editor = inlineTextEditor else { return }
        editor.delegate = nil
        editor.removeFromSuperview()
        inlineTextEditor = nil
        inlineTextSession = nil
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

        // 2c. 在选区内部实时叠加矢量标注层（裁剪于选区轮廓内，与导出渲染管线严格同源）
        let visibleAnnotations: [AnnotationItem] = {
            let items = currentAnnotationState.renderableItems
            guard let editingID = inlineTextSession?.editingID else { return items }
            return items.filter { $0.id != editingID }
        }()
        if !visibleAnnotations.isEmpty, let cgContext = NSGraphicsContext.current?.cgContext {
            NSGraphicsContext.saveGraphicsState()
            selectionPath.addClip()
            AnnotationRenderer.drawAnnotations(
                visibleAnnotations,
                in: cgContext,
                clipRect: selection,
                sourceImage: capturedFrame.image,
                sourceBounds: SelectionRect(bounds)
            )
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

        // 4. 在微调阶段绘制选中标注辅助虚线框与 8 个控制点（四角 + 四边）
        if session.phase == .adjusting {
            if let selected = currentAnnotationState.selectedAnnotation,
               inlineTextSession?.editingID != selected.id {
                drawSelectedAnnotationOutline(for: selected)
            }
            drawResizeHandles(for: selection)
        }

        // 5. 绘制选区外侧实时 W × H 像素尺寸徽标
        if let pixelSize = session.activePixelSize {
            drawPixelSizeBadge(text: pixelSize.displayText, for: selection)
        }
    }

    private func drawSelectedAnnotationOutline(for item: AnnotationItem) {
        let box = item.boundingRect().cgRect.insetBy(dx: -5, dy: -5)
        guard box.width > 0, box.height > 0 else { return }

        NSGraphicsContext.saveGraphicsState()
        let outlinePath = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
        outlinePath.lineWidth = 1.25
        let pattern: [CGFloat] = [4, 3]
        outlinePath.setLineDash(pattern, count: pattern.count, phase: 0)
        NSColor.white.withAlphaComponent(0.92).setStroke()
        outlinePath.stroke()

        let innerAccent = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
        innerAccent.lineWidth = 1.0
        innerAccent.setLineDash(pattern, count: pattern.count, phase: 3.5)
        NSColor.controlAccentColor.withAlphaComponent(0.95).setStroke()
        innerAccent.stroke()
        NSGraphicsContext.restoreGraphicsState()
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

    // MARK: - Inline Text Editor

    private func beginInlineTextEditing(
        at point: ScreenshotPoint,
        selection: SelectionRect,
        existingItem: AnnotationItem?
    ) {
        let style = existingItem?.style ?? currentAnnotationState.currentStyle
        let origin: ScreenshotPoint
        let maxWidth: Double
        let initialContent: String
        let editingID: UUID?

        if let existingItem, case let .text(existingOrigin, existingContent, existingMaxWidth) = existingItem.geometry {
            origin = existingOrigin
            maxWidth = existingMaxWidth ?? max(80.0, selection.maxX - existingOrigin.x - 8.0)
            initialContent = existingContent
            editingID = existingItem.id
            callbacks.onSelectAnnotationID(capturedFrame.displayID, existingItem.id)
        } else {
            let minAvailableWidth = min(120.0, max(60.0, selection.width - 12.0))
            let clampedX = min(
                max(point.x, selection.minX + 4.0),
                max(selection.minX + 4.0, selection.maxX - minAvailableWidth - 4.0)
            )
            let minHeight = ceil(style.fontSize * 1.5)
            let clampedY = min(
                max(point.y, selection.minY + 4.0),
                max(selection.minY + 4.0, selection.maxY - minHeight - 4.0)
            )
            origin = ScreenshotPoint(x: clampedX, y: clampedY)
            maxWidth = max(60.0, selection.maxX - clampedX - 8.0)
            initialContent = ""
            editingID = nil
        }

        let editor = InlineAnnotationTextView(frame: NSRect(
            x: CGFloat(origin.x) - 4,
            y: CGFloat(origin.y) - 2,
            width: CGFloat(maxWidth) + 8,
            height: ceil(CGFloat(style.fontSize) * 1.45) + 6
        ))
        editor.delegate = self
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.drawsBackground = true
        editor.backgroundColor = NSColor.black.withAlphaComponent(0.24)
        editor.textContainerInset = NSSize(width: 4, height: 2)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = NSSize(width: CGFloat(maxWidth), height: .greatestFiniteMagnitude)
        editor.wantsLayer = true
        editor.layer?.cornerRadius = 4
        editor.layer?.borderWidth = 1
        editor.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor

        editor.string = initialContent
        applyStyle(style, to: editor)
        editor.onCommitShortcut = { [weak self] in
            self?.commitInlineTextIfNeeded()
        }
        editor.onCancelShortcut = { [weak self] in
            self?.finishOrDiscardInlineTextEdit()
        }

        inlineTextSession = InlineTextSession(
            editingID: editingID,
            origin: origin,
            maxWidth: maxWidth,
            style: style
        )
        inlineTextEditor = editor
        addSubview(editor)
        resizeInlineTextEditor(editor, maxWidth: maxWidth)

        window?.makeFirstResponder(editor)
        if !initialContent.isEmpty {
            editor.setSelectedRange(NSRange(location: (initialContent as NSString).length, length: 0))
        }

        if let currentSession {
            updateToolbarPlacement(for: currentSession, annotationState: currentAnnotationState)
        }
        needsDisplay = true
    }

    private func applyStyle(_ style: AnnotationStyle, to editor: NSTextView) {
        let font = NSFont.systemFont(ofSize: CGFloat(style.fontSize), weight: .medium)
        let color = NSColor(cgColor: style.color.cgColor) ?? .systemRed
        editor.font = font
        editor.textColor = color
        editor.insertionPointColor = color
    }

    private func resizeInlineTextEditor(_ editor: NSTextView, maxWidth: Double) {
        guard let textContainer = editor.textContainer, let layoutManager = editor.layoutManager else {
            return
        }
        textContainer.containerSize = NSSize(width: CGFloat(maxWidth), height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let lineHeight = ceil(CGFloat(inlineTextSession?.style.fontSize ?? 18.0) * 1.4)
        let desiredWidth = max(min(CGFloat(maxWidth) + 8, max(72, ceil(used.width) + 18)), 72)
        let desiredHeight = max(lineHeight + 6, ceil(used.height) + 6)
        editor.frame.size = NSSize(width: desiredWidth, height: desiredHeight)
    }

    func textDidChange(_ notification: Notification) {
        guard let editor = inlineTextEditor, let textSession = inlineTextSession else { return }
        resizeInlineTextEditor(editor, maxWidth: textSession.maxWidth)
    }

    // MARK: - Toolbar Placement

    private func updateToolbarPlacement(
        for session: ScreenshotSessionState,
        annotationState: AnnotationCanvasState
    ) {
        guard session.isToolbarVisible,
              session.activeDisplayID == capturedFrame.displayID,
              let selection = session.selection else {
            toolbarHostingView.isHidden = true
            return
        }

        let currentPlacement = renderedToolbarState?.styleBarPlacement ?? .below
        let effectiveStyle = inlineTextSession?.style
            ?? annotationState.selectedAnnotation?.style
            ?? annotationState.currentStyle
        var desiredState = ToolbarRenderState(
            showShadowToggle: session.canToggleWindowShadow,
            isShadowEnabled: session.isWindowShadowEnabled,
            activeTool: annotationState.activeTool,
            selectedAnnotationID: annotationState.selectedAnnotationID,
            selectedAnnotationTool: annotationState.selectedAnnotation?.tool,
            style: effectiveStyle,
            canUndo: annotationState.canUndo,
            canRedo: annotationState.canRedo,
            isEditingInlineText: isEditingInlineText,
            styleBarPlacement: currentPlacement
        )

        if renderedToolbarState != desiredState {
            toolbarHostingView.rootView = AnyView(
                Self.makeToolbarView(state: desiredState, callbacks: callbacks)
            )
            renderedToolbarState = desiredState
        }

        toolbarHostingView.layoutSubtreeIfNeeded()
        var resolvedToolbarSize = resolvedSize(from: toolbarHostingView.fittingSize)

        var layoutResult = ScreenshotToolbarLayout.computeToolbarFrame(
            for: selection,
            toolbarSize: resolvedToolbarSize,
            in: SelectionRect(bounds)
        )

        let expectedStyleBarPlacement: ToolbarStyleBarPlacement = (layoutResult.placement == .below) ? .below : .above
        if desiredState.hasStyleBar && desiredState.styleBarPlacement != expectedStyleBarPlacement {
            desiredState.styleBarPlacement = expectedStyleBarPlacement
            toolbarHostingView.rootView = AnyView(
                Self.makeToolbarView(state: desiredState, callbacks: callbacks)
            )
            renderedToolbarState = desiredState
            toolbarHostingView.layoutSubtreeIfNeeded()
            resolvedToolbarSize = resolvedSize(from: toolbarHostingView.fittingSize)
            layoutResult = ScreenshotToolbarLayout.computeToolbarFrame(
                for: selection,
                toolbarSize: resolvedToolbarSize,
                in: SelectionRect(bounds)
            )
        }

        toolbarHostingView.frame = layoutResult.frame.cgRect
        toolbarHostingView.isHidden = false
    }

    private func resolvedSize(from fitting: NSSize) -> ScreenshotSize {
        if fitting.width > 40 && fitting.height > 20 {
            return ScreenshotSize(fitting)
        }
        return Self.defaultToolbarSize
    }

    // MARK: - Mouse, Keyboard & Cursor Handling

    override func flagsChanged(with event: NSEvent) {
        let isShiftPressed = event.modifierFlags.contains(.shift)
        callbacks.onShiftModifierChanged(capturedFrame.displayID, isShiftPressed)
        super.flagsChanged(with: event)
    }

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
        let isShiftPressed = event.modifierFlags.contains(.shift)

        guard let session = currentSession else { return }

        // 若当前正在行内编辑文字，点击输入框外任意画布位置先完成本次文字输入
        let wasEditingText = isEditingInlineText
        if wasEditingText {
            commitInlineTextIfNeeded()
        }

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
                guard let selection = session.selection else { return }
                let hitItem = currentAnnotationState.hitTest(at: screenshotPoint)

                if let activeTool = currentAnnotationState.activeTool {
                    if activeTool == .text {
                        if let hitItem, case .text = hitItem.geometry {
                            if event.clickCount == 2 {
                                beginInlineTextEditing(at: screenshotPoint, selection: selection, existingItem: hitItem)
                            } else {
                                NSCursor.closedHand.set()
                                callbacks.onBeginAnnotationMove(capturedFrame.displayID, hitItem.id, screenshotPoint)
                            }
                            return
                        }
                        if wasEditingText {
                            // 刚结束上一个文本编辑时，此次点击仅完成提交，不立即误开第二个空文本框
                            return
                        }
                        beginInlineTextEditing(at: screenshotPoint, selection: selection, existingItem: nil)
                        return
                    }

                    if activeTool == .stepNumber,
                       let hitItem,
                       case .stepNumber = hitItem.geometry {
                        NSCursor.closedHand.set()
                        callbacks.onBeginAnnotationMove(capturedFrame.displayID, hitItem.id, screenshotPoint)
                        return
                    }

                    // 当选中已有矢量/文字标注且直接点击它时，允许就地拖拽调整位置；画笔/马赛克/聚光灯与其余区域按激活工具绘制新标注
                    let supportsInToolMoveSelected = activeTool != .pen && activeTool != .mosaic && activeTool != .highlight
                    if supportsInToolMoveSelected,
                       let hitItem,
                       hitItem.id == currentAnnotationState.selectedAnnotationID {
                        if event.clickCount == 2, case .text = hitItem.geometry {
                            beginInlineTextEditing(at: screenshotPoint, selection: selection, existingItem: hitItem)
                        } else {
                            NSCursor.closedHand.set()
                            callbacks.onBeginAnnotationMove(capturedFrame.displayID, hitItem.id, screenshotPoint)
                        }
                        return
                    }

                    NSCursor.crosshair.set()
                    callbacks.onBeginAnnotationDraw(capturedFrame.displayID, screenshotPoint, isShiftPressed)
                } else {
                    // 未激活绘图工具（指针模式）：命中已有标注则选中并移动，命中空处则平移选区或双击发送
                    if let hitItem {
                        if event.clickCount == 2, case .text = hitItem.geometry {
                            beginInlineTextEditing(at: screenshotPoint, selection: selection, existingItem: hitItem)
                        } else {
                            NSCursor.closedHand.set()
                            callbacks.onBeginAnnotationMove(capturedFrame.displayID, hitItem.id, screenshotPoint)
                        }
                        return
                    }

                    callbacks.onSelectAnnotationID(capturedFrame.displayID, nil)
                    if event.clickCount == 2 {
                        callbacks.onDoubleClickCommit()
                        return
                    }
                    NSCursor.closedHand.set()
                    callbacks.onBeginMove(capturedFrame.displayID, screenshotPoint)
                }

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
        let isShiftPressed = event.modifierFlags.contains(.shift)
        callbacks.onShiftModifierChanged(capturedFrame.displayID, isShiftPressed)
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

        if let editor = inlineTextEditor, editor.frame.contains(point) {
            NSCursor.iBeam.set()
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

        let screenshotPoint = ScreenshotPoint(point)
        switch session.hitTest(at: screenshotPoint, on: capturedFrame.displayID) {
        case let .handle(handle):
            cursor(for: handle).set()
        case .interior:
            let hitItem = currentAnnotationState.hitTest(at: screenshotPoint)
            if let activeTool = currentAnnotationState.activeTool {
                if activeTool == .text {
                    if let hitItem, case .text = hitItem.geometry {
                        NSCursor.openHand.set()
                    } else {
                        NSCursor.iBeam.set()
                    }
                } else if activeTool == .stepNumber {
                    if let hitItem, case .stepNumber = hitItem.geometry {
                        NSCursor.openHand.set()
                    } else {
                        NSCursor.crosshair.set()
                    }
                } else if activeTool != .pen && activeTool != .mosaic && activeTool != .highlight,
                          let hitItem,
                          hitItem.id == currentAnnotationState.selectedAnnotationID {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.crosshair.set()
                }
            } else if hitItem != nil {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.openHand.set()
            }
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

/// 专用于选区内文字标注的行内透明 `NSTextView`（拦截 `⌘Return` 与 `Esc` 完成输入）。
@MainActor
private final class InlineAnnotationTextView: NSTextView {
    var onCommitShortcut: (() -> Void)?
    var onCancelShortcut: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onCancelShortcut?()
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if (event.keyCode == 36 || event.keyCode == 76) && flags.contains(.command) {
            onCommitShortcut?()
            return
        }
        if event.keyCode == 53 && flags.isEmpty {
            onCancelShortcut?()
            return
        }
        super.keyDown(with: event)
    }
}
