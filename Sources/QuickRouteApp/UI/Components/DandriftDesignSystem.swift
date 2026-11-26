import QuickRouteCore
import SwiftUI

// MARK: - Surface & Card

/// 统一卡片容器：圆角 `12px`，深浅模式自适应微弱表面填充与极淡 `1px` 描边，无多余阴影。
struct DandriftCard<Content: View>: View {
    var cornerRadius: CGFloat = 12
    var padding: CGFloat = 0
    var fillOpacity: Double = 0.035
    var borderOpacity: Double = 0.08
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(fillOpacity))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(borderOpacity), lineWidth: 1)
            )
    }
}

// MARK: - Settings Section & Rows

/// 标准设置区段：规范区段标题（可选图标与右侧操作）+ `DandriftCard` 容器。
struct SettingsSection<Trailing: View, Content: View>: View {
    let title: String
    var systemImage: String? = nil
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    init(
        _ title: String,
        systemImage: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.3)

                Spacer(minLength: 8)

                trailing()
            }
            .padding(.horizontal, 2)

            DandriftCard {
                VStack(alignment: .leading, spacing: 0) {
                    content()
                }
            }
        }
    }
}

extension SettingsSection where Trailing == EmptyView {
    init(
        _ title: String,
        systemImage: String? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = { EmptyView() }
        self.content = content
    }
}

/// 设置卡片内行分隔线。
struct SettingsCardDivider: View {
    var body: some View {
        Divider()
            .opacity(0.45)
            .padding(.horizontal, 14)
    }
}

/// 标准 macOS 设置行：左侧标题 + 可选副说明，右侧严格右对齐控件。
struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// 统一带边框圆角输入控件（`8px` 圆角、`8px 10px` 内边距、极淡描边）。
struct DandriftTextFieldStyle: ViewModifier {
    var isMonospaced: Bool = false

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(isMonospaced ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.11), lineWidth: 1)
            )
    }
}

extension View {
    func dandriftTextField(monospaced: Bool = false) -> some View {
        modifier(DandriftTextFieldStyle(isMonospaced: monospaced))
    }
}

/// 固定宽度左标签（`110pt`）+ 右侧占满宽度的圆角输入框。
struct SettingsInputRow<Trailing: View>: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var isMonospaced: Bool = true
    var isSecure: Bool = false
    @ViewBuilder let trailing: () -> Trailing

    init(
        _ label: String,
        placeholder: String,
        text: Binding<String>,
        isMonospaced: Bool = true,
        isSecure: Bool = false,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.label = label
        self.placeholder = placeholder
        self._text = text
        self.isMonospaced = isMonospaced
        self.isSecure = isSecure
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)

            HStack(spacing: 8) {
                Group {
                    if isSecure {
                        SecureField(placeholder, text: $text)
                    } else {
                        TextField(placeholder, text: $text)
                    }
                }
                .dandriftTextField(monospaced: isMonospaced)

                trailing()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

extension SettingsInputRow where Trailing == EmptyView {
    init(
        _ label: String,
        placeholder: String,
        text: Binding<String>,
        isMonospaced: Bool = true,
        isSecure: Bool = false
    ) {
        self.label = label
        self.placeholder = placeholder
        self._text = text
        self.isMonospaced = isMonospaced
        self.isSecure = isSecure
        self.trailing = { EmptyView() }
    }
}

/// 统一多行模板 / Frontmatter 代码编辑器：等宽字体、圆角 `8px`、消除原生白底锯齿。
struct SettingsCodeEditor: View {
    @Binding var text: String
    var minHeight: CGFloat = 72
    var maxHeight: CGFloat? = nil

    var body: some View {
        TextEditor(text: $text)
            .scrollContentBackground(.hidden)
            .font(.system(size: 12, design: .monospaced))
            .padding(8)
            .frame(minHeight: minHeight, maxHeight: maxHeight)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.11), lineWidth: 1)
            )
    }
}

// MARK: - Badges & Pills

/// 精致键盘键帽徽标（如 `⌥ Space`、`⌥⇧S`、`⌘↩`）。
struct KeycapBadge: View {
    let text: String
    var fontSize: CGFloat = 10.5

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.065))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.13), lineWidth: 0.75)
            )
    }
}

/// 统一语义状态胶囊：带 `6px` 语义色圆点 + 清晰文案。
struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)

            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(color.opacity(0.12))
        )
        .overlay(
            Capsule()
                .strokeBorder(color.opacity(0.24), lineWidth: 0.75)
        )
    }
}

/// 开发版 `DEV` 标识徽标。
struct DevEnvironmentBadge: View {
    var compact: Bool = false

    var body: some View {
        Text("DEV")
            .font(.system(size: compact ? 9 : 10, weight: .bold, design: .monospaced))
            .padding(.horizontal, compact ? 5 : 6.5)
            .padding(.vertical, compact ? 1.5 : 2)
            .background(Color.orange.opacity(0.15))
            .foregroundStyle(.orange)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.orange.opacity(0.38), lineWidth: 0.75)
            )
    }
}

/// 统一诊断与结果提示条。
struct DiagnosticBanner: View {
    let message: String
    let isError: Bool
    var selectable: Bool = false

    var body: some View {
        let tint: Color = isError ? .red : .green
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .padding(.top, 1.5)

            Group {
                if selectable {
                    Text(message)
                        .textSelection(.enabled)
                } else {
                    Text(message)
                }
            }
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(isError ? .red : .primary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 1)
        )
    }
}

// MARK: - Helpers & FlowLayout

enum DestinationVisuals {
    static func iconName(for kind: DestinationKind) -> String {
        switch kind {
        case .markdown:
            return "doc.text"
        case .flomo:
            return "note.text"
        case .x:
            return "at"
        case .jike:
            return "bubble.left.and.bubble.right"
        case .customWebhook:
            return "network"
        }
    }

    static func channelBadgeTitle(for destination: DestinationConfig) -> String {
        destination.isPublicChannel ? "公域" : "私域"
    }

    static func channelBadgeColor(for destination: DestinationConfig) -> Color {
        destination.isPublicChannel ? .orange : .green
    }
}

/// 自适应折行流式布局（用于悬浮窗出口芯片栏、菜单栏出口胶囊速览与模板变量按钮）。
struct FlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    init(horizontalSpacing: CGFloat = 6, verticalSpacing: CGFloat = 6) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    init(spacing: CGFloat, lineSpacing: CGFloat) {
        self.horizontalSpacing = spacing
        self.verticalSpacing = lineSpacing
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let itemSizes = subviews.map { subview in
            let size = subview.sizeThatFits(.unspecified)
            return FlowLayoutItemSize(width: Double(size.width), height: Double(size.height))
        }
        let maxWidth = proposal.width.map(Double.init) ?? .infinity
        let result = FlowLayoutMetrics.layout(
            itemSizes: itemSizes,
            maxWidth: maxWidth,
            horizontalSpacing: Double(horizontalSpacing),
            verticalSpacing: Double(verticalSpacing)
        )
        let resolvedWidth: CGFloat
        if let proposedWidth = proposal.width, proposedWidth.isFinite {
            resolvedWidth = proposedWidth
        } else {
            resolvedWidth = CGFloat(result.totalWidth)
        }
        return CGSize(width: resolvedWidth, height: CGFloat(result.totalHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let itemSizes = subviews.map { subview in
            let size = subview.sizeThatFits(.unspecified)
            return FlowLayoutItemSize(width: Double(size.width), height: Double(size.height))
        }
        let result = FlowLayoutMetrics.layout(
            itemSizes: itemSizes,
            maxWidth: Double(bounds.width),
            horizontalSpacing: Double(horizontalSpacing),
            verticalSpacing: Double(verticalSpacing)
        )
        for (subview, placement) in zip(subviews, result.placements) {
            subview.place(
                at: CGPoint(
                    x: bounds.minX + CGFloat(placement.x),
                    y: bounds.minY + CGFloat(placement.y)
                ),
                proposal: ProposedViewSize(
                    width: CGFloat(placement.width),
                    height: CGFloat(placement.height)
                )
            )
        }
    }
}
