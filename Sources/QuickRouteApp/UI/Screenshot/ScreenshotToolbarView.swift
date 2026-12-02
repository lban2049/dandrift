import QuickRouteCapture
import SwiftUI

/// 样式条相对于主工具栏的展开方向（工具栏在选区下方时样式条向下展开；翻转至上方或内部底端时向上展开）。
enum ToolbarStyleBarPlacement: Equatable {
    case below
    case above
}

/// 截图选区底部悬浮动作栏：右侧提供多出口快捷操作，左侧接入基础标注工具槽位，并在激活工具/选中标注时展开紧凑样式条，在完整窗口吸附时提供阴影开关。
struct ScreenshotToolbarView<AnnotationSlot: View, StyleBarSlot: View>: View {
    let hasAnnotationTools: Bool
    let hasStyleBar: Bool
    let styleBarPlacement: ToolbarStyleBarPlacement
    let showShadowToggle: Bool
    let isShadowEnabled: Bool
    let onToggleShadow: (() -> Void)?
    let onCancel: () -> Void
    let onSave: () -> Void
    let onCopy: () -> Void
    let onSendToCapturePanel: () -> Void
    @ViewBuilder let annotationSlot: () -> AnnotationSlot
    @ViewBuilder let styleBarSlot: () -> StyleBarSlot

    @State private var hoveredButton: ToolbarButton?

    private enum ToolbarButton {
        case shadow
        case cancel
        case save
        case copy
        case send
    }

    init(
        hasAnnotationTools: Bool = false,
        hasStyleBar: Bool = false,
        styleBarPlacement: ToolbarStyleBarPlacement = .below,
        showShadowToggle: Bool = false,
        isShadowEnabled: Bool = true,
        onToggleShadow: (() -> Void)? = nil,
        onCancel: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onSendToCapturePanel: @escaping () -> Void,
        @ViewBuilder annotationSlot: @escaping () -> AnnotationSlot,
        @ViewBuilder styleBarSlot: @escaping () -> StyleBarSlot
    ) {
        self.hasAnnotationTools = hasAnnotationTools
        self.hasStyleBar = hasStyleBar
        self.styleBarPlacement = styleBarPlacement
        self.showShadowToggle = showShadowToggle
        self.isShadowEnabled = isShadowEnabled
        self.onToggleShadow = onToggleShadow
        self.onCancel = onCancel
        self.onSave = onSave
        self.onCopy = onCopy
        self.onSendToCapturePanel = onSendToCapturePanel
        self.annotationSlot = annotationSlot
        self.styleBarSlot = styleBarSlot
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if hasStyleBar && styleBarPlacement == .above {
                styleBarSlot()
            }

            mainToolbarBar

            if hasStyleBar && styleBarPlacement == .below {
                styleBarSlot()
            }
        }
        .fixedSize()
    }

    private var mainToolbarBar: some View {
        HStack(spacing: 6) {
            if hasAnnotationTools {
                annotationSlot()

                Divider()
                    .frame(height: 18)
                    .opacity(0.35)
                    .padding(.horizontal, 2)
            }

            if showShadowToggle {
                shadowToggleButton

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

    private var shadowToggleButton: some View {
        Button {
            onToggleShadow?()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isShadowEnabled ? "square.filled.on.square" : "square.on.square")
                    .font(.system(size: 11.5, weight: .medium))
                Text("阴影")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(isShadowEnabled ? Color.accentColor : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isShadowEnabled
                            ? Color.accentColor.opacity(hoveredButton == .shadow ? 0.22 : 0.14)
                            : (hoveredButton == .shadow ? Color.primary.opacity(0.11) : Color.primary.opacity(0.04))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        isShadowEnabled ? Color.accentColor.opacity(0.45) : Color.clear,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hoveredButton = $0 ? .shadow : (hoveredButton == .shadow ? nil : hoveredButton) }
        .help(isShadowEnabled ? "窗口柔和阴影已开启（点击关闭）" : "窗口柔和阴影已关闭（点击开启）")
    }
}

extension ScreenshotToolbarView where AnnotationSlot == EmptyView, StyleBarSlot == EmptyView {
    init(
        showShadowToggle: Bool = false,
        isShadowEnabled: Bool = true,
        onToggleShadow: (() -> Void)? = nil,
        onCancel: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onSendToCapturePanel: @escaping () -> Void
    ) {
        self.init(
            hasAnnotationTools: false,
            hasStyleBar: false,
            styleBarPlacement: .below,
            showShadowToggle: showShadowToggle,
            isShadowEnabled: isShadowEnabled,
            onToggleShadow: onToggleShadow,
            onCancel: onCancel,
            onSave: onSave,
            onCopy: onCopy,
            onSendToCapturePanel: onSendToCapturePanel,
            annotationSlot: { EmptyView() },
            styleBarSlot: { EmptyView() }
        )
    }
}
