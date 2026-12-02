import CoreGraphics
import Foundation

/// 交互式截图坐标点（采用所属显示器左上角为原点的逻辑点坐标）。
public struct ScreenshotPoint: Equatable, Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double

    /// 创建逻辑坐标点。
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    /// 从 `CGPoint` 构造逻辑坐标点。
    public init(_ cgPoint: CGPoint) {
        self.x = Double(cgPoint.x)
        self.y = Double(cgPoint.y)
    }

    /// 转换为 `CGPoint`。
    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

/// 交互式截图逻辑尺寸（点）。
public struct ScreenshotSize: Equatable, Hashable, Codable, Sendable {
    public var width: Double
    public var height: Double

    /// 创建逻辑尺寸。
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    /// 从 `CGSize` 构造逻辑尺寸。
    public init(_ cgSize: CGSize) {
        self.width = Double(cgSize.width)
        self.height = Double(cgSize.height)
    }

    /// 转换为 `CGSize`。
    public var cgSize: CGSize {
        CGSize(width: width, height: height)
    }
}

/// 截图选区对应的物理像素尺寸（已乘以显示器 `backingScaleFactor`）。
public struct ScreenshotPixelSize: Equatable, Hashable, Sendable {
    public let width: Int
    public let height: Int

    /// 创建像素尺寸。
    public init(width: Int, height: Int) {
        self.width = max(0, width)
        self.height = max(0, height)
    }

    /// 用于选区外侧尺寸徽标与 HUD 反馈的格式化文本（如 `1280 × 720`）。
    public var displayText: String {
        "\(width) × \(height)"
    }
}

/// 交互式截图选区矩形（采用所属显示器左上角为原点的逻辑点坐标）。
public struct SelectionRect: Equatable, Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    /// 创建选区矩形（自动保护负宽高为 0）。
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
        self.width = width.isFinite ? max(0, width) : 0
        self.height = height.isFinite ? max(0, height) : 0
    }

    /// 从 `CGRect` 构造标准化的选区矩形。
    public init(_ cgRect: CGRect) {
        let standardized = cgRect.standardized
        self.init(
            x: Double(standardized.origin.x),
            y: Double(standardized.origin.y),
            width: Double(standardized.size.width),
            height: Double(standardized.size.height)
        )
    }

    /// 转换为 `CGRect`。
    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2.0 }
    public var midY: Double { y + height / 2.0 }

    /// 矩形宽高任一为 0 时视为空选区。
    public var isEmpty: Bool {
        width <= 0 || height <= 0
    }

    /// 由任意起止点归一化生成正宽高的选区矩形（支持反向拖拽）。
    public static func normalized(from start: ScreenshotPoint, to end: ScreenshotPoint) -> SelectionRect {
        let left = min(start.x, end.x)
        let top = min(start.y, end.y)
        let right = max(start.x, end.x)
        let bottom = max(start.y, end.y)
        return SelectionRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// 判断逻辑坐标点是否位于选区矩形内（含边界）。
    public func contains(_ point: ScreenshotPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    /// 将坐标点钳制到指定矩形边界内。
    public static func clampPoint(_ point: ScreenshotPoint, to bounds: SelectionRect) -> ScreenshotPoint {
        ScreenshotPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )
    }

    /// 将当前选区裁切并钳制到目标显示边界内。
    public func clamped(to bounds: SelectionRect) -> SelectionRect {
        let clampedLeft = min(max(minX, bounds.minX), bounds.maxX)
        let clampedTop = min(max(minY, bounds.minY), bounds.maxY)
        let clampedRight = min(max(maxX, clampedLeft), bounds.maxX)
        let clampedBottom = min(max(maxY, clampedTop), bounds.maxY)
        return SelectionRect(
            x: clampedLeft,
            y: clampedTop,
            width: clampedRight - clampedLeft,
            height: clampedBottom - clampedTop
        )
    }

    /// 保持选区宽高不变按指定偏移量平移，并钳制在目标显示边界内。
    public func translated(dx: Double, dy: Double, clampedTo bounds: SelectionRect) -> SelectionRect {
        let clampedWidth = min(width, bounds.width)
        let clampedHeight = min(height, bounds.height)
        let maxOriginX = max(bounds.minX, bounds.maxX - clampedWidth)
        let maxOriginY = max(bounds.minY, bounds.maxY - clampedHeight)
        let nextX = min(max(x + dx, bounds.minX), maxOriginX)
        let nextY = min(max(y + dy, bounds.minY), maxOriginY)
        return SelectionRect(x: nextX, y: nextY, width: clampedWidth, height: clampedHeight)
    }

    /// 按指定显示器缩放倍率计算物理像素尺寸（适配 Retina 显示器）。
    public func pixelSize(backingScaleFactor: Double) -> ScreenshotPixelSize {
        let safeScale = (backingScaleFactor.isFinite && backingScaleFactor > 0) ? backingScaleFactor : 1.0
        return ScreenshotPixelSize(
            width: Int((width * safeScale).rounded()),
            height: Int((height * safeScale).rounded())
        )
    }
}

/// 选区框四周 8 个拖拽缩放控制点（四角 + 四边）。
public enum ResizeHandle: String, CaseIterable, Equatable, Hashable, Sendable {
    case topLeft
    case top
    case topRight
    case left
    case right
    case bottomLeft
    case bottom
    case bottomRight

    /// 四个角控制点（命中检测时优先于四边）。
    public static let corners: [ResizeHandle] = [.topLeft, .topRight, .bottomLeft, .bottomRight]

    /// 四个边中点控制点。
    public static let edges: [ResizeHandle] = [.top, .bottom, .left, .right]

    var adjustsMinX: Bool {
        self == .topLeft || self == .left || self == .bottomLeft
    }

    var adjustsMaxX: Bool {
        self == .topRight || self == .right || self == .bottomRight
    }

    var adjustsMinY: Bool {
        self == .topLeft || self == .top || self == .topRight
    }

    var adjustsMaxY: Bool {
        self == .bottomLeft || self == .bottom || self == .bottomRight
    }

    /// 返回该控制点在指定选区矩形上的中心坐标。
    public func position(in rect: SelectionRect) -> ScreenshotPoint {
        let px: Double = if adjustsMinX {
            rect.minX
        } else if adjustsMaxX {
            rect.maxX
        } else {
            rect.midX
        }

        let py: Double = if adjustsMinY {
            rect.minY
        } else if adjustsMaxY {
            rect.maxY
        } else {
            rect.midY
        }

        return ScreenshotPoint(x: px, y: py)
    }
}

/// 鼠标在截图蒙层上的命中目标分类。
public enum ScreenshotHitTarget: Equatable, Hashable, Sendable {
    case handle(ResizeHandle)
    case interior
    case outside
}

/// 单块显示器的几何与 Retina 缩放元数据。
public struct ScreenshotDisplayDescriptor: Equatable, Hashable, Sendable {
    public let id: UInt32
    public let bounds: SelectionRect
    public let backingScaleFactor: Double

    /// 创建显示器描述符。
    public init(id: UInt32, bounds: SelectionRect, backingScaleFactor: Double) {
        self.id = id
        self.bounds = bounds
        self.backingScaleFactor = (backingScaleFactor.isFinite && backingScaleFactor > 0) ? backingScaleFactor : 1.0
    }
}

/// 用户在选区底部动作栏或键盘触发的截图出口动作。
public enum ScreenshotExitAction: String, Equatable, Hashable, Sendable {
    /// 裁剪并传入发布浮窗（`Enter` / 双击选区内部）。
    case sendToCapturePanel
    /// 仅复制到剪贴板并退出蒙层（`⌘C`）。
    case copyToClipboard
    /// 弹出保存面板写入本地 PNG 后退出蒙层（`⌘S`）。
    case saveToFile
}

/// 交互式截图会话的主阶段状态流转。
public enum ScreenshotSessionPhase: Equatable, Sendable {
    /// 等待用户开始框选。
    case idle
    /// 正在初始拖拽框选区域。
    case selecting
    /// 框选完成，保留选区框供 8 控制点缩放、内部平移及底部动作栏决策。
    case adjusting
    /// 已选择具体出口并提交执行。
    case committed(ScreenshotExitAction)
    /// 用户取消本次截图。
    case cancelled
}

/// 微调或框选过程中的实时鼠标交互子状态。
public enum ScreenshotInteractionMode: Equatable, Sendable {
    case none
    case drawing(anchor: ScreenshotPoint)
    case moving(grabOffsetX: Double, grabOffsetY: Double)
    case resizing(handle: ResizeHandle, initialSelection: SelectionRect)
}

/// 窗口截图圆角与 macOS 风格投影合成参数（逻辑点为单位，导出时按显示器缩放倍率等比换算）。
public struct ScreenshotShadowStyle: Equatable, Hashable, Sendable {
    /// macOS 默认窗口阴影预设（四周 `32pt` 透明留白 + `10pt` 圆角 + 柔和投影）。
    public static let macOSDefault = ScreenshotShadowStyle(
        padding: 32,
        cornerRadius: 10,
        shadowBlurRadius: 16,
        shadowOffsetY: 6,
        shadowOpacity: 0.38
    )

    public let padding: Double
    public let cornerRadius: Double
    public let shadowBlurRadius: Double
    public let shadowOffsetY: Double
    public let shadowOpacity: Double

    /// 创建窗口阴影渲染样式。
    public init(
        padding: Double,
        cornerRadius: Double,
        shadowBlurRadius: Double,
        shadowOffsetY: Double,
        shadowOpacity: Double
    ) {
        self.padding = padding.isFinite ? max(0, padding) : 0
        self.cornerRadius = cornerRadius.isFinite ? max(0, cornerRadius) : 0
        self.shadowBlurRadius = shadowBlurRadius.isFinite ? max(0, shadowBlurRadius) : 0
        self.shadowOffsetY = shadowOffsetY.isFinite ? shadowOffsetY : 0
        self.shadowOpacity = shadowOpacity.isFinite ? min(max(0, shadowOpacity), 1) : 0
    }

    /// 计算在指定内容像素尺寸与缩放倍率下合成阴影后的最终画布像素尺寸。
    public func canvasPixelSize(
        for contentPixelSize: ScreenshotPixelSize,
        backingScaleFactor: Double
    ) -> ScreenshotPixelSize {
        let safeScale = (backingScaleFactor.isFinite && backingScaleFactor > 0) ? backingScaleFactor : 1.0
        let paddingPx = max(0, Int((padding * safeScale).rounded()))
        return ScreenshotPixelSize(
            width: contentPixelSize.width + paddingPx * 2,
            height: contentPixelSize.height + paddingPx * 2
        )
    }
}

/// 纯 Swift、`Sendable` 的交互式截图会话状态机。
///
/// 负责管理：
/// - 阶段流转（`idle` → `selecting` → `adjusting` → `committed` / `cancelled`）；
/// - 悬停窗口自动吸附、单击锁定整窗、拖拽超出阈值自动脱离转为自由框选；
/// - 完整窗口吸附时的可选阴影状态管理；
/// - 8 控制点（四角 + 四边）对边锚定缩放与最小尺寸保护；
/// - 选区内部拖拽平移与当前显示器边界钳制；
/// - 多显示器下各屏幕独立 `backingScaleFactor` 像素尺寸计算。
public struct ScreenshotSessionState: Equatable, Sendable {
    /// 默认最小有效选区边长（pt），用于过滤意外单击。
    public static let defaultMinimumSelectionSize: Double = 4.0
    /// 默认脱离窗口吸附进入自由框选的拖拽位移阈值（pt）。
    public static let defaultDragThreshold: Double = 4.0

    public private(set) var phase: ScreenshotSessionPhase
    public private(set) var activeDisplayID: UInt32?
    public private(set) var selection: SelectionRect?
    public private(set) var interaction: ScreenshotInteractionMode
    public private(set) var hoveredWindow: WindowSnapTarget?
    public private(set) var pendingSnapWindow: WindowSnapTarget?
    public private(set) var snappedWindow: WindowSnapTarget?
    public private(set) var isWindowSnapIntact: Bool
    public private(set) var isWindowShadowEnabled: Bool
    public let displays: [UInt32: ScreenshotDisplayDescriptor]
    public let minimumSelectionSize: Double
    public let snapResolver: WindowSnapResolver
    public let dragThreshold: Double
    public let shadowStyle: ScreenshotShadowStyle

    /// 创建交互式截图会话状态机。
    /// - Parameters:
    ///   - displays: 当前全部活跃显示器描述符。
    ///   - minimumSelectionSize: 有效选区的最小宽高（pt）。
    ///   - snapResolver: 可选窗口自动吸附解析器（默认空解析器，仅纯区域框选）。
    ///   - dragThreshold: 按下后脱离窗口吸附转为自由框选的最小位移阈值（pt）。
    ///   - initialWindowShadowEnabled: 窗口阴影默认开关状态。
    ///   - shadowStyle: 窗口阴影样式参数。
    public init(
        displays: [ScreenshotDisplayDescriptor],
        minimumSelectionSize: Double = ScreenshotSessionState.defaultMinimumSelectionSize,
        snapResolver: WindowSnapResolver = .empty,
        dragThreshold: Double = ScreenshotSessionState.defaultDragThreshold,
        initialWindowShadowEnabled: Bool = true,
        shadowStyle: ScreenshotShadowStyle = .macOSDefault
    ) {
        self.phase = .idle
        self.activeDisplayID = nil
        self.selection = nil
        self.interaction = .none
        self.hoveredWindow = nil
        self.pendingSnapWindow = nil
        self.snappedWindow = nil
        self.isWindowSnapIntact = false
        self.isWindowShadowEnabled = initialWindowShadowEnabled
        self.displays = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0) })
        self.minimumSelectionSize = max(1.0, minimumSelectionSize.isFinite ? minimumSelectionSize : Self.defaultMinimumSelectionSize)
        self.snapResolver = snapResolver
        self.dragThreshold = max(1.0, dragThreshold.isFinite ? dragThreshold : Self.defaultDragThreshold)
        self.shadowStyle = shadowStyle
    }

    /// 当前正在框选/微调的显示器元数据。
    public var activeDisplay: ScreenshotDisplayDescriptor? {
        guard let activeDisplayID else { return nil }
        return displays[activeDisplayID]
    }

    /// 当前选区在所在显示器缩放倍率下的物理像素尺寸。
    public var activePixelSize: ScreenshotPixelSize? {
        guard let selection, let display = activeDisplay else { return nil }
        return selection.pixelSize(backingScaleFactor: display.backingScaleFactor)
    }

    /// 当前悬停预选阶段（含按下后尚未超出拖拽阈值的瞬间）高亮展示的目标窗口。
    public var hoverPreviewTarget: WindowSnapTarget? {
        switch phase {
        case .idle:
            return hoveredWindow
        case .selecting:
            return pendingSnapWindow
        case .adjusting, .committed, .cancelled:
            return nil
        }
    }

    /// 当前悬停目标窗口在所在显示器缩放倍率下的物理像素尺寸。
    public var hoverPreviewPixelSize: ScreenshotPixelSize? {
        guard let target = hoverPreviewTarget, let display = displays[target.displayID] else {
            return nil
        }
        return target.bounds.pixelSize(backingScaleFactor: display.backingScaleFactor)
    }

    /// 底部快捷动作栏是否应当可见（仅在 `.adjusting` 且当前未处于拖拽微调动作中显示）。
    public var isToolbarVisible: Bool {
        phase == .adjusting && interaction == .none
    }

    /// 工具栏是否展示「阴影」开关（仅当选区来自完整窗口吸附且未手动调整破坏窗口边界）。
    public var canToggleWindowShadow: Bool {
        phase == .adjusting && isWindowSnapIntact
    }

    /// 当前导出与实时预览是否应当应用窗口圆角阴影。
    public var isWindowShadowActive: Bool {
        isWindowSnapIntact && isWindowShadowEnabled
    }

    /// 当前生效的阴影样式（未激活时返回 `nil`）。
    public var activeShadowStyle: ScreenshotShadowStyle? {
        isWindowShadowActive ? shadowStyle : nil
    }

    /// 在 `.idle` 悬停阶段更新鼠标所在窗口高亮目标。
    public mutating func updateHover(displayID: UInt32, at point: ScreenshotPoint) {
        guard phase == .idle, let display = displays[displayID] else {
            return
        }
        let clamped = SelectionRect.clampPoint(point, to: display.bounds)
        hoveredWindow = snapResolver.hitTest(at: clamped, on: displayID)
    }

    /// 清空悬停窗口高亮（例如鼠标离开屏幕画布时）。
    public mutating func clearHover() {
        hoveredWindow = nil
    }

    /// 设置窗口阴影开关状态。
    public mutating func setWindowShadowEnabled(_ enabled: Bool) {
        isWindowShadowEnabled = enabled
    }

    /// 切换窗口阴影开关状态。
    public mutating func toggleWindowShadow() {
        isWindowShadowEnabled.toggle()
    }

    /// 在指定显示器上开始新的区域框选（同时记录按下位置的候选窗口，未拖动即释放则直接吸附）。
    public mutating func beginSelection(displayID: UInt32, at point: ScreenshotPoint) {
        guard (phase == .idle || phase == .adjusting),
              let display = displays[displayID] else {
            return
        }
        let clamped = SelectionRect.clampPoint(point, to: display.bounds)
        phase = .selecting
        activeDisplayID = displayID
        interaction = .drawing(anchor: clamped)
        selection = SelectionRect(x: clamped.x, y: clamped.y, width: 0, height: 0)
        hoveredWindow = nil
        snappedWindow = nil
        isWindowSnapIntact = false
        pendingSnapWindow = snapResolver.hitTest(at: clamped, on: displayID)
    }

    /// 拖拽更新正在框选的区域；一旦位移达到 `dragThreshold` 自动脱离窗口吸附转为自由框选。
    public mutating func updateSelection(to point: ScreenshotPoint) {
        guard phase == .selecting,
              case let .drawing(anchor) = interaction,
              let display = activeDisplay else {
            return
        }
        let clamped = SelectionRect.clampPoint(point, to: display.bounds)
        if hypot(clamped.x - anchor.x, clamped.y - anchor.y) >= dragThreshold {
            pendingSnapWindow = nil
        }
        selection = SelectionRect.normalized(from: anchor, to: clamped)
    }

    /// 结束初始框选：若仍在窗口点击阈值内则锁定吸附窗口，否则校验自由选区进入 `.adjusting` 或退回 `.idle`。
    public mutating func finishSelection() {
        guard phase == .selecting else { return }
        if let pending = pendingSnapWindow,
           pending.bounds.width >= minimumSelectionSize,
           pending.bounds.height >= minimumSelectionSize {
            selection = pending.bounds
            snappedWindow = pending
            isWindowSnapIntact = true
            pendingSnapWindow = nil
            phase = .adjusting
            interaction = .none
            return
        }

        pendingSnapWindow = nil
        if let selection,
           selection.width >= minimumSelectionSize,
           selection.height >= minimumSelectionSize {
            snappedWindow = nil
            isWindowSnapIntact = false
            phase = .adjusting
            interaction = .none
        } else {
            phase = .idle
            activeDisplayID = nil
            selection = nil
            snappedWindow = nil
            isWindowSnapIntact = false
            interaction = .none
        }
    }

    /// 判定鼠标点在指定显示器上的命中目标（角控制点 > 边控制点 > 选区内部 > 外部）。
    public func hitTest(
        at point: ScreenshotPoint,
        on displayID: UInt32,
        handleHitRadius: Double = 7.0
    ) -> ScreenshotHitTarget {
        guard phase == .adjusting,
              activeDisplayID == displayID,
              let selection else {
            return .outside
        }

        let radius = max(2.0, handleHitRadius)

        for corner in ResizeHandle.corners {
            let center = corner.position(in: selection)
            if hypot(point.x - center.x, point.y - center.y) <= radius {
                return .handle(corner)
            }
        }

        if abs(point.y - selection.minY) <= radius && point.x >= selection.minX && point.x <= selection.maxX {
            return .handle(.top)
        }
        if abs(point.y - selection.maxY) <= radius && point.x >= selection.minX && point.x <= selection.maxX {
            return .handle(.bottom)
        }
        if abs(point.x - selection.minX) <= radius && point.y >= selection.minY && point.y <= selection.maxY {
            return .handle(.left)
        }
        if abs(point.x - selection.maxX) <= radius && point.y >= selection.minY && point.y <= selection.maxY {
            return .handle(.right)
        }

        if selection.contains(point) {
            return .interior
        }

        return .outside
    }

    /// 开始拖拽平移选区内部。
    public mutating func beginMove(at point: ScreenshotPoint) {
        guard phase == .adjusting,
              let selection,
              selection.contains(point) else {
            return
        }
        interaction = .moving(grabOffsetX: point.x - selection.x, grabOffsetY: point.y - selection.y)
    }

    /// 更新选区内部平移位置并严格钳制在当前显示器边界内。
    public mutating func updateMove(to point: ScreenshotPoint) {
        guard phase == .adjusting,
              case let .moving(offsetX, offsetY) = interaction,
              let currentSelection = selection,
              let display = activeDisplay else {
            return
        }

        let desiredDX = (point.x - offsetX) - currentSelection.x
        let desiredDY = (point.y - offsetY) - currentSelection.y
        let nextSelection = currentSelection.translated(dx: desiredDX, dy: desiredDY, clampedTo: display.bounds)
        selection = nextSelection
        if nextSelection != snappedWindow?.bounds {
            isWindowSnapIntact = false
        }
    }

    /// 开始通过指定控制点拖拽缩放选区。
    public mutating func beginResize(handle: ResizeHandle) {
        guard phase == .adjusting,
              let selection else {
            return
        }
        interaction = .resizing(handle: handle, initialSelection: selection)
    }

    /// 更新控制点拖拽缩放，锚定对边/对角并保护最小尺寸与显示器边界。
    public mutating func updateResize(to point: ScreenshotPoint) {
        guard phase == .adjusting,
              case let .resizing(handle, initial) = interaction,
              let display = activeDisplay else {
            return
        }

        let clamped = SelectionRect.clampPoint(point, to: display.bounds)
        let minEdge = min(minimumSelectionSize, min(display.bounds.width, display.bounds.height))

        var nextMinX = initial.minX
        var nextMaxX = initial.maxX
        var nextMinY = initial.minY
        var nextMaxY = initial.maxY

        if handle.adjustsMinX {
            nextMinX = min(clamped.x, initial.maxX - minEdge)
        }
        if handle.adjustsMaxX {
            nextMaxX = max(clamped.x, initial.minX + minEdge)
        }
        if handle.adjustsMinY {
            nextMinY = min(clamped.y, initial.maxY - minEdge)
        }
        if handle.adjustsMaxY {
            nextMaxY = max(clamped.y, initial.minY + minEdge)
        }

        let resized = SelectionRect(
            x: nextMinX,
            y: nextMinY,
            width: max(minEdge, nextMaxX - nextMinX),
            height: max(minEdge, nextMaxY - nextMinY)
        )
        let clampedSelection = resized.clamped(to: display.bounds)
        selection = clampedSelection
        if clampedSelection != snappedWindow?.bounds {
            isWindowSnapIntact = false
        }
    }

    /// 结束当前拖拽/微调交互（若处于 `.selecting` 则同步校验进入 `.adjusting`）。
    public mutating func endInteraction() {
        switch phase {
        case .selecting:
            finishSelection()
        case .adjusting:
            interaction = .none
        case .idle, .committed, .cancelled:
            break
        }
    }

    /// 提交指定出口动作（仅当存在有效选区时生效）。
    @discardableResult
    public mutating func commit(action: ScreenshotExitAction) -> Bool {
        guard phase == .adjusting,
              let selection,
              selection.width >= minimumSelectionSize,
              selection.height >= minimumSelectionSize else {
            return false
        }
        interaction = .none
        phase = .committed(action)
        return true
    }

    /// 取消本次截图会话。
    public mutating func cancel() {
        guard case .committed = phase else {
            interaction = .none
            hoveredWindow = nil
            pendingSnapWindow = nil
            phase = .cancelled
            return
        }
    }
}

/// 底部动作栏相对于选区的位置策略。
public enum ScreenshotToolbarPlacement: Equatable, Hashable, Sendable {
    /// 正常位于选区下方。
    case below
    /// 近屏幕底边空间不足时自动翻转至选区上方。
    case above
    /// 上下空间均不足（如全屏高度选区）时落于选区内部底端。
    case insideBottom
}

/// 底部动作栏计算结果（含逻辑 frame 与实际采用的位置策略）。
public struct ScreenshotToolbarLayoutResult: Equatable, Sendable {
    public let frame: SelectionRect
    public let placement: ScreenshotToolbarPlacement
}

/// 截图选区底部动作栏与尺寸徽标的纯 Swift 几何布局计算器。
public enum ScreenshotToolbarLayout: Sendable {
    /// 计算底部动作栏的悬浮位置，并在屏幕边缘自动翻转与水平安全钳制。
    public static func computeToolbarFrame(
        for selection: SelectionRect,
        toolbarSize: ScreenshotSize,
        in displayBounds: SelectionRect,
        gap: Double = 10,
        screenMargin: Double = 12,
        insideBottomInset: Double = 12
    ) -> ScreenshotToolbarLayoutResult {
        let minX = displayBounds.minX + screenMargin
        let maxX = max(minX, displayBounds.maxX - toolbarSize.width - screenMargin)
        let preferredX = selection.maxX - toolbarSize.width
        let clampedX = min(max(preferredX, minX), maxX)

        let minY = displayBounds.minY + screenMargin
        let maxY = max(minY, displayBounds.maxY - toolbarSize.height - screenMargin)

        let belowY = selection.maxY + gap
        if belowY <= maxY {
            return ScreenshotToolbarLayoutResult(
                frame: SelectionRect(x: clampedX, y: belowY, width: toolbarSize.width, height: toolbarSize.height),
                placement: .below
            )
        }

        let aboveY = selection.minY - gap - toolbarSize.height
        if aboveY >= minY {
            return ScreenshotToolbarLayoutResult(
                frame: SelectionRect(x: clampedX, y: aboveY, width: toolbarSize.width, height: toolbarSize.height),
                placement: .above
            )
        }

        let insideY = min(
            max(selection.maxY - insideBottomInset - toolbarSize.height, max(minY, selection.minY + 8)),
            maxY
        )
        return ScreenshotToolbarLayoutResult(
            frame: SelectionRect(x: clampedX, y: insideY, width: toolbarSize.width, height: toolbarSize.height),
            placement: .insideBottom
        )
    }

    /// 计算选区外侧实时 `W × H` 像素尺寸徽标位置，顶边空间不足时切入内侧顶角或下方。
    public static func computeSizeBadgeFrame(
        for selection: SelectionRect,
        badgeSize: ScreenshotSize,
        in displayBounds: SelectionRect,
        gap: Double = 8,
        screenMargin: Double = 8
    ) -> SelectionRect {
        let minX = displayBounds.minX + screenMargin
        let maxX = max(minX, displayBounds.maxX - badgeSize.width - screenMargin)
        let minY = displayBounds.minY + screenMargin
        let maxY = max(minY, displayBounds.maxY - badgeSize.height - screenMargin)

        let preferredAboveY = selection.minY - gap - badgeSize.height
        if preferredAboveY >= minY {
            let x = min(max(selection.minX, minX), maxX)
            return SelectionRect(x: x, y: preferredAboveY, width: badgeSize.width, height: badgeSize.height)
        }

        if selection.height >= badgeSize.height + 14 {
            let x = min(max(selection.minX + 6, minX), maxX)
            let y = min(max(selection.minY + 6, minY), maxY)
            return SelectionRect(x: x, y: y, width: badgeSize.width, height: badgeSize.height)
        }

        let belowY = min(selection.maxY + gap, maxY)
        let x = min(max(selection.minX, minX), maxX)
        return SelectionRect(x: x, y: belowY, width: badgeSize.width, height: badgeSize.height)
    }
}
