import QuickRouteCapture
import SwiftUI

/// 截图选区底部悬浮动作栏：右侧提供多出口快捷操作，左侧预留未来标注工具扩展槽位。
struct ScreenshotToolbarView<AnnotationSlot: View>: View {
    let hasAnnotationTools: Bool
    let onCancel: () -> Void
    let onSave: () -> Void
    let onCopy: () -> Void
    let onSendToCapturePanel: () -> Void
    @ViewBuilder let annotationSlot: () -> AnnotationSlot

    @State private var hoveredButton: ToolbarButton?

    private enum ToolbarButton {
        case cancel
        case save
        case copy
        case send
    }

    init(
        hasAnnotationTools: Bool = false,
        onCancel: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onSendToCapturePanel: @escaping () -> Void,
        @ViewBuilder annotationSlot: @escaping () -> AnnotationSlot
    ) {
        self.hasAnnotationTools = hasAnnotationTools
        self.onCancel = onCancel
        self.onSave = onSave
        self.onCopy = onCopy
        self.onSendToCapturePanel = onSendToCapturePanel
        self.annotationSlot = annotationSlot
    }

    var body: some View {
        HStack(spacing: 6) {
            if hasAnnotationTools {
                annotationSlot()

                Divider()
                    .frame(height: 18)
                    .opacity(0.35)
                    .padding(.horizontal, 2)
            }

            // 取消 (Esc)
            secondaryIconButton(
                id: .cancel,
                systemImage: "xmark",
                helpText: "取消 (Esc)",
                action: onCancel
            )

            // 保存到本地 (⌘S)
            secondaryActionButton(
                id: .save,
                title: "保存",
                systemImage: "square.and.arrow.down",
                shortcutHint: "⌘S",
                helpText: "保存到本地 (⌘S)",
                action: onSave
            )

            // 仅复制到剪贴板 (⌘C)
            secondaryActionButton(
                id: .copy,
                title: "复制",
                systemImage: "doc.on.doc",
                shortcutHint: "⌘C",
                helpText: "仅复制到剪贴板 (⌘C)",
                action: onCopy
            )

            // 发送到分发页（主操作，Enter / 双击选区内部）
            Button(action: onSendToCapturePanel) {
                HStack(spacing: 5) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("发送到分发页")
                        .font(.system(size: 12, weight: .semibold))
                    Text("↩")
                        .font(.system(size: 10.5, weight: .medium))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.white.opacity(0.22))
                        )
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(Color.accentColor.opacity(hoveredButton == .send ? 0.92 : 1.0))
                )
            }
            .buttonStyle(.plain)
            .onHover { hoveredButton = $0 ? .send : (hoveredButton == .send ? nil : hoveredButton) }
            .help("发送到分发页 (Enter / 双击选区内部)")
        }
        .fixedSize()
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .background(
            VisualEffectView(material: .hudWindow, blendingMode: .withinWindow, state: .active)
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 12, x: 0, y: 4)
    }

    private func secondaryIconButton(
        id: ToolbarButton,
        systemImage: String,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(hoveredButton == id ? Color.primary.opacity(0.11) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { hoveredButton = $0 ? id : (hoveredButton == id ? nil : hoveredButton) }
        .help(helpText)
    }

    private func secondaryActionButton(
        id: ToolbarButton,
        title: String,
        systemImage: String,
        shortcutHint: String,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(shortcutHint)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hoveredButton == id ? Color.primary.opacity(0.11) : Color.primary.opacity(0.04))
            )
        }
        .buttonStyle(.plain)
        .onHover { hoveredButton = $0 ? id : (hoveredButton == id ? nil : hoveredButton) }
        .help(helpText)
    }
}

extension ScreenshotToolbarView where AnnotationSlot == EmptyView {
    init(
        onCancel: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onSendToCapturePanel: @escaping () -> Void
    ) {
        self.init(
            hasAnnotationTools: false,
            onCancel: onCancel,
            onSave: onSave,
            onCopy: onCopy,
            onSendToCapturePanel: onSendToCapturePanel,
            annotationSlot: { EmptyView() }
        )
    }
}
