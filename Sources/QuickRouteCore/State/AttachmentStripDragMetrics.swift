import Foundation

/// 浮窗图片缩略图条拖拽排序的纯 Swift 几何计算工具（严禁依赖 AppKit / SwiftUI）。
public enum AttachmentStripDragMetrics {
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

    /// 计算拖拽起始点相对当前缩略图左边缘的抓取偏移，并夹紧在卡片宽度范围内。
    public static func grabOffsetInCard(
        startLocationX: Double,
        slotOriginX: Double,
        cardWidth: Double
    ) -> Double {
        let clampedWidth = max(0, cardWidth)
        return min(max(0, startLocationX - slotOriginX), clampedWidth)
    }

    /// 根据当前指针位置、抓取偏移与缩略图实时所在槽位起点，计算消除跳变的视觉水平偏移量。
    public static func visualOffsetX(
        currentLocationX: Double,
        grabOffsetInCard: Double,
        currentSlotOriginX: Double
    ) -> Double {
        (currentLocationX - grabOffsetInCard) - currentSlotOriginX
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
}
