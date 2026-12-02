import Foundation

/// 纯 Swift、`Sendable` 的交互式截图标注画布状态机。
///
/// 负责管理：
/// - 8 种标注工具切换与当前会话样式记忆（颜色 + 档位 + 马赛克效果/绘制模式）；
/// - 矩形/椭圆/框选马赛克/高亮聚光灯（含 `Shift` 等比约束）、箭头、画笔/涂抹马赛克（微步过滤）、步骤序号（`max + 1` 自动递增）与行内文字标注创建与重编辑；
/// - 分图层逆 Z-order 精准命中测试（前景 > 马赛克 > 聚光灯）、选中标注拖拽移动（单次拖拽合并为单步撤销）及删除；
/// - 有上限保护的 Undo / Redo 历史栈与新选区重置保护。
public struct AnnotationCanvasState: Equatable, Sendable {
    public static let defaultMinimumShapeSize: Double = 4.0
    public static let defaultMinimumArrowLength: Double = 6.0
    public static let defaultMaxUndoDepth: Int = 100
    private static let minimumFreehandStepDistance: Double = 1.5

    private enum ActiveDraftMode: Equatable, Sendable {
        case shape(tool: AnnotationTool, anchor: ScreenshotPoint, current: ScreenshotPoint, isAspectLocked: Bool, bounds: SelectionRect?)
        case arrow(anchor: ScreenshotPoint, current: ScreenshotPoint)
        case freehand(points: [ScreenshotPoint])
        case mosaicBrush(points: [ScreenshotPoint], strokeWidth: Double)
        case stepNumber(center: ScreenshotPoint, number: Int, bounds: SelectionRect?)
    }

    private struct ActiveMoveSession: Equatable, Sendable {
        let targetID: UUID
        let initialItems: [AnnotationItem]
        let startPoint: ScreenshotPoint
        var lastDeltaX: Double
        var lastDeltaY: Double
    }

    public private(set) var activeTool: AnnotationTool?
    public private(set) var currentStyle: AnnotationStyle
    public private(set) var items: [AnnotationItem]
    public private(set) var draftItem: AnnotationItem?
    public private(set) var selectedAnnotationID: UUID?

    public let minimumShapeSize: Double
    public let minimumArrowLength: Double
    public let maxUndoDepth: Int

    private var activeDraftMode: ActiveDraftMode?
    private var activeMove: ActiveMoveSession?
    private var undoStack: [[AnnotationItem]]
    private var redoStack: [[AnnotationItem]]

    /// 创建标注画布状态机。
    public init(
        initialStyle: AnnotationStyle = .default,
        minimumShapeSize: Double = AnnotationCanvasState.defaultMinimumShapeSize,
        minimumArrowLength: Double = AnnotationCanvasState.defaultMinimumArrowLength,
        maxUndoDepth: Int = AnnotationCanvasState.defaultMaxUndoDepth
    ) {
        self.activeTool = nil
        self.currentStyle = initialStyle
        self.items = []
        self.draftItem = nil
        self.selectedAnnotationID = nil
        self.minimumShapeSize = max(1.0, minimumShapeSize.isFinite ? minimumShapeSize : Self.defaultMinimumShapeSize)
        self.minimumArrowLength = max(1.0, minimumArrowLength.isFinite ? minimumArrowLength : Self.defaultMinimumArrowLength)
        self.maxUndoDepth = max(1, maxUndoDepth)
        self.activeDraftMode = nil
        self.activeMove = nil
        self.undoStack = []
        self.redoStack = []
    }

    /// 是否正在拖拽绘制新标注。
    public var isDrawing: Bool {
        activeDraftMode != nil
    }

    /// 是否正在拖拽移动已选中标注。
    public var isMovingSelection: Bool {
        activeMove != nil
    }

    /// 是否存在可撤销的历史操作。
    public var canUndo: Bool {
        !undoStack.isEmpty
    }

    /// 是否存在可重做的历史操作。
    public var canRedo: Bool {
        !redoStack.isEmpty
    }

    /// 当前待渲染的完整标注列表（包含尚未松手的绘制预览项）。
    public var renderableItems: [AnnotationItem] {
        if let draftItem {
            return items + [draftItem]
        }
        return items
    }

    /// 当前选中的标注条目。
    public var selectedAnnotation: AnnotationItem? {
        guard let selectedAnnotationID else { return nil }
        return items.first(where: { $0.id == selectedAnnotationID })
    }

    /// 下一个步骤序号（严格取当前画布已有步骤序号最大值 + 1，画布无序号时从 1 开始）。
    public var nextStepNumber: Int {
        let maxExisting = items.compactMap { item -> Int? in
            if case let .stepNumber(_, number) = item.geometry {
                return number
            }
            return nil
        }.max() ?? 0
        return maxExisting + 1
    }

    // MARK: - Tool & Style

    /// 直接设置当前激活工具（传 `nil` 回到指针微调模式）。
    public mutating func selectTool(_ tool: AnnotationTool?) {
        activeTool = tool
    }

    /// 切换工具激活状态：点击已激活工具时退出返回 `nil` 指针模式。
    public mutating func toggleTool(_ tool: AnnotationTool) {
        activeTool = (activeTool == tool) ? nil : tool
    }

    /// 更新当前颜色并在需要时同步应用至当前选中标注（记为一次可撤销操作）。
    public mutating func setColor(_ color: AnnotationColorPreset, applyToSelected: Bool = true) {
        var nextStyle = currentStyle
        nextStyle.color = color
        setStyle(nextStyle, applyToSelected: applyToSelected)
    }

    /// 更新当前粗细/字号/强度档位并在需要时同步应用至当前选中标注（记为一次可撤销操作）。
    public mutating func setSizeTier(_ sizeTier: AnnotationSizeTier, applyToSelected: Bool = true) {
        var nextStyle = currentStyle
        nextStyle.sizeTier = sizeTier
        setStyle(nextStyle, applyToSelected: applyToSelected)
    }

    /// 切换马赛克打码效果（像素化 / 高斯模糊），可选同步更新当前选中打码标注。
    public mutating func setMosaicKind(_ kind: AnnotationMosaicKind, applyToSelected: Bool = true) {
        var nextStyle = currentStyle
        nextStyle.mosaicKind = kind
        setStyle(nextStyle, applyToSelected: applyToSelected)
    }

    /// 切换马赛克打码绘制方式（框选 / 涂抹），并记忆在当前会话样式中。
    public mutating func setMosaicDrawMode(_ mode: AnnotationMosaicDrawMode) {
        currentStyle.mosaicDrawMode = mode
    }

    /// 整体更新当前样式（自动记忆于当前会话），可选同步应用至已选中标注。
    public mutating func setStyle(_ style: AnnotationStyle, applyToSelected: Bool = true) {
        currentStyle = style
        guard applyToSelected,
              let selectedAnnotationID,
              let index = items.firstIndex(where: { $0.id == selectedAnnotationID }),
              items[index].style != style else {
            return
        }
        pushUndoSnapshot(items)
        items[index].style = style
    }

    // MARK: - Drawing

    /// 按当前激活工具（矩形/椭圆/箭头/画笔/马赛克/步骤序号/高亮聚光灯）开始绘制新标注。
    public mutating func beginDrawing(
        at point: ScreenshotPoint,
        isAspectLocked: Bool = false,
        in bounds: SelectionRect? = nil
    ) {
        guard let activeTool, activeTool != .text else { return }
        let safePoint = Self.clampIfNeeded(AnnotationGeometryHelper.sanitize(point), to: bounds)
        selectedAnnotationID = nil

        switch activeTool {
        case .rectangle, .ellipse, .highlight:
            beginShapeDrawing(tool: activeTool, at: safePoint, isAspectLocked: isAspectLocked, bounds: bounds)

        case .mosaic:
            switch currentStyle.mosaicDrawMode {
            case .rectangle:
                beginShapeDrawing(tool: .mosaic, at: safePoint, isAspectLocked: isAspectLocked, bounds: bounds)
            case .brush:
                let strokeWidth = currentStyle.sizeTier.mosaicBrushWidth
                activeDraftMode = .mosaicBrush(points: [safePoint], strokeWidth: strokeWidth)
                draftItem = AnnotationItem(
                    style: currentStyle,
                    geometry: .mosaic(.brush(points: [safePoint], strokeWidth: strokeWidth))
                )
            }

        case .arrow:
            activeDraftMode = .arrow(anchor: safePoint, current: safePoint)
            draftItem = AnnotationItem(style: currentStyle, geometry: .arrow(start: safePoint, end: safePoint))

        case .pen:
            activeDraftMode = .freehand(points: [safePoint])
            draftItem = AnnotationItem(style: currentStyle, geometry: .freehand(points: [safePoint]))

        case .stepNumber:
            let step = nextStepNumber
            activeDraftMode = .stepNumber(center: safePoint, number: step, bounds: bounds)
            draftItem = AnnotationItem(style: currentStyle, geometry: .stepNumber(center: safePoint, number: step))

        case .text:
            break
        }
    }

    /// 拖拽更新正在绘制的标注形状或路径。
    public mutating func updateDrawing(
        to point: ScreenshotPoint,
        isAspectLocked: Bool = false,
        in bounds: SelectionRect? = nil
    ) {
        guard let mode = activeDraftMode else { return }
        let safePoint = AnnotationGeometryHelper.sanitize(point)

        switch mode {
        case let .shape(tool, anchor, _, _, initialBounds):
            let effectiveBounds = bounds ?? initialBounds
            let clamped = Self.clampIfNeeded(safePoint, to: effectiveBounds)
            activeDraftMode = .shape(
                tool: tool,
                anchor: anchor,
                current: clamped,
                isAspectLocked: isAspectLocked,
                bounds: effectiveBounds
            )
            let rect = AnnotationGeometryHelper.makeShapeRect(
                from: anchor,
                to: clamped,
                isAspectLocked: isAspectLocked,
                clampedTo: effectiveBounds
            )
            if let geometry = Self.makeShapeGeometry(tool: tool, rect: rect) {
                draftItem = AnnotationItem(id: draftItem?.id ?? UUID(), style: currentStyle, geometry: geometry)
            }

        case let .arrow(anchor, _):
            let clamped = Self.clampIfNeeded(safePoint, to: bounds)
            activeDraftMode = .arrow(anchor: anchor, current: clamped)
            draftItem = AnnotationItem(
                id: draftItem?.id ?? UUID(),
                style: currentStyle,
                geometry: .arrow(start: anchor, end: clamped)
            )

        case var .freehand(points):
            let clamped = Self.clampIfNeeded(safePoint, to: bounds)
            if Self.appendPointIfMoved(clamped, to: &points) {
                activeDraftMode = .freehand(points: points)
                draftItem = AnnotationItem(
                    id: draftItem?.id ?? UUID(),
                    style: currentStyle,
                    geometry: .freehand(points: points)
                )
            }

        case .mosaicBrush(var points, let strokeWidth):
            let clamped = Self.clampIfNeeded(safePoint, to: bounds)
            if Self.appendPointIfMoved(clamped, to: &points) {
                activeDraftMode = .mosaicBrush(points: points, strokeWidth: strokeWidth)
                draftItem = AnnotationItem(
                    id: draftItem?.id ?? UUID(),
                    style: currentStyle,
                    geometry: .mosaic(.brush(points: points, strokeWidth: strokeWidth))
                )
            }

        case let .stepNumber(_, number, initialBounds):
            let effectiveBounds = bounds ?? initialBounds
            let clamped = Self.clampIfNeeded(safePoint, to: effectiveBounds)
            activeDraftMode = .stepNumber(center: clamped, number: number, bounds: effectiveBounds)
            draftItem = AnnotationItem(
                id: draftItem?.id ?? UUID(),
                style: currentStyle,
                geometry: .stepNumber(center: clamped, number: number)
            )
        }
    }

    /// 在矩形/椭圆/框选马赛克/聚光灯拖拽中途实时切换 `Shift` 等比锁定状态。
    public mutating func setAspectLocked(_ isLocked: Bool, in bounds: SelectionRect? = nil) {
        guard case let .shape(tool, anchor, current, previousLocked, initialBounds) = activeDraftMode,
              previousLocked != isLocked else {
            return
        }
        let effectiveBounds = bounds ?? initialBounds
        activeDraftMode = .shape(
            tool: tool,
            anchor: anchor,
            current: current,
            isAspectLocked: isLocked,
            bounds: effectiveBounds
        )
        let rect = AnnotationGeometryHelper.makeShapeRect(
            from: anchor,
            to: current,
            isAspectLocked: isLocked,
            clampedTo: effectiveBounds
        )
        if let geometry = Self.makeShapeGeometry(tool: tool, rect: rect) {
            draftItem = AnnotationItem(id: draftItem?.id ?? UUID(), style: currentStyle, geometry: geometry)
        }
    }

    /// 结束当前拖拽绘制；若满足有效最小尺寸/长度则写入画布并压入撤销栈。
    @discardableResult
    public mutating func finishDrawing() -> AnnotationItem? {
        guard let mode = activeDraftMode, let candidate = draftItem else {
            activeDraftMode = nil
            draftItem = nil
            return nil
        }
        activeDraftMode = nil
        draftItem = nil

        let isValid: Bool
        switch mode {
        case .shape:
            switch candidate.geometry {
            case let .rectangle(rect),
                 let .ellipse(rect),
                 let .highlight(rect),
                 let .mosaic(.rectangle(rect)):
                isValid = rect.width >= minimumShapeSize && rect.height >= minimumShapeSize
            default:
                isValid = false
            }
        case let .arrow(anchor, current):
            isValid = hypot(current.x - anchor.x, current.y - anchor.y) >= minimumArrowLength
        case let .freehand(points), let .mosaicBrush(points, _):
            isValid = points.count >= 2
        case .stepNumber:
            isValid = true
        }

        guard isValid else { return nil }
        pushUndoSnapshot(items)
        items.append(candidate)
        selectedAnnotationID = candidate.id
        return candidate
    }

    /// 中止当前绘制且不产生撤销记录。
    public mutating func cancelDrawing() {
        activeDraftMode = nil
        draftItem = nil
    }

    // MARK: - Text Annotation

    /// 提交行内文字标注（新建或编辑已有文字条目）。纯空白内容新建时直接忽略，编辑已有条目置空时将其删除。
    @discardableResult
    public mutating func commitTextAnnotation(
        origin: ScreenshotPoint,
        content: String,
        maxWidth: Double?,
        style: AnnotationStyle? = nil,
        editingExistingID: UUID? = nil
    ) -> AnnotationItem? {
        let resolvedStyle = style ?? currentStyle
        currentStyle = resolvedStyle
        let safeOrigin = AnnotationGeometryHelper.sanitize(origin)
        let safeMaxWidth: Double? = {
            guard let maxWidth, maxWidth.isFinite else { return nil }
            return max(40, maxWidth)
        }()

        let isEffectivelyEmpty = content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if let editingExistingID,
           let existingIndex = items.firstIndex(where: { $0.id == editingExistingID }) {
            if isEffectivelyEmpty {
                pushUndoSnapshot(items)
                items.remove(at: existingIndex)
                if selectedAnnotationID == editingExistingID {
                    selectedAnnotationID = nil
                }
                return nil
            }
            let updated = AnnotationItem(
                id: editingExistingID,
                style: resolvedStyle,
                geometry: .text(origin: safeOrigin, content: content, maxWidth: safeMaxWidth)
            )
            if items[existingIndex] != updated {
                pushUndoSnapshot(items)
                items[existingIndex] = updated
            }
            selectedAnnotationID = updated.id
            return updated
        }

        guard !isEffectivelyEmpty else {
            return nil
        }

        let created = AnnotationItem(
            style: resolvedStyle,
            geometry: .text(origin: safeOrigin, content: content, maxWidth: safeMaxWidth)
        )
        pushUndoSnapshot(items)
        items.append(created)
        selectedAnnotationID = created.id
        return created
    }

    // MARK: - Selection, Hit-Testing, Moving & Deletion

    /// 按视觉图层优先级分层逆 Z-order（前景标注 > 马赛克 > 聚光灯，每层内顶层优先）执行命中测试。
    public func hitTest(at point: ScreenshotPoint, extraTolerance: Double = 0) -> AnnotationItem? {
        let safePoint = AnnotationGeometryHelper.sanitize(point)
        let layerOrder: [AnnotationRenderLayer] = [.foreground, .mosaic, .highlight]
        for layer in layerOrder {
            if let hit = items.reversed().first(where: {
                $0.renderLayer == layer && $0.hitTest(at: safePoint, extraTolerance: extraTolerance)
            }) {
                return hit
            }
        }
        return nil
    }

    /// 命中测试并更新选中态（未命中时清空选中）。
    @discardableResult
    public mutating func selectAnnotation(at point: ScreenshotPoint) -> AnnotationItem? {
        let hit = hitTest(at: point)
        selectedAnnotationID = hit?.id
        return hit
    }

    /// 直接按 ID 选中标注（传入 `nil` 或不存在 ID 时清空选中）。
    public mutating func selectAnnotation(id: UUID?) {
        guard let id, items.contains(where: { $0.id == id }) else {
            selectedAnnotationID = nil
            return
        }
        selectedAnnotationID = id
    }

    /// 开始拖拽移动当前选中的标注。
    @discardableResult
    public mutating func beginMoveSelectedAnnotation(at point: ScreenshotPoint) -> Bool {
        guard let selectedAnnotationID,
              items.contains(where: { $0.id == selectedAnnotationID }) else {
            return false
        }
        activeMove = ActiveMoveSession(
            targetID: selectedAnnotationID,
            initialItems: items,
            startPoint: AnnotationGeometryHelper.sanitize(point),
            lastDeltaX: 0,
            lastDeltaY: 0
        )
        return true
    }

    /// 实时更新选中标注的拖拽移动位置。
    public mutating func updateMoveSelectedAnnotation(to point: ScreenshotPoint) {
        guard var move = activeMove,
              let index = move.initialItems.firstIndex(where: { $0.id == move.targetID }) else {
            return
        }
        let safePoint = AnnotationGeometryHelper.sanitize(point)
        let dx = safePoint.x - move.startPoint.x
        let dy = safePoint.y - move.startPoint.y
        move.lastDeltaX = dx
        move.lastDeltaY = dy
        activeMove = move

        var nextItems = move.initialItems
        nextItems[index] = move.initialItems[index].translated(dx: dx, dy: dy)
        items = nextItems
    }

    /// 结束拖拽移动；仅当真实发生位移时才压入一条撤销快照。
    @discardableResult
    public mutating func endMoveSelectedAnnotation() -> Bool {
        guard let move = activeMove else { return false }
        activeMove = nil

        let movedDistance = hypot(move.lastDeltaX, move.lastDeltaY)
        guard movedDistance >= 0.5 else {
            items = move.initialItems
            return false
        }

        pushUndoSnapshot(move.initialItems)
        return true
    }

    /// 删除当前选中的标注并记录一条可撤销操作。
    @discardableResult
    public mutating func deleteSelectedAnnotation() -> Bool {
        guard let selectedAnnotationID,
              let index = items.firstIndex(where: { $0.id == selectedAnnotationID }) else {
            return false
        }
        pushUndoSnapshot(items)
        items.remove(at: index)
        self.selectedAnnotationID = nil
        return true
    }

    // MARK: - Undo / Redo & Reset

    /// 撤销最近一次标注修改（绘制、移动、样式修改、文本编辑或删除）。
    @discardableResult
    public mutating func undo() -> Bool {
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(items)
        items = previous
        if let selectedAnnotationID, !items.contains(where: { $0.id == selectedAnnotationID }) {
            self.selectedAnnotationID = nil
        }
        return true
    }

    /// 重做最近一次被撤销的标注修改。
    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(items)
        items = next
        if let selectedAnnotationID, !items.contains(where: { $0.id == selectedAnnotationID }) {
            self.selectedAnnotationID = nil
        }
        return true
    }

    /// 重新框选新区域时清空标注条目与历史栈，同时保留当前会话选中的工具与样式配置。
    public mutating func resetForNewSelection() {
        items.removeAll()
        draftItem = nil
        selectedAnnotationID = nil
        activeDraftMode = nil
        activeMove = nil
        undoStack.removeAll()
        redoStack.removeAll()
    }

    // MARK: - Helpers

    private mutating func beginShapeDrawing(
        tool: AnnotationTool,
        at safePoint: ScreenshotPoint,
        isAspectLocked: Bool,
        bounds: SelectionRect?
    ) {
        activeDraftMode = .shape(
            tool: tool,
            anchor: safePoint,
            current: safePoint,
            isAspectLocked: isAspectLocked,
            bounds: bounds
        )
        let rect = SelectionRect(x: safePoint.x, y: safePoint.y, width: 0, height: 0)
        if let geometry = Self.makeShapeGeometry(tool: tool, rect: rect) {
            draftItem = AnnotationItem(style: currentStyle, geometry: geometry)
        }
    }

    private static func makeShapeGeometry(tool: AnnotationTool, rect: SelectionRect) -> AnnotationGeometry? {
        switch tool {
        case .rectangle: return .rectangle(rect)
        case .ellipse: return .ellipse(rect)
        case .mosaic: return .mosaic(.rectangle(rect))
        case .highlight: return .highlight(rect)
        case .arrow, .pen, .text, .stepNumber: return nil
        }
    }

    private static func appendPointIfMoved(_ point: ScreenshotPoint, to points: inout [ScreenshotPoint]) -> Bool {
        if let last = points.last {
            guard hypot(point.x - last.x, point.y - last.y) >= Self.minimumFreehandStepDistance else {
                return false
            }
        }
        points.append(point)
        return true
    }

    private mutating func pushUndoSnapshot(_ snapshot: [AnnotationItem]) {
        undoStack.append(snapshot)
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst(undoStack.count - maxUndoDepth)
        }
        redoStack.removeAll()
    }

    private static func clampIfNeeded(_ point: ScreenshotPoint, to bounds: SelectionRect?) -> ScreenshotPoint {
        guard let bounds else { return point }
        return SelectionRect.clampPoint(point, to: bounds)
    }
}
