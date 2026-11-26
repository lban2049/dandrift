import AppKit
import QuickRouteCore
import SwiftUI

/// 全屏空间兼容的无边框浮动捕捉面板窗口（`NSPanel`）。
///
/// 配置为 `.nonactivatingPanel` + `.borderless` + `[.canJoinAllSpaces, .fullScreenAuxiliary]`，
/// 可在全屏 IDE 或浏览器上方呼出而不触发 Space 切换动画，并拦截浮窗内全键盘快捷键。
@MainActor
final class CapturePanelWindow: NSPanel, NSWindowDelegate {
    /// 规范规定的浮窗固定宽度（`560px`）。
    static let panelWidth: CGFloat = 560

    struct KeyActions {
        var onEscape: () -> Void
        var onSubmit: () -> Void
        var onToggleDestination: (Int) -> Void
        var onRemoveLastImage: () -> Bool
        var onCopyBackup: () -> Void
        var onOpenSettings: () -> Void
        var onPasteImageIfAvailable: () -> Bool
        var onPastePlainText: () -> Void
        var onResignKey: () -> Void
        var isLightboxOpen: () -> Bool
        var onCloseLightbox: () -> Void
    }

    private var keyActions: KeyActions
    private var hostingView: NSHostingView<AnyView>?
    private var nonMovableRects: [CGRect] = []

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init<Content: View>(rootView: Content, keyActions: KeyActions) {
        self.keyActions = keyActions

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 240),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )

        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.hidesOnDeactivate = false
        self.isMovableByWindowBackground = true
        self.isReleasedWhenClosed = false
        self.animationBehavior = .utilityWindow
        self.delegate = self

        let hosting = NSHostingView(rootView: AnyView(rootView))
        hosting.translatesAutoresizingMaskIntoConstraints = true
        self.hostingView = hosting
        self.contentView = hosting
    }

    func updateActions(_ actions: KeyActions) {
        self.keyActions = actions
    }

    /// 更新禁止触发背景拖拽移动窗口的区域（基于根视图顶部原点坐标系）。
    func updateNonMovableRects(_ rects: [CGRect]) {
        self.nonMovableRects = rects
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            // 在进入 AppKit 窗口背景拖拽判定前动态关闭交互区（如缩略图条、按钮、芯片）的窗体移动能力
            isMovableByWindowBackground = !isPointInNonMovableRegion(event.locationInWindow)
        case .leftMouseUp:
            isMovableByWindowBackground = true
        default:
            break
        }
        super.sendEvent(event)
    }

    /// 定位到当前鼠标所在屏幕的横向居中、纵向偏上约 22% 处，并依据 SwiftUI 内容自适应高度。
    func positionOnActiveMouseScreen() {
        let screen = Self.screenContainingMouse()
        let visible = screen.visibleFrame
        let targetSize = fittedPanelSize(maxHeight: visible.height * 0.8)

        let originX = visible.midX - targetSize.width / 2
        let topY = visible.maxY - visible.height * 0.22
        let clampedOriginY = max(visible.minY + 24, min(topY - targetSize.height, visible.maxY - targetSize.height - 12))

        setFrame(
            NSRect(x: originX, y: clampedOriginY, width: targetSize.width, height: targetSize.height),
            display: true
        )
    }

    /// 内容变化时更新窗口高度，同时尽量保持窗口顶部边缘位置稳定。
    func updateSizePreservingTopEdge() {
        guard isVisible else { return }
        let screen = self.screen ?? Self.screenContainingMouse()
        let visible = screen.visibleFrame
        let targetSize = fittedPanelSize(maxHeight: visible.height * 0.8)

        let currentTopY = frame.maxY
        let newOriginY = max(visible.minY + 24, currentTopY - targetSize.height)
        let newFrame = NSRect(x: frame.origin.x, y: newOriginY, width: targetSize.width, height: targetSize.height)

        if abs(newFrame.height - frame.height) > 0.5 || abs(newFrame.width - frame.width) > 0.5 {
            setFrame(newFrame, display: true)
        }
    }

    /// 弹出浮窗、定位并立即聚焦到正文输入区。
    func presentAndFocus() {
        positionOnActiveMouseScreen()
        orderFrontRegardless()
        makeKey()
        focusTextEditor()

        // 首次展示时若 SwiftUI 宿主视图尚未完成首个布局周期，在下一帧补一次焦点与尺寸校准。
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible else { return }
            self.updateSizePreservingTopEdge()
            self.focusTextEditor()
        }
    }

    /// 将键盘第一响应者聚焦到内部 `QuickRouteTextView`。
    func focusTextEditor() {
        guard let root = contentView,
              let textView = findTextView(in: root) else {
            return
        }
        if firstResponder !== textView {
            makeFirstResponder(textView)
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard attachedSheet == nil, !keyActions.isLightboxOpen() else {
            return
        }
        keyActions.onResignKey()
    }

    // MARK: - Keyboard Routing

    override func cancelOperation(_ sender: Any?) {
        handleEscapeEvent()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()

        // Esc：先处理 IME 组合输入或图片放大弹窗，再交由状态机判定关闭/确认
        if event.keyCode == 53 && flags.isEmpty {
            if let textView = firstResponder as? NSTextView, textView.hasMarkedText() {
                return super.performKeyEquivalent(with: event)
            }
            handleEscapeEvent()
            return true
        }

        // Cmd + Enter：发送 / 重试失败项
        if flags == .command && (event.keyCode == 36 || event.keyCode == 76) {
            keyActions.onSubmit()
            return true
        }

        // Cmd + 1..9：按 sortOrder 切换第 1..9 个启用出口
        if flags == .command, let key, let number = Int(key), (1...9).contains(number) {
            keyActions.onToggleDestination(number)
            return true
        }

        // Cmd + Backspace：移除最后一张预览图
        if flags == .command && event.keyCode == 51 {
            if keyActions.onRemoveLastImage() {
                return true
            }
        }

        // Cmd + Shift + C：复制全文 + 首图应急备份
        if flags == [.command, .shift] && key == "c" {
            keyActions.onCopyBackup()
            return true
        }

        // Cmd + ,：打开设置与权限窗口
        if flags == .command && key == "," {
            keyActions.onOpenSettings()
            return true
        }

        // Cmd + Shift + V：强制纯文本粘贴
        if flags == [.command, .shift] && key == "v" {
            keyActions.onPastePlainText()
            return true
        }

        // Cmd + V：若剪贴板有图片则保存并附加，否则走标准文本粘贴
        if flags == .command && key == "v" {
            if keyActions.onPasteImageIfAvailable() {
                return true
            }
        }

        return super.performKeyEquivalent(with: event)
    }

    // MARK: - Helpers

    private func isPointInNonMovableRegion(_ windowPoint: NSPoint) -> Bool {
        guard let hostingView else {
            return false
        }
        var point = hostingView.convert(windowPoint, from: nil)
        if !hostingView.isFlipped {
            point.y = hostingView.bounds.height - point.y
        }
        let regions = nonMovableRects.map {
            AttachmentStripDragMetrics.RegionRect(
                x: Double($0.origin.x),
                y: Double($0.origin.y),
                width: Double($0.size.width),
                height: Double($0.size.height)
            )
        }
        return AttachmentStripDragMetrics.isPointInProtectedRegions(
            x: Double(point.x),
            y: Double(point.y),
            regions: regions
        )
    }

    private func handleEscapeEvent() {
        if keyActions.isLightboxOpen() {
            keyActions.onCloseLightbox()
            return
        }
        keyActions.onEscape()
    }

    private func fittedPanelSize(maxHeight: CGFloat) -> NSSize {
        guard let hostingView else {
            return NSSize(width: Self.panelWidth, height: 240)
        }
        hostingView.layoutSubtreeIfNeeded()
        let rawSize = hostingView.fittingSize
        let clampedHeight = min(max(rawSize.height, 190), maxHeight)
        return NSSize(width: Self.panelWidth, height: clampedHeight)
    }

    private func findTextView(in view: NSView) -> QuickRouteTextView? {
        if let textView = view as? QuickRouteTextView {
            return textView
        }
        for subview in view.subviews {
            if let found = findTextView(in: subview) {
                return found
            }
        }
        return nil
    }

    private static func screenContainingMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        if let matched = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) {
            return matched
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }
}
