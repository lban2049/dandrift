import Foundation

/// 浮窗文本输入框高度计算与拖拽调尺寸边界夹紧的纯 Swift 工具（严禁依赖 AppKit / SwiftUI）。
public enum CaptureEditorResizeMetrics {
    /// 输入框默认最小高度（pt）。
    public static let defaultMinHeight: Double = 68

    /// 未手动调整尺寸时，随内容自动撑开的默认最大高度（约 8 行文本，pt）。
    public static let defaultAutoMaxHeight: Double = 184

    /// 用户手动拖拽输入框时允许的默认最大高度（pt）。
    public static let defaultManualMaxHeight: Double = 420

    /// 紧凑一体化控制栏下，无图态面板最小安全高度（pt）。
    public static let defaultPanelMinHeight: Double = 160

    /// 紧凑一体化控制栏下，无图单行出口态的非编辑区基准占用高度（pt）。
    public static let defaultCompactNonEditorHeight: Double = 172

    /// 展开有图态内嵌附件托盘后增加的非编辑区占用高度（托盘自身高度 + 垂直间距，pt）。
    public static let defaultAttachmentTrayIncrement: Double = 86

    /// 估算当前非编辑区占用高度，便于在窗口尚未完成首帧测量时结合附件与附加提示动态收紧最大可拖拽高度。
    public static func estimatedNonEditorHeight(
        hasAttachments: Bool,
        extraHeight: Double = 0
    ) -> Double {
        let safeExtra = (extraHeight.isFinite && extraHeight > 0) ? extraHeight : 0
        return defaultCompactNonEditorHeight
            + (hasAttachments ? defaultAttachmentTrayIncrement : 0)
            + safeExtra
    }

    /// 对自动测量出的文本高度按 `[minHeight, autoMaxHeight]` 进行安全夹紧。
    public static func clampAutoHeight(
        _ measuredHeight: Double,
        minHeight: Double = defaultMinHeight,
        autoMaxHeight: Double = defaultAutoMaxHeight
    ) -> Double {
        let effectiveMin = normalizedMinHeight(minHeight)
        let effectiveMax = normalizedMaxHeight(autoMaxHeight, fallback: defaultAutoMaxHeight, minHeight: effectiveMin)
        return clamp(measuredHeight, min: effectiveMin, max: effectiveMax, nanFallback: effectiveMin)
    }

    /// 对用户手动设定的输入框高度按 `[minHeight, maxHeight]` 进行安全夹紧。
    public static func clampManualHeight(
        _ height: Double,
        minHeight: Double = defaultMinHeight,
        maxHeight: Double = defaultManualMaxHeight
    ) -> Double {
        let effectiveMin = normalizedMinHeight(minHeight)
        let effectiveMax = normalizedMaxHeight(maxHeight, fallback: defaultManualMaxHeight, minHeight: effectiveMin)
        return clamp(height, min: effectiveMin, max: effectiveMax, nanFallback: effectiveMin)
    }

    /// 根据当前自动测量的文本高度与可选的手动拖拽高度，计算最终生效的输入框高度。
    public static func resolvedHeight(
        measuredTextHeight: Double,
        manualHeight: Double?,
        minHeight: Double = defaultMinHeight,
        autoMaxHeight: Double = defaultAutoMaxHeight,
        maxHeight: Double = defaultManualMaxHeight
    ) -> Double {
        if let manualHeight, !manualHeight.isNaN {
            return clampManualHeight(manualHeight, minHeight: minHeight, maxHeight: maxHeight)
        }
        return clampAutoHeight(measuredTextHeight, minHeight: minHeight, autoMaxHeight: autoMaxHeight)
    }

    /// 根据拖拽起始高度与向下位移（向下拖拽为正、向上拖拽为负）计算夹紧后的新高度。
    public static func draggedHeight(
        startHeight: Double,
        deltaYDownward: Double,
        minHeight: Double = defaultMinHeight,
        maxHeight: Double = defaultManualMaxHeight
    ) -> Double {
        let effectiveMin = normalizedMinHeight(minHeight)
        let effectiveMax = normalizedMaxHeight(maxHeight, fallback: defaultManualMaxHeight, minHeight: effectiveMin)
        guard !startHeight.isNaN else {
            return effectiveMin
        }
        let safeStart = clamp(startHeight, min: effectiveMin, max: effectiveMax, nanFallback: effectiveMin)

        guard deltaYDownward.isFinite else {
            if deltaYDownward == .infinity {
                return effectiveMax
            }
            if deltaYDownward == -.infinity {
                return effectiveMin
            }
            return safeStart
        }

        return clampManualHeight(safeStart + deltaYDownward, minHeight: effectiveMin, maxHeight: effectiveMax)
    }

    /// 根据 AppKit 屏幕坐标系 Y 值（Y 轴向上增大）计算拖拽后的新高度。
    public static func draggedHeight(
        startHeight: Double,
        startScreenY: Double,
        currentScreenY: Double,
        minHeight: Double = defaultMinHeight,
        maxHeight: Double = defaultManualMaxHeight
    ) -> Double {
        let effectiveMin = normalizedMinHeight(minHeight)
        let effectiveMax = normalizedMaxHeight(maxHeight, fallback: defaultManualMaxHeight, minHeight: effectiveMin)
        guard !startHeight.isNaN else {
            return effectiveMin
        }
        let safeStart = clamp(startHeight, min: effectiveMin, max: effectiveMax, nanFallback: effectiveMin)

        guard startScreenY.isFinite, currentScreenY.isFinite else {
            return safeStart
        }

        let deltaYDownward = startScreenY - currentScreenY
        return draggedHeight(
            startHeight: safeStart,
            deltaYDownward: deltaYDownward,
            minHeight: effectiveMin,
            maxHeight: effectiveMax
        )
    }

    /// 结合当前屏幕可见高度与非编辑区占用高度，计算不溢出屏幕的动态最大输入框高度。
    public static func availableMaxHeight(
        visibleScreenHeight: Double,
        nonEditorContentHeight: Double,
        minHeight: Double = defaultMinHeight,
        preferredMaxHeight: Double = defaultManualMaxHeight,
        panelScreenHeightRatio: Double = 0.8
    ) -> Double {
        let effectiveMin = normalizedMinHeight(minHeight)
        let effectivePreferredMax = normalizedMaxHeight(
            preferredMaxHeight,
            fallback: defaultManualMaxHeight,
            minHeight: effectiveMin
        )

        guard visibleScreenHeight.isFinite, visibleScreenHeight > 0 else {
            return effectivePreferredMax
        }

        let ratio = (panelScreenHeightRatio.isFinite && panelScreenHeightRatio > 0)
            ? min(panelScreenHeightRatio, 1.0)
            : 0.8
        let occupied = (nonEditorContentHeight.isFinite && nonEditorContentHeight >= 0)
            ? nonEditorContentHeight
            : 0

        let maxPanelHeight = visibleScreenHeight * ratio
        let remainingForEditor = maxPanelHeight - occupied
        return min(max(remainingForEditor, effectiveMin), effectivePreferredMax)
    }

    // MARK: - Private Helpers

    private static func normalizedMinHeight(_ minHeight: Double) -> Double {
        guard minHeight.isFinite, minHeight > 0 else {
            return defaultMinHeight
        }
        return minHeight
    }

    private static func normalizedMaxHeight(
        _ maxHeight: Double,
        fallback: Double,
        minHeight: Double
    ) -> Double {
        let candidate = (maxHeight.isFinite && maxHeight > 0) ? maxHeight : fallback
        return max(minHeight, candidate)
    }

    private static func clamp(
        _ value: Double,
        min minValue: Double,
        max maxValue: Double,
        nanFallback: Double
    ) -> Double {
        if value.isNaN {
            return nanFallback
        }
        if value == .infinity {
            return maxValue
        }
        if value == -.infinity {
            return minValue
        }
        return Swift.min(Swift.max(value, minValue), maxValue)
    }
}
