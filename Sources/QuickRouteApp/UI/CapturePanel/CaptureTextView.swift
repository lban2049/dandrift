import AppKit
import QuickRouteCore
import SwiftUI

/// 支持占位符、自适应高度（默认约 8 行后内部滚动）与中英文 IME 立即输入的原生 `NSTextView` 封装。
struct CaptureTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    var placeholder: String = "在这里直接输入想法，支持 Markdown 与 #标签..."
    var isEditable: Bool = true
    var onPasteImageIfAvailable: () -> Bool
    var onPastePlainText: () -> Void
    var onEscape: () -> Void
    var onSubmit: () -> Void

    static let minHeight: CGFloat = CGFloat(CaptureEditorResizeMetrics.defaultMinHeight)
    static let maxHeight: CGFloat = CGFloat(CaptureEditorResizeMetrics.defaultAutoMaxHeight)

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = QuickRouteEditorScrollView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let textView = QuickRouteTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 0, height: 4)
        textView.textContainer?.lineFragmentPadding = 2
        textView.textContainer?.widthTracksTextView = true

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 1.35
        textView.defaultParagraphStyle = paragraphStyle
        textView.typingAttributes = [
            .font: NSFont.systemFont(ofSize: 15, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraphStyle
        ]
        textView.font = NSFont.systemFont(ofSize: 15, weight: .regular)
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor

        textView.placeholderText = placeholder
        textView.string = text
        textView.isEditable = isEditable
        textView.onPasteImageIfAvailable = onPasteImageIfAvailable
        textView.onPastePlainText = onPastePlainText
        textView.onEscape = onEscape
        textView.onSubmit = onSubmit

        scrollView.documentView = textView
        context.coordinator.textView = textView

        DispatchQueue.main.async {
            context.coordinator.recalculateHeight()
        }

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? QuickRouteTextView else {
            return
        }

        textView.placeholderText = placeholder
        textView.isEditable = isEditable
        textView.onPasteImageIfAvailable = onPasteImageIfAvailable
        textView.onPastePlainText = onPastePlainText
        textView.onEscape = onEscape
        textView.onSubmit = onSubmit

        if textView.string != text && !textView.hasMarkedText() {
            let selectedRanges = textView.selectedRanges
            textView.string = text
            let maxLength = (text as NSString).length
            let validRanges = selectedRanges.compactMap { value -> NSValue? in
                let range = value.rangeValue
                guard range.location <= maxLength else { return nil }
                let clampedLength = min(range.length, maxLength - range.location)
                return NSValue(range: NSRange(location: range.location, length: clampedLength))
            }
            if !validRanges.isEmpty {
                textView.selectedRanges = validRanges
            }
            textView.needsDisplay = true
        }

        context.coordinator.recalculateHeight()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CaptureTextEditor
        weak var textView: QuickRouteTextView?

        init(_ parent: CaptureTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            let updated = textView.string
            if parent.text != updated {
                parent.text = updated
            }
            textView.needsDisplay = true
            recalculateHeight()
        }

        func recalculateHeight() {
            guard let textView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                return
            }

            layoutManager.ensureLayout(for: textContainer)
            let usedRect = layoutManager.usedRect(for: textContainer)
            let verticalInset = textView.textContainerInset.height * 2
            let rawHeight = ceil(usedRect.height + verticalInset + 4)
            let clamped = CGFloat(
                CaptureEditorResizeMetrics.clampAutoHeight(Double(rawHeight))
            )

            if abs(parent.measuredHeight - clamped) > 0.5 {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if abs(self.parent.measuredHeight - clamped) > 0.5 {
                        self.parent.measuredHeight = clamped
                    }
                }
            }
        }
    }
}

/// 定制 `NSTextView` 子类，处理占位符绘制、无主菜单栏时的标准编辑键及 `Cmd+V` 贴图 / `Esc` 拦截。
final class QuickRouteTextView: NSTextView {
    var placeholderText: String = ""
    var onPasteImageIfAvailable: (() -> Bool)?
    var onPastePlainText: (() -> Void)?
    var onEscape: (() -> Void)?
    var onSubmit: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard string.isEmpty, !placeholderText.isEmpty else {
            return
        }

        let inset = textContainerInset
        let padding = textContainer?.lineFragmentPadding ?? 0
        let rect = NSRect(
            x: inset.width + padding,
            y: inset.height,
            width: max(0, bounds.width - (inset.width + padding) * 2),
            height: max(0, bounds.height - inset.height * 2)
        )

        let paragraphStyle = defaultParagraphStyle ?? NSParagraphStyle.default
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 15),
            .foregroundColor: NSColor.placeholderTextColor,
            .paragraphStyle: paragraphStyle
        ]
        (placeholderText as NSString).draw(in: rect, withAttributes: attributes)
    }

    override func paste(_ sender: Any?) {
        if onPasteImageIfAvailable?() == true {
            return
        }
        super.paste(sender)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        if let onPastePlainText {
            onPastePlainText()
            return
        }
        super.pasteAsPlainText(sender)
    }

    /// 以纯文本形式插入内容到当前选区，保留撤销栈与委托通知。
    func insertPlainText(_ text: String) {
        let range = selectedRange()
        guard shouldChangeText(in: range, replacementString: text) else {
            return
        }
        replaceCharacters(in: range, with: text)
        didChangeText()
    }

    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() {
            super.cancelOperation(sender)
            return
        }
        onEscape?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()

        // Cmd + Enter 发送
        if flags == .command && (event.keyCode == 36 || event.keyCode == 76) {
            onSubmit?()
            return true
        }

        // Cmd + Shift + V 纯文本粘贴
        if flags == [.command, .shift] && key == "v" {
            pasteAsPlainText(nil)
            return true
        }

        // Cmd + V 优先贴图，否则粘贴文本
        if flags == .command && key == "v" {
            paste(nil)
            return true
        }

        // 在 LSUIElement 纯菜单栏应用中，确保无标准 Edit 菜单时常用文本编辑键依然可用
        if flags == .command {
            switch key {
            case "c":
                copy(nil)
                return true
            case "x":
                cut(nil)
                return true
            case "a":
                selectAll(nil)
                return true
            case "z":
                if undoManager?.canUndo == true {
                    undoManager?.undo()
                    return true
                }
            default:
                break
            }
        } else if flags == [.command, .shift] && key == "z" {
            if undoManager?.canRedo == true {
                undoManager?.redo()
                return true
            }
        }

        return super.performKeyEquivalent(with: event)
    }
}

/// 保证用户手动拉高输入框时，`NSTextView` 的最小高度始终铺满可见容器区域，点击空白区域也可直接聚焦输入。
private final class QuickRouteEditorScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let textView = documentView as? NSTextView else {
            return
        }
        let targetMinHeight = max(CaptureTextEditor.minHeight, contentSize.height)
        if abs(textView.minSize.height - targetMinHeight) > 0.5 {
            textView.minSize = NSSize(width: 0, height: targetMinHeight)
            if textView.frame.height < targetMinHeight {
                textView.setFrameSize(NSSize(width: textView.frame.width, height: targetMinHeight))
            }
        }
    }
}
