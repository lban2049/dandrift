import Foundation

/// 纯 Swift 的二维尺寸描述（不依赖 CoreGraphics / AppKit）。
public struct PreviewSize: Equatable, Hashable, Sendable {
    public var width: Double
    public var height: Double

    public static let zero = PreviewSize(width: 0, height: 0)

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    var isValidPositive: Bool {
        width.isFinite && height.isFinite && width > 0 && height > 0
    }
}

/// 纯 Swift 的二维位移偏移量（不依赖 CoreGraphics / AppKit）。
public struct PreviewOffset: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public static let zero = PreviewOffset(x: 0, y: 0)

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// 纯 Swift 的矩形区域描述（兼容 AppKit 左下角原点屏幕坐标系）。
public struct PreviewRect: Equatable, Hashable, Sendable {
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

/// 独立图片预览窗口几何尺寸与屏幕自适应居中计算工具。
public enum ImagePreviewWindowMetrics {
    /// 预览窗口默认最小宽度（pt）。
    public static let defaultMinWidth: Double = 680

    /// 预览窗口默认最小高度（pt）。
    public static let defaultMinHeight: Double = 520

    /// 屏幕信息不可用时的回退默认宽度（pt）。
    public static let defaultFallbackWidth: Double = 1040

    /// 屏幕信息不可用时的回退默认高度（pt）。
    public static let defaultFallbackHeight: Double = 720

    /// 独立预览窗口占当前屏幕可视区域（`visibleFrame`）的默认比例（约 82%，处于 80%–85% 区间）。
    public static let defaultScreenCoverageRatio: Double = 0.82

    /// 计算在指定屏幕可见区域内允许的最小窗口尺寸（小屏下自动不超过可用范围）。
    public static func effectiveMinimumSize(
        visibleScreenFrame: PreviewRect,
        minWidth: Double = defaultMinWidth,
        minHeight: Double = defaultMinHeight
    ) -> PreviewSize {
        let safeMinW = normalizedPositive(minWidth, fallback: defaultMinWidth)
        let safeMinH = normalizedPositive(minHeight, fallback: defaultMinHeight)

        guard visibleScreenFrame.width.isFinite,
              visibleScreenFrame.height.isFinite,
              visibleScreenFrame.width > 0,
              visibleScreenFrame.height > 0 else {
            return PreviewSize(width: safeMinW, height: safeMinH)
        }

        return PreviewSize(
            width: min(safeMinW, visibleScreenFrame.width),
            height: min(safeMinH, visibleScreenFrame.height)
        )
    }

    /// 根据当前屏幕可见区域（`visibleFrame`）计算居中且宽敞的独立图片预览窗口建议 Frame。
    public static func recommendedFrame(
        visibleScreenFrame: PreviewRect,
        screenCoverageRatio: Double = defaultScreenCoverageRatio,
        minWidth: Double = defaultMinWidth,
        minHeight: Double = defaultMinHeight
    ) -> PreviewRect {
        guard visibleScreenFrame.width.isFinite,
              visibleScreenFrame.height.isFinite,
              visibleScreenFrame.width > 0,
              visibleScreenFrame.height > 0 else {
            return PreviewRect(
                x: 0,
                y: 0,
                width: defaultFallbackWidth,
                height: defaultFallbackHeight
            )
        }

        let safeOriginX = visibleScreenFrame.x.isFinite ? visibleScreenFrame.x : 0
        let safeOriginY = visibleScreenFrame.y.isFinite ? visibleScreenFrame.y : 0
        let ratio = (screenCoverageRatio.isFinite && screenCoverageRatio > 0)
            ? min(screenCoverageRatio, 1.0)
            : defaultScreenCoverageRatio

        let minSize = effectiveMinimumSize(
            visibleScreenFrame: visibleScreenFrame,
            minWidth: minWidth,
            minHeight: minHeight
        )

        let rawWidth = visibleScreenFrame.width * ratio
        let rawHeight = visibleScreenFrame.height * ratio
        let targetWidth = min(max(rawWidth, minSize.width), visibleScreenFrame.width)
        let targetHeight = min(max(rawHeight, minSize.height), visibleScreenFrame.height)

        let originX = safeOriginX + (visibleScreenFrame.width - targetWidth) / 2.0
        let originY = safeOriginY + (visibleScreenFrame.height - targetHeight) / 2.0

        return PreviewRect(
            x: originX,
            y: originY,
            width: targetWidth,
            height: targetHeight
        )
    }

    private static func normalizedPositive(_ value: Double, fallback: Double) -> Double {
        (value.isFinite && value > 0) ? value : fallback
    }
}

/// 独立图片预览窗口的缩放倍率、拖拽平移钳制与多图切换纯 Swift 状态机（`Sendable`）。
public struct ImagePreviewZoomState: Equatable, Sendable {
    /// 当前缩放模式。
    public enum ZoomMode: Equatable, Sendable {
        /// 自动适配当前预览视口（大图等比缩放落入视口，小图保持 `100%` 不模糊放大）。
        case fit
        /// `1:1` 实际像素（`100%`）。
        case actualSize
        /// 用户通过步进、捏合、滚轮或双击触发的自定义缩放倍率。
        case custom(Double)
    }

    /// 默认最小允许缩放倍率（`10%`）。
    public static let defaultMinScale: Double = 0.10

    /// 默认最大允许缩放倍率（`800%`）。
    public static let defaultMaxScale: Double = 8.0

    /// 单次点击或快捷键步进放大/缩小的默认倍率因子。
    public static let defaultZoomStepFactor: Double = 1.25

    /// 处于适配模式且适配倍率低于该阈值时，双击优先切换至 `100%` 实际像素；否则切换至 `200%`。
    public static let doubleClickActualPixelThreshold: Double = 0.80

    /// 双击放大的默认倍率（`2x`）。
    public static let defaultDoubleClickZoomScale: Double = 2.0

    public private(set) var mode: ZoomMode
    public private(set) var imageSize: PreviewSize
    public private(set) var viewportSize: PreviewSize
    public private(set) var panOffset: PreviewOffset
    public private(set) var imageIDs: [UUID]
    public private(set) var currentImageID: UUID?

    public init(
        imageIDs: [UUID] = [],
        currentImageID: UUID? = nil,
        imageSize: PreviewSize = .zero,
        viewportSize: PreviewSize = .zero,
        mode: ZoomMode = .fit,
        panOffset: PreviewOffset = .zero
    ) {
        self.imageIDs = imageIDs
        if let currentImageID, imageIDs.contains(currentImageID) {
            self.currentImageID = currentImageID
        } else {
            self.currentImageID = imageIDs.first
        }
        self.imageSize = Self.sanitizedSize(imageSize)
        self.viewportSize = Self.sanitizedSize(viewportSize)
        self.mode = mode
        self.panOffset = .zero
        self.mode = sanitizeMode(mode)
        clampPanOffset()
        self.panOffset = Self.clampedPanOffset(
            panOffset,
            renderedSize: renderedImageSize,
            viewportSize: self.viewportSize
        )
    }

    /// 当前预览图片在 `imageIDs` 中的 0-based 索引。
    public var currentIndex: Int? {
        guard let currentImageID else { return nil }
        return imageIDs.firstIndex(of: currentImageID)
    }

    /// 总图片数量。
    public var imageCount: Int {
        imageIDs.count
    }

    /// 是否可以切换到上一张图片。
    public var canSelectPrevious: Bool {
        guard let idx = currentIndex else { return false }
        return idx > 0
    }

    /// 是否可以切换到下一张图片。
    public var canSelectNext: Bool {
        guard let idx = currentIndex else { return false }
        return idx + 1 < imageIDs.count
    }

    /// 在当前视口与图片尺寸下的适配缩放倍率（大图缩小落入视口，小图最大不超过 `1.0`）。
    public var fitScale: Double {
        guard imageSize.isValidPositive, viewportSize.isValidPositive else {
            return 1.0
        }
        let scaleX = viewportSize.width / imageSize.width
        let scaleY = viewportSize.height / imageSize.height
        let rawFit = min(scaleX, scaleY)
        guard rawFit.isFinite, rawFit > 0 else {
            return 1.0
        }
        return min(1.0, rawFit)
    }

    /// 允许的最小缩放倍率（若超大图 `fitScale < defaultMinScale`，允许下探至 `fitScale` 以确保完整适配）。
    public var minScale: Double {
        min(Self.defaultMinScale, fitScale)
    }

    /// 允许的最大缩放倍率。
    public var maxScale: Double {
        max(Self.defaultMaxScale, fitScale)
    }

    /// 当前实际生效的缩放倍率。
    public var effectiveScale: Double {
        let raw: Double = switch mode {
        case .fit:
            fitScale
        case .actualSize:
            1.0
        case let .custom(scale):
            scale
        }
        return clampScale(raw)
    }

    /// 当前用于工具栏展示的四舍五入整数缩放百分比（例如 `100` 表示 `100%`）。
    public var zoomPercentage: Int {
        max(1, Int((effectiveScale * 100.0).rounded()))
    }

    /// 当前缩放倍率下的图片渲染尺寸（pt）。
    public var renderedImageSize: PreviewSize {
        guard imageSize.isValidPositive else {
            return .zero
        }
        let scale = effectiveScale
        return PreviewSize(
            width: imageSize.width * scale,
            height: imageSize.height * scale
        )
    }

    /// 当前视口下允许的最大单侧平移半径 `(maxX, maxY)`（未溢出方向为 `0`）。
    public var maxPanOffset: PreviewOffset {
        Self.maxPanOffset(renderedSize: renderedImageSize, viewportSize: viewportSize)
    }

    /// 当前是否存在任一轴超出视口而支持拖拽平移。
    public var canPan: Bool {
        let maxOffset = maxPanOffset
        return maxOffset.x > 0.5 || maxOffset.y > 0.5
    }

    /// 是否还能继续放大。
    public var canZoomIn: Bool {
        effectiveScale < maxScale - 0.0001
    }

    /// 是否还能继续缩小。
    public var canZoomOut: Bool {
        effectiveScale > minScale + 0.0001
    }

    /// 当前是否处于适配窗口模式。
    public var isFitMode: Bool {
        if case .fit = mode {
            return true
        }
        return false
    }

    /// 当前是否处于 `1:1` 实际像素（`100%`）模式（含自定义倍率恰好落于 `1.0` 时的等价判定）。
    public var isActualSizeMode: Bool {
        if case .actualSize = mode {
            return true
        }
        return !isFitMode && abs(effectiveScale - 1.0) < 0.0001
    }

    // MARK: - Viewport & Image Size Sync

    /// 窗口尺寸变化时更新视口尺寸，并自动重新钳制平移偏移。
    public mutating func updateViewportSize(_ newSize: PreviewSize) {
        viewportSize = Self.sanitizedSize(newSize)
        if isFitMode {
            panOffset = .zero
        } else {
            clampPanOffset()
        }
    }

    /// 加载到图片真实像素尺寸后更新 `imageSize`，并重新钳制平移偏移。
    public mutating func updateImageSize(_ newSize: PreviewSize) {
        imageSize = Self.sanitizedSize(newSize)
        if isFitMode {
            panOffset = .zero
        } else {
            clampPanOffset()
        }
    }

    // MARK: - Zoom Controls

    /// 步进放大（默认 `1.25×`），自动钳制至 `maxScale` 并修正平移边界。
    public mutating func zoomIn(factor: Double = defaultZoomStepFactor) {
        let safeFactor = (factor.isFinite && factor > 1.0) ? factor : Self.defaultZoomStepFactor
        setCustomScale(effectiveScale * safeFactor)
    }

    /// 步进缩小（默认 `/ 1.25`），自动钳制至 `minScale` 并收紧或归零平移边界。
    public mutating func zoomOut(factor: Double = defaultZoomStepFactor) {
        let safeFactor = (factor.isFinite && factor > 1.0) ? factor : Self.defaultZoomStepFactor
        setCustomScale(effectiveScale / safeFactor)
    }

    /// 将缩放倍率设置为指定自定义倍率（自动防御 `NaN`/极值并重新钳制平移）。
    public mutating func setCustomScale(_ scale: Double) {
        guard !scale.isNaN else {
            return
        }
        let clamped = clampScale(scale)
        mode = .custom(clamped)
        clampPanOffset()
    }

    /// 应用连续缩放因子（适用于触控板捏合 `MagnifyGesture` 与滚轮缩放）。
    public mutating func applyMagnificationFactor(_ factor: Double, from baseScale: Double? = nil) {
        guard !factor.isNaN else {
            return
        }
        let anchor = (baseScale.flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }) ?? effectiveScale
        if factor == .infinity {
            setCustomScale(maxScale)
            return
        }
        if factor <= 0 {
            setCustomScale(minScale)
            return
        }
        setCustomScale(anchor * factor)
    }

    /// 切换为「适配窗口」模式并重置平移偏移。
    public mutating func zoomToFit() {
        mode = .fit
        panOffset = .zero
    }

    /// 切换为「1:1 实际像素（100%）」模式并按新尺寸钳制平移偏移。
    public mutating func zoomToActualSize() {
        mode = .actualSize
        clampPanOffset()
    }

    /// 双击画布快速在「适配窗口」与「放大（大图 `100%` / 小图 `200%`）」之间切换。
    public mutating func toggleDoubleClickZoom() {
        let currentlyAtFit = isFitMode || abs(effectiveScale - fitScale) < 0.01
        if currentlyAtFit {
            if fitScale < Self.doubleClickActualPixelThreshold {
                mode = .actualSize
            } else {
                mode = .custom(clampScale(Self.defaultDoubleClickZoomScale))
            }
            panOffset = .zero
            clampPanOffset()
        } else {
            zoomToFit()
        }
    }

    // MARK: - Pan Controls

    /// 直接设置平移偏移并按当前渲染尺寸与视口尺寸钳制在安全边界内。
    public mutating func setPanOffset(_ proposedOffset: PreviewOffset) {
        panOffset = Self.clampedPanOffset(
            proposedOffset,
            renderedSize: renderedImageSize,
            viewportSize: viewportSize
        )
    }

    /// 按增量平移画布并实时钳制边界。
    public mutating func translatePan(by delta: PreviewOffset) {
        let dx = delta.x.isFinite ? delta.x : 0
        let dy = delta.y.isFinite ? delta.y : 0
        setPanOffset(PreviewOffset(x: panOffset.x + dx, y: panOffset.y + dy))
    }

    /// 重新根据当前渲染尺寸与视口尺寸钳制 `panOffset`。
    public mutating func clampPanOffset() {
        panOffset = Self.clampedPanOffset(
            panOffset,
            renderedSize: renderedImageSize,
            viewportSize: viewportSize
        )
    }

    // MARK: - Multi-Image Navigation & Reset

    /// 切换到指定图片 ID；若目标与当前不同，自动重置缩放至 `.fit` 并清零平移。
    @discardableResult
    public mutating func selectImage(id: UUID, newImageSize: PreviewSize = .zero) -> Bool {
        guard imageIDs.contains(id) else {
            return false
        }
        let changed = currentImageID != id
        currentImageID = id
        if newImageSize.isValidPositive {
            imageSize = newImageSize
        } else if changed {
            imageSize = .zero
        }
        if changed {
            mode = .fit
            panOffset = .zero
        }
        return true
    }

    /// 切换到上一张图片并重置缩放与平移至适配状态。
    @discardableResult
    public mutating func selectPrevious(newImageSize: PreviewSize = .zero) -> Bool {
        guard let index = currentIndex, index > 0 else {
            return false
        }
        return selectImage(id: imageIDs[index - 1], newImageSize: newImageSize)
    }

    /// 切换到下一张图片并重置缩放与平移至适配状态。
    @discardableResult
    public mutating func selectNext(newImageSize: PreviewSize = .zero) -> Bool {
        guard let index = currentIndex, index + 1 < imageIDs.count else {
            return false
        }
        return selectImage(id: imageIDs[index + 1], newImageSize: newImageSize)
    }

    /// 同步外部图片列表变更；若当前预览图被删除则自动切至相邻剩余图片并重置缩放与平移，若无图剩余返回 `nil`。
    @discardableResult
    public mutating func syncImages(_ updatedIDs: [UUID], resetZoomIfTargetChanged: Bool = true) -> UUID? {
        let previousIDs = imageIDs
        let previousCurrentID = currentImageID
        imageIDs = updatedIDs

        guard !updatedIDs.isEmpty else {
            currentImageID = nil
            imageSize = .zero
            mode = .fit
            panOffset = .zero
            return nil
        }

        if let previousCurrentID, updatedIDs.contains(previousCurrentID) {
            return previousCurrentID
        }

        let fallbackTarget: UUID?
        if let previousCurrentID {
            fallbackTarget = Self.nextImageIDAfterRemoving(previousCurrentID, from: previousIDs, remainingIDs: updatedIDs)
        } else {
            fallbackTarget = updatedIDs.first
        }

        currentImageID = fallbackTarget ?? updatedIDs.first
        if resetZoomIfTargetChanged {
            imageSize = .zero
            mode = .fit
            panOffset = .zero
        }
        return currentImageID
    }

    /// 计算移除指定图片 ID 后应切换到的相邻图片 ID（优先同位置下一张，若为末张则回退上一张；无剩余返回 `nil`）。
    public static func nextImageIDAfterRemoving(_ removedID: UUID, from orderedIDs: [UUID]) -> UUID? {
        let remaining = orderedIDs.filter { $0 != removedID }
        return nextImageIDAfterRemoving(removedID, from: orderedIDs, remainingIDs: remaining)
    }

    // MARK: - Private Helpers

    private static func nextImageIDAfterRemoving(
        _ removedID: UUID,
        from previousIDs: [UUID],
        remainingIDs: [UUID]
    ) -> UUID? {
        guard !remainingIDs.isEmpty else {
            return nil
        }
        guard let oldIndex = previousIDs.firstIndex(of: removedID) else {
            return remainingIDs.first
        }
        // 查找原列表中 oldIndex 之后第一个仍存在于 remainingIDs 的元素；若无则取其前一个有效元素。
        let remainingSet = Set(remainingIDs)
        for candidate in previousIDs[(oldIndex + 1)...] where remainingSet.contains(candidate) {
            return candidate
        }
        for candidate in previousIDs[..<oldIndex].reversed() where remainingSet.contains(candidate) {
            return candidate
        }
        return remainingIDs.first
    }

    private func clampScale(_ scale: Double) -> Double {
        if scale.isNaN {
            return fitScale
        }
        if scale == .infinity {
            return maxScale
        }
        if scale == -.infinity {
            return minScale
        }
        return min(max(scale, minScale), maxScale)
    }

    private func sanitizeMode(_ candidate: ZoomMode) -> ZoomMode {
        switch candidate {
        case .fit:
            return .fit
        case .actualSize:
            return .actualSize
        case let .custom(scale):
            if scale.isNaN {
                return .fit
            }
            return .custom(clampScale(scale))
        }
    }

    private static func sanitizedSize(_ size: PreviewSize) -> PreviewSize {
        let w = (size.width.isFinite && size.width > 0) ? size.width : 0
        let h = (size.height.isFinite && size.height > 0) ? size.height : 0
        return PreviewSize(width: w, height: h)
    }

    private static func maxPanOffset(renderedSize: PreviewSize, viewportSize: PreviewSize) -> PreviewOffset {
        guard renderedSize.isValidPositive, viewportSize.isValidPositive else {
            return .zero
        }
        let maxX = max(0, (renderedSize.width - viewportSize.width) / 2.0)
        let maxY = max(0, (renderedSize.height - viewportSize.height) / 2.0)
        return PreviewOffset(x: maxX, y: maxY)
    }

    private static func clampedPanOffset(
        _ proposed: PreviewOffset,
        renderedSize: PreviewSize,
        viewportSize: PreviewSize
    ) -> PreviewOffset {
        let bounds = maxPanOffset(renderedSize: renderedSize, viewportSize: viewportSize)
        let safeX = clampComponent(proposed.x, maxAbs: bounds.x)
        let safeY = clampComponent(proposed.y, maxAbs: bounds.y)
        return PreviewOffset(x: safeX, y: safeY)
    }

    private static func clampComponent(_ value: Double, maxAbs: Double) -> Double {
        guard value.isFinite else {
            return 0
        }
        guard maxAbs > 0 else {
            return 0
        }
        return min(max(value, -maxAbs), maxAbs)
    }
}
