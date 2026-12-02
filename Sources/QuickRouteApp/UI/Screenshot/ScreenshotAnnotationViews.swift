import QuickRouteCapture
import SwiftUI

/// 截图底部工具栏左侧标注工具与撤销/重做槽位视图。
struct ScreenshotAnnotationToolbarSlot: View {
    let activeTool: AnnotationTool?
    let canUndo: Bool
    let canRedo: Bool
    let onToggleTool: (AnnotationTool) -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void

    @State private var hoveredItem: HoveredItem?

    private enum HoveredItem: Hashable {
        case tool(AnnotationTool)
        case undo
        case redo
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(AnnotationTool.allCases, id: \.self) { tool in
                toolButton(for: tool)
            }

            Divider()
                .frame(height: 16)
                .opacity(0.32)
                .padding(.horizontal, 3)

            historyButton(
                item: .undo,
                systemImage: "arrow.uturn.backward",
                isEnabled: canUndo,
                helpText: "撤销 (⌘Z)",
                action: onUndo
            )

            historyButton(
                item: .redo,
                systemImage: "arrow.uturn.forward",
                isEnabled: canRedo,
                helpText: "重做 (⇧⌘Z)",
                action: onRedo
            )
        }
    }

    private func toolButton(for tool: AnnotationTool) -> some View {
        let isActive = activeTool == tool
        let isHovered = hoveredItem == .tool(tool)

        return Button {
            onToggleTool(tool)
        } label: {
            Image(systemName: tool.systemImageName)
                .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? Color.accentColor : .primary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            isActive
                                ? Color.accentColor.opacity(isHovered ? 0.24 : 0.16)
                                : (isHovered ? Color.primary.opacity(0.11) : Color.clear)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            isActive ? Color.accentColor.opacity(0.55) : Color.clear,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .onHover { hovered in
            hoveredItem = hovered ? .tool(tool) : (hoveredItem == .tool(tool) ? nil : hoveredItem)
        }
        .help(tooltip(for: tool))
    }

    private func historyButton(
        item: HoveredItem,
        systemImage: String,
        isEnabled: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredItem == item && isEnabled

        return Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isEnabled ? .primary : .tertiary)
                .frame(width: 24, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.11) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1.0 : 0.42)
        .onHover { hovered in
            hoveredItem = hovered ? item : (hoveredItem == item ? nil : hoveredItem)
        }
        .help(helpText)
    }

    private func tooltip(for tool: AnnotationTool) -> String {
        switch tool {
        case .rectangle:
            return "矩形框（按住 Shift 锁定正方形，再次点击退出）"
        case .ellipse:
            return "椭圆框（按住 Shift 锁定正圆，再次点击退出）"
        case .arrow:
            return "箭头标注（再次点击退出）"
        case .pen:
            return "画笔自由绘制（再次点击退出）"
        case .text:
            return "文字标注（点击选区输入，⌘↩ 完成）"
        case .mosaic:
            return "马赛克 / 高斯模糊打码（支持框选与涂抹，再次点击退出）"
        case .stepNumber:
            return "步骤序号标注 ①②③（点击选区自动递增放置，再次点击退出）"
        case .highlight:
            return "高亮聚光灯（框选重点区域并压暗周围，支持多框叠加，再次点击退出）"
        }
    }
}

/// 激活标注工具或选中已有标注时展开的自适应紧凑二级样式条（颜色+大小 / 马赛克模式+强度 / 聚光灯暗度）。
struct ScreenshotAnnotationStyleBar: View {
    let style: AnnotationStyle
    let effectiveTool: AnnotationTool?
    let isDrawingMosaicToolActive: Bool
    let onSelectColor: (AnnotationColorPreset) -> Void
    let onSelectSizeTier: (AnnotationSizeTier) -> Void
    let onSelectMosaicKind: (AnnotationMosaicKind) -> Void
    let onSelectMosaicDrawMode: (AnnotationMosaicDrawMode) -> Void

    @State private var hoveredTier: AnnotationSizeTier?
    @State private var hoveredMosaicKind: AnnotationMosaicKind?
    @State private var hoveredMosaicDrawMode: AnnotationMosaicDrawMode?

    var body: some View {
        HStack(spacing: 8) {
            switch effectiveTool {
            case .mosaic:
                mosaicKindGroup

                if isDrawingMosaicToolActive {
                    styleDivider
                    mosaicDrawModeGroup
                }

                styleDivider
                sizeTierGroup(
                    labelProvider: \.mosaicIntensityDisplayName,
                    helpPrefix: "打码强度"
                )

            case .highlight:
                Text("遮罩")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 2)

                sizeTierGroup(
                    labelProvider: \.highlightDimDisplayName,
                    helpPrefix: "聚光灯暗度"
                )

            case .rectangle, .ellipse, .arrow, .pen, .text, .stepNumber, .none:
                HStack(spacing: 6) {
                    ForEach(AnnotationColorPreset.allCases, id: \.self) { preset in
                        colorSwatch(preset)
                    }
                }

                styleDivider

                sizeTierGroup(
                    labelProvider: \.displayName,
                    helpPrefix: effectiveTool == .text ? "字号" : (effectiveTool == .stepNumber ? "序号大小" : "粗细/字号")
                )
            }
        }
        .fixedSize()
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            VisualEffectView(material: .hudWindow, blendingMode: .withinWindow, state: .active)
        )
        .clipShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 3)
    }

    private var styleDivider: some View {
        Divider()
            .frame(height: 14)
            .opacity(0.32)
    }

    private var mosaicKindGroup: some View {
        HStack(spacing: 3) {
            ForEach(AnnotationMosaicKind.allCases, id: \.self) { kind in
                let isSelected = style.mosaicKind == kind
                let isHovered = hoveredMosaicKind == kind
                optionPillButton(
                    title: kind.displayName,
                    isSelected: isSelected,
                    isHovered: isHovered,
                    helpText: "打码方式：\(kind.displayName)",
                    onHoverChanged: { hovered in
                        hoveredMosaicKind = hovered ? kind : (hoveredMosaicKind == kind ? nil : hoveredMosaicKind)
                    },
                    action: { onSelectMosaicKind(kind) }
                )
            }
        }
    }

    private var mosaicDrawModeGroup: some View {
        HStack(spacing: 3) {
            ForEach(AnnotationMosaicDrawMode.allCases, id: \.self) { mode in
                let isSelected = style.mosaicDrawMode == mode
                let isHovered = hoveredMosaicDrawMode == mode
                optionPillButton(
                    title: mode.displayName,
                    isSelected: isSelected,
                    isHovered: isHovered,
                    helpText: "绘制方式：\(mode.displayName)",
                    onHoverChanged: { hovered in
                        hoveredMosaicDrawMode = hovered ? mode : (hoveredMosaicDrawMode == mode ? nil : hoveredMosaicDrawMode)
                    },
                    action: { onSelectMosaicDrawMode(mode) }
                )
            }
        }
    }

    private func optionPillButton(
        title: String,
        isSelected: Bool,
        isHovered: Bool,
        helpText: String,
        onHoverChanged: @escaping (Bool) -> Void,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.accentColor : .primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isSelected
                                ? Color.accentColor.opacity(0.16)
                                : (isHovered ? Color.primary.opacity(0.10) : Color.primary.opacity(0.04))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.45) : Color.clear,
                            lineWidth: 0.9
                        )
                )
        }
        .buttonStyle(.plain)
        .onHover(perform: onHoverChanged)
        .help(helpText)
    }

    private func sizeTierGroup(
        labelProvider: KeyPath<AnnotationSizeTier, String>,
        helpPrefix: String
    ) -> some View {
        HStack(spacing: 3) {
            ForEach(AnnotationSizeTier.allCases, id: \.self) { tier in
                sizeTierButton(
                    tier,
                    label: tier[keyPath: labelProvider],
                    helpPrefix: helpPrefix
                )
            }
        }
    }

    private func colorSwatch(_ preset: AnnotationColorPreset) -> some View {
        let isSelected = style.color == preset
        let rgba = preset.rgba
        let fillColor = Color(red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)

        return Button {
            onSelectColor(preset)
        } label: {
            ZStack {
                Circle()
                    .fill(fillColor)
                    .frame(width: 14, height: 14)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                preset == .white ? Color.black.opacity(0.28) : Color.white.opacity(0.22),
                                lineWidth: 0.8
                            )
                    )

                if isSelected {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.95), lineWidth: 1.6)
                        .frame(width: 19, height: 19)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.accentColor, lineWidth: 1.0)
                                .frame(width: 21, height: 21)
                        )
                }
            }
            .frame(width: 21, height: 21)
        }
        .buttonStyle(.plain)
        .help(preset.displayName)
    }

    private func sizeTierButton(
        _ tier: AnnotationSizeTier,
        label: String,
        helpPrefix: String
    ) -> some View {
        let isSelected = style.sizeTier == tier
        let isHovered = hoveredTier == tier
        let dotSize: CGFloat = switch tier {
        case .small: 4
        case .medium: 6
        case .large: 8.5
        }

        return Button {
            onSelectSizeTier(tier)
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: dotSize, height: dotSize)
                Text(label)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? Color.accentColor : .primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.16)
                            : (isHovered ? Color.primary.opacity(0.10) : Color.primary.opacity(0.04))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.45) : Color.clear,
                        lineWidth: 0.9
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovered in
            hoveredTier = hovered ? tier : (hoveredTier == tier ? nil : hoveredTier)
        }
        .help(
            effectiveTool == .text
                ? "\(helpPrefix)：\(label) (\(Int(tier.fontSize))pt)"
                : "\(helpPrefix)：\(label)"
        )
    }
}
