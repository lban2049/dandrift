import Foundation

/// 流式折行布局的单个子项尺寸输入（纯 Swift 几何模型，不依赖 UI 框架）。
public struct FlowLayoutItemSize: Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = max(0, width)
        self.height = max(0, height)
    }
}

/// 流式折行布局计算出的单个子项相对位置与约束尺寸。
public struct FlowLayoutPlacement: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// 流式折行布局的整体几何计算结果（总宽高、行数及各子项坐标）。
public struct FlowLayoutResult: Equatable, Sendable {
    public var totalWidth: Double
    public var totalHeight: Double
    public var lineCount: Int
    public var placements: [FlowLayoutPlacement]

    public init(
        totalWidth: Double,
        totalHeight: Double,
        lineCount: Int,
        placements: [FlowLayoutPlacement]
    ) {
        self.totalWidth = totalWidth
        self.totalHeight = totalHeight
        self.lineCount = lineCount
        self.placements = placements
    }
}

/// 纯 Swift 流式自动换行布局几何计算器，供 SwiftUI `FlowLayout` 与单元测试共享。
public enum FlowLayoutMetrics {
    /// 根据可用最大宽度与横纵向间距计算所有子项的折行位置与总占用尺寸。
    public static func layout(
        itemSizes: [FlowLayoutItemSize],
        maxWidth: Double,
        horizontalSpacing: Double = 6,
        verticalSpacing: Double = 6
    ) -> FlowLayoutResult {
        guard !itemSizes.isEmpty else {
            return FlowLayoutResult(totalWidth: 0, totalHeight: 0, lineCount: 0, placements: [])
        }

        let effectiveMaxWidth = maxWidth.isFinite ? max(0, maxWidth) : Double.infinity
        let hSpacing = max(0, horizontalSpacing)
        let vSpacing = max(0, verticalSpacing)

        var placements: [FlowLayoutPlacement] = []
        placements.reserveCapacity(itemSizes.count)

        var currentX: Double = 0
        var currentY: Double = 0
        var lineHeight: Double = 0
        var maxLineWidth: Double = 0
        var lineCount = 1

        for rawSize in itemSizes {
            let itemWidth = max(0, rawSize.width)
            let itemHeight = max(0, rawSize.height)
            let placedWidth = effectiveMaxWidth.isFinite ? min(itemWidth, effectiveMaxWidth) : itemWidth

            let neededX = currentX > 0 ? currentX + hSpacing + itemWidth : itemWidth
            if currentX > 0 && neededX > effectiveMaxWidth {
                maxLineWidth = max(maxLineWidth, currentX)
                currentX = 0
                currentY += lineHeight + vSpacing
                lineHeight = 0
                lineCount += 1
            }

            let placedX = currentX > 0 ? currentX + hSpacing : 0
            placements.append(
                FlowLayoutPlacement(
                    x: placedX,
                    y: currentY,
                    width: placedWidth,
                    height: itemHeight
                )
            )
            currentX = placedX + itemWidth
            lineHeight = max(lineHeight, itemHeight)
        }

        maxLineWidth = max(maxLineWidth, currentX)
        let totalHeight = currentY + lineHeight

        return FlowLayoutResult(
            totalWidth: maxLineWidth,
            totalHeight: totalHeight,
            lineCount: lineCount,
            placements: placements
        )
    }
}
