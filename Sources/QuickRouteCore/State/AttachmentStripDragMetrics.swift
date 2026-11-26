import Foundation

/// 浮窗图片缩略图条拖拽排序与防误移窗口区域的纯 Swift 几何计算工具（严禁依赖 AppKit / SwiftUI）。
public enum AttachmentStripDragMetrics {
    /// 用于描述浮窗内禁止触发背景拖窗的矩形区域（顶部原点坐标系）。
    public struct RegionRect: Equatable, Sendable {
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

        public func contains(x pointX: Double, y pointY: Double) -> Bool {
            guard width > 0, height > 0 else {
                return false
            }
            return pointX >= x
                && pointX <= x + width
                && pointY >= y
                && pointY <= y + height
        }
    }

    /// 计算指定下标缩略图在横向内容条中的起始 X 坐标。
    public static func slotOriginX(
        at index: Int,
        leadingPadding: Double,
        cardWidth: Double,
        spacing: Double
    ) -> Double {
        guard index >= 0 else {
            return leadingPadding
        }
        return leadingPadding + Double(index) * (cardWidth + spacing)
    }

    /// 计算指定下标缩略图在横向内容条中的中心 X 坐标。
    public static func slotCenterX(
        at index: Int,
        leadingPadding: Double,
        cardWidth: Double,
        spacing: Double
    ) -> Double {
        slotOriginX(
            at: index,
            leadingPadding: leadingPadding,
            cardWidth: cardWidth,
            spacing: spacing
        ) + cardWidth / 2.0
    }

    /// 根据当前被拖拽缩略图的视觉中心 X 坐标与迟滞阈值，计算应切换到的目标下标。
    ///
    /// 通过限制迟滞偏移不超过相邻步距的 45%，确保右移与左移阈值之间保留稳定死区，避免在交界处抖动换位。
    public static func targetIndex(
        forDraggedCenterX draggedCenterX: Double,
        currentIndex: Int,
        itemCount: Int,
        leadingPadding: Double,
        cardWidth: Double,
        spacing: Double,
        hysteresisOffset: Double = 22
    ) -> Int {
        guard itemCount > 1, currentIndex >= 0, currentIndex < itemCount else {
            return min(max(0, currentIndex), max(0, itemCount - 1))
        }

        let step = max(1, cardWidth + spacing)
        let effectiveHysteresis = min(max(0, hysteresisOffset), step * 0.45)

        if currentIndex + 1 < itemCount {
            for candidate in stride(from: itemCount - 1, through: currentIndex + 1, by: -1) {
                let candidateCenter = slotCenterX(
                    at: candidate,
                    leadingPadding: leadingPadding,
                    cardWidth: cardWidth,
                    spacing: spacing
                )
                if draggedCenterX >= candidateCenter - effectiveHysteresis {
                    return candidate
                }
            }
        }

        if currentIndex > 0 {
            for candidate in 0..<currentIndex {
                let candidateCenter = slotCenterX(
                    at: candidate,
                    leadingPadding: leadingPadding,
                    cardWidth: cardWidth,
                    spacing: spacing
                )
                if draggedCenterX <= candidateCenter + effectiveHysteresis {
                    return candidate
                }
            }
        }

        return currentIndex
    }

    /// 判断给定坐标点是否落入任一受保护的非窗口拖拽区域。
    public static func isPointInProtectedRegions(
        x: Double,
        y: Double,
        regions: [RegionRect]
    ) -> Bool {
        regions.contains { $0.contains(x: x, y: y) }
    }
}
