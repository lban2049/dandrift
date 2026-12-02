import CoreGraphics
import Foundation

/// 交互式截图画布支持的标注工具类型（基础矢量/文字标注 + 马赛克打码/步骤序号/高亮聚光灯）。
public enum AnnotationTool: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case rectangle
    case ellipse
    case arrow
    case pen
    case text
    case mosaic
    case stepNumber
    case highlight

    /// 面向工具栏与无障碍提示的中文显示名称。
    public var displayName: String {
        switch self {
        case .rectangle: return "矩形框"
        case .ellipse: return "椭圆框"
        case .arrow: return "箭头"
        case .pen: return "画笔"
        case .text: return "文字"
        case .mosaic: return "马赛克"
        case .stepNumber: return "步骤序号"
        case .highlight: return "高亮聚光灯"
        }
    }

    /// 对应的 SF Symbols 图标名。
    public var systemImageName: String {
        switch self {
        case .rectangle: return "square"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .pen: return "scribble"
        case .text: return "textformat"
        case .mosaic: return "checkerboard.rectangle"
        case .stepNumber: return "1.circle"
        case .highlight: return "flashlight.on.fill"
        }
    }
}

/// 隐私打码效果类型（像素化马赛克 / 高斯模糊）。
public enum AnnotationMosaicKind: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case pixelate
    case gaussianBlur

    /// 效果显示名称。
    public var displayName: String {
        switch self {
        case .pixelate: return "马赛克"
        case .gaussianBlur: return "高斯模糊"
        }
    }
}

/// 马赛克打码绘制方式（矩形框选 / 画笔涂抹）。
public enum AnnotationMosaicDrawMode: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case rectangle
    case brush

    /// 绘制方式显示名称。
    public var displayName: String {
        switch self {
        case .rectangle: return "框选"
        case .brush: return "涂抹"
        }
    }
}

/// 马赛克打码几何区域。
public enum AnnotationMosaicShape: Equatable, Hashable, Codable, Sendable {
    case rectangle(SelectionRect)
    case brush(points: [ScreenshotPoint], strokeWidth: Double)
}

/// 纯 Swift、`Sendable` 的 RGBA 颜色分量值（范围 `0.0...1.0`）。
public struct AnnotationRGBA: Equatable, Hashable, Codable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    /// 创建经过区间夹紧的 RGBA 颜色值。
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red.isFinite ? min(max(0, red), 1) : 0
        self.green = green.isFinite ? min(max(0, green), 1) : 0
        self.blue = blue.isFinite ? min(max(0, blue), 1) : 0
        self.alpha = alpha.isFinite ? min(max(0, alpha), 1) : 1
    }

    /// 转换为 sRGB `CGColor`。
    public var cgColor: CGColor {
        CGColor(
            colorSpace: CGColorSpaceCreateDeviceRGB(),
            components: [CGFloat(red), CGFloat(green), CGFloat(blue), CGFloat(alpha)]
        ) ?? CGColor(gray: 0, alpha: CGFloat(alpha))
    }
}

/// 标注常用预设色板（红/橙/黄/绿/蓝/白/黑）。
public enum AnnotationColorPreset: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case red
    case orange
    case yellow
    case green
    case blue
    case white
    case black

    /// 预设色板中文名。
    public var displayName: String {
        switch self {
        case .red: return "红色"
        case .orange: return "橙色"
        case .yellow: return "黄色"
        case .green: return "绿色"
        case .blue: return "蓝色"
        case .white: return "白色"
        case .black: return "黑色"
        }
    }

    /// 对应的纯色 RGBA 分量。
    public var rgba: AnnotationRGBA {
        switch self {
        case .red:
            return AnnotationRGBA(red: 1.0, green: 0.231, blue: 0.188)
        case .orange:
            return AnnotationRGBA(red: 1.0, green: 0.584, blue: 0.0)
        case .yellow:
            return AnnotationRGBA(red: 1.0, green: 0.8, blue: 0.0)
        case .green:
            return AnnotationRGBA(red: 0.204, green: 0.78, blue: 0.349)
        case .blue:
            return AnnotationRGBA(red: 0.039, green: 0.518, blue: 1.0)
        case .white:
            return AnnotationRGBA(red: 1.0, green: 1.0, blue: 1.0)
        case .black:
            return AnnotationRGBA(red: 0.11, green: 0.11, blue: 0.118)
        }
    }

    /// 转换为 `CGColor`。
    public var cgColor: CGColor {
        rgba.cgColor
    }
}

/// 标注线宽与文字字号的 3 档预设尺寸（小/中/大）。
public enum AnnotationSizeTier: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case small
    case medium
    case large

    /// 档位显示标签。
    public var displayName: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .large: return "大"
        }
    }

    /// 对应图形描边线宽（逻辑点）。
    public var strokeWidth: Double {
        switch self {
        case .small: return 2.0
        case .medium: return 4.0
        case .large: return 6.5
        }
    }

    /// 对应文字标注字号（逻辑点）。
    public var fontSize: Double {
        switch self {
        case .small: return 14.0
        case .medium: return 18.0
        case .large: return 24.0
        }
    }

    /// 对应圆形步骤序号徽标半径（逻辑点）。
    public var stepNumberRadius: Double {
        switch self {
        case .small: return 11.0
        case .medium: return 14.0
        case .large: return 18.0
        }
    }

    /// 对应步骤序号徽标内数字字号（逻辑点）。
    public var stepNumberFontSize: Double {
        switch self {
        case .small: return 12.0
        case .medium: return 15.0
        case .large: return 19.0
        }
    }

    /// 对应像素化马赛克块尺寸（逻辑点）。
    public var mosaicPixelScale: Double {
        switch self {
        case .small: return 8.0
        case .medium: return 14.0
        case .large: return 22.0
        }
    }

    /// 对应高斯模糊半径（逻辑点）。
    public var mosaicBlurRadius: Double {
        switch self {
        case .small: return 6.0
        case .medium: return 12.0
        case .large: return 20.0
        }
    }

    /// 对应马赛克涂抹画笔直径（逻辑点）。
    public var mosaicBrushWidth: Double {
        switch self {
        case .small: return 14.0
        case .medium: return 22.0
        case .large: return 34.0
        }
    }

    /// 对应高亮聚光灯外部暗色遮罩不透明度。
    public var highlightMaskAlpha: Double {
        switch self {
        case .small: return 0.36
        case .medium: return 0.52
        case .large: return 0.68
        }
    }

    /// 马赛克强度标签。
    public var mosaicIntensityDisplayName: String {
        switch self {
        case .small: return "弱"
        case .medium: return "中"
        case .large: return "强"
        }
    }

    /// 聚光灯暗度标签。
    public var highlightDimDisplayName: String {
        switch self {
        case .small: return "浅"
        case .medium: return "中"
        case .large: return "深"
        }
    }
}

/// 标注外观样式配置（颜色 + 档位 + 打码效果/模式）。
public struct AnnotationStyle: Equatable, Hashable, Codable, Sendable {
    /// 会话初始默认样式（红色 + 中档 + 框选像素马赛克）。
    public static let `default` = AnnotationStyle(color: .red, sizeTier: .medium)

    public var color: AnnotationColorPreset
    public var sizeTier: AnnotationSizeTier
    public var mosaicKind: AnnotationMosaicKind
    public var mosaicDrawMode: AnnotationMosaicDrawMode

    private enum CodingKeys: String, CodingKey {
        case color
        case sizeTier
        case mosaicKind
        case mosaicDrawMode
    }

    /// 创建标注样式。
    public init(
        color: AnnotationColorPreset = .red,
        sizeTier: AnnotationSizeTier = .medium,
        mosaicKind: AnnotationMosaicKind = .pixelate,
        mosaicDrawMode: AnnotationMosaicDrawMode = .rectangle
    ) {
        self.color = color
        self.sizeTier = sizeTier
        self.mosaicKind = mosaicKind
        self.mosaicDrawMode = mosaicDrawMode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.color = try container.decodeIfPresent(AnnotationColorPreset.self, forKey: .color) ?? .red
        self.sizeTier = try container.decodeIfPresent(AnnotationSizeTier.self, forKey: .sizeTier) ?? .medium
        self.mosaicKind = try container.decodeIfPresent(AnnotationMosaicKind.self, forKey: .mosaicKind) ?? .pixelate
        self.mosaicDrawMode = try container.decodeIfPresent(AnnotationMosaicDrawMode.self, forKey: .mosaicDrawMode) ?? .rectangle
    }

    /// 当前档位对应的描边线宽（pt）。
    public var strokeWidth: Double {
        sizeTier.strokeWidth
    }

    /// 当前档位对应的文字字号（pt）。
    public var fontSize: Double {
        sizeTier.fontSize
    }
}

/// 标注几何负载（所有坐标统一采用显示器本地逻辑点坐标系，与 `SelectionRect` 对齐）。
public enum AnnotationGeometry: Equatable, Hashable, Codable, Sendable {
    case rectangle(SelectionRect)
    case ellipse(SelectionRect)
    case arrow(start: ScreenshotPoint, end: ScreenshotPoint)
    case freehand(points: [ScreenshotPoint])
    case text(origin: ScreenshotPoint, content: String, maxWidth: Double?)
    case mosaic(AnnotationMosaicShape)
    case stepNumber(center: ScreenshotPoint, number: Int)
    case highlight(SelectionRect)

    /// 按逻辑位移平移当前几何形状。
    public func translated(dx: Double, dy: Double) -> AnnotationGeometry {
        let safeDX = dx.isFinite ? dx : 0
        let safeDY = dy.isFinite ? dy : 0

        switch self {
        case let .rectangle(rect):
            return .rectangle(SelectionRect(x: rect.x + safeDX, y: rect.y + safeDY, width: rect.width, height: rect.height))
        case let .ellipse(rect):
            return .ellipse(SelectionRect(x: rect.x + safeDX, y: rect.y + safeDY, width: rect.width, height: rect.height))
        case let .arrow(start, end):
            return .arrow(
                start: ScreenshotPoint(x: start.x + safeDX, y: start.y + safeDY),
                end: ScreenshotPoint(x: end.x + safeDX, y: end.y + safeDY)
            )
        case let .freehand(points):
            return .freehand(points: points.map { ScreenshotPoint(x: $0.x + safeDX, y: $0.y + safeDY) })
        case let .text(origin, content, maxWidth):
            return .text(
                origin: ScreenshotPoint(x: origin.x + safeDX, y: origin.y + safeDY),
                content: content,
                maxWidth: maxWidth
            )
        case let .mosaic(shape):
            switch shape {
            case let .rectangle(rect):
                return .mosaic(.rectangle(SelectionRect(x: rect.x + safeDX, y: rect.y + safeDY, width: rect.width, height: rect.height)))
            case let .brush(points, strokeWidth):
                return .mosaic(.brush(
                    points: points.map { ScreenshotPoint(x: $0.x + safeDX, y: $0.y + safeDY) },
                    strokeWidth: strokeWidth
                ))
            }
        case let .stepNumber(center, number):
            return .stepNumber(
                center: ScreenshotPoint(x: center.x + safeDX, y: center.y + safeDY),
                number: number
            )
        case let .highlight(rect):
            return .highlight(SelectionRect(x: rect.x + safeDX, y: rect.y + safeDY, width: rect.width, height: rect.height))
        }
    }
}

/// 标注合成渲染图层优先级（底图之上依次为：马赛克/模糊 → 聚光灯暗色遮罩 → 前景标注）。
public enum AnnotationRenderLayer: Int, Comparable, Sendable {
    case mosaic = 0
    case highlight = 1
    case foreground = 2

    public static func < (lhs: AnnotationRenderLayer, rhs: AnnotationRenderLayer) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// 单条可编辑、可渲染的画布标注条目。
public struct AnnotationItem: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: UUID
    public var style: AnnotationStyle
    public var geometry: AnnotationGeometry

    /// 创建标注条目。
    public init(id: UUID = UUID(), style: AnnotationStyle, geometry: AnnotationGeometry) {
        self.id = id
        self.style = style
        self.geometry = geometry
    }

    /// 对应的工具类别。
    public var tool: AnnotationTool {
        switch geometry {
        case .rectangle: return .rectangle
        case .ellipse: return .ellipse
        case .arrow: return .arrow
        case .freehand: return .pen
        case .text: return .text
        case .mosaic: return .mosaic
        case .stepNumber: return .stepNumber
        case .highlight: return .highlight
        }
    }

    /// 所属渲染图层。
    public var renderLayer: AnnotationRenderLayer {
        switch geometry {
        case .mosaic: return .mosaic
        case .highlight: return .highlight
        case .rectangle, .ellipse, .arrow, .freehand, .text, .stepNumber: return .foreground
        }
    }

    /// 返回按位移平移后的副本。
    public func translated(dx: Double, dy: Double) -> AnnotationItem {
        AnnotationItem(id: id, style: style, geometry: geometry.translated(dx: dx, dy: dy))
    }

    /// 返回包含该标注可视轮廓的逻辑外接矩形（用于编辑态选中框绘制与裁剪对齐）。
    public func boundingRect() -> SelectionRect {
        switch geometry {
        case let .rectangle(rect), let .ellipse(rect), let .highlight(rect):
            return rect
        case let .arrow(start, end):
            var minX = min(start.x, end.x)
            var maxX = max(start.x, end.x)
            var minY = min(start.y, end.y)
            var maxY = max(start.y, end.y)
            if let head = AnnotationGeometryHelper.arrowHeadPoints(
                start: start,
                end: end,
                strokeWidth: style.strokeWidth
            ) {
                for pt in [head.tip, head.leftWing, head.notch, head.rightWing] {
                    minX = min(minX, pt.x)
                    maxX = max(maxX, pt.x)
                    minY = min(minY, pt.y)
                    maxY = max(maxY, pt.y)
                }
            }
            return SelectionRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        case let .freehand(points):
            return AnnotationGeometryHelper.pointsBoundingRect(points, padding: 0)
        case let .text(origin, content, maxWidth):
            return AnnotationRenderer.measureTextBounds(
                content: content,
                style: style,
                origin: origin,
                maxWidth: maxWidth
            )
        case let .mosaic(shape):
            switch shape {
            case let .rectangle(rect):
                return rect
            case let .brush(points, strokeWidth):
                return AnnotationGeometryHelper.pointsBoundingRect(points, padding: strokeWidth / 2.0)
            }
        case let .stepNumber(center, _):
            let radius = style.sizeTier.stepNumberRadius
            return SelectionRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2.0,
                height: radius * 2.0
            )
        }
    }

    /// 判断逻辑坐标点是否命中该标注（矩形/椭圆命中描边轮廓，箭头/画笔/涂抹命中线段，文字/矩形马赛克/聚光灯命中包围盒，步骤序号命中圆形半径）。
    public func hitTest(at point: ScreenshotPoint, extraTolerance: Double = 0) -> Bool {
        guard point.x.isFinite, point.y.isFinite else { return false }
        let safeExtra = max(0, extraTolerance)
        let tolerance = max(6.0, style.strokeWidth / 2.0 + 5.0 + safeExtra)

        switch geometry {
        case let .rectangle(rect):
            let topLeft = ScreenshotPoint(x: rect.minX, y: rect.minY)
            let topRight = ScreenshotPoint(x: rect.maxX, y: rect.minY)
            let bottomLeft = ScreenshotPoint(x: rect.minX, y: rect.maxY)
            let bottomRight = ScreenshotPoint(x: rect.maxX, y: rect.maxY)
            return AnnotationGeometryHelper.distance(from: point, toSegmentFrom: topLeft, to: topRight) <= tolerance
                || AnnotationGeometryHelper.distance(from: point, toSegmentFrom: topRight, to: bottomRight) <= tolerance
                || AnnotationGeometryHelper.distance(from: point, toSegmentFrom: bottomRight, to: bottomLeft) <= tolerance
                || AnnotationGeometryHelper.distance(from: point, toSegmentFrom: bottomLeft, to: topLeft) <= tolerance

        case let .ellipse(rect):
            let rx = rect.width / 2.0
            let ry = rect.height / 2.0
            let cx = rect.midX
            let cy = rect.midY
            if rx < 1.0 || ry < 1.0 {
                return AnnotationGeometryHelper.distance(
                    from: point,
                    toSegmentFrom: ScreenshotPoint(x: rect.minX, y: rect.minY),
                    to: ScreenshotPoint(x: rect.maxX, y: rect.maxY)
                ) <= tolerance
            }
            let dx = point.x - cx
            let dy = point.y - cy
            let normSquared = (dx * dx) / (rx * rx) + (dy * dy) / (ry * ry)
            if normSquared < 1e-8 {
                return min(rx, ry) <= tolerance
            }
            let grad = hypot(dx / (rx * rx), dy / (ry * ry))
            guard grad > 1e-9 else { return false }
            let approxDistance = abs(normSquared - 1.0) / (2.0 * grad)
            return approxDistance <= tolerance

        case let .arrow(start, end):
            if AnnotationGeometryHelper.distance(from: point, toSegmentFrom: start, to: end) <= tolerance {
                return true
            }
            if let head = AnnotationGeometryHelper.arrowHeadPoints(
                start: start,
                end: end,
                strokeWidth: style.strokeWidth
            ) {
                return AnnotationGeometryHelper.distance(from: point, toSegmentFrom: head.tip, to: head.leftWing) <= tolerance
                    || AnnotationGeometryHelper.distance(from: point, toSegmentFrom: head.tip, to: head.rightWing) <= tolerance
                    || AnnotationGeometryHelper.distance(from: point, toSegmentFrom: head.leftWing, to: head.rightWing) <= tolerance
            }
            return false

        case let .freehand(points):
            return AnnotationGeometryHelper.hitTestPolyline(points, at: point, tolerance: tolerance)

        case .text:
            let box = boundingRect()
            let expanded = SelectionRect(
                x: box.x - 4,
                y: box.y - 4,
                width: box.width + 8,
                height: box.height + 8
            )
            return expanded.contains(point)

        case let .mosaic(shape):
            switch shape {
            case let .rectangle(rect):
                let expanded = SelectionRect(
                    x: rect.x - 4 - safeExtra,
                    y: rect.y - 4 - safeExtra,
                    width: rect.width + 8 + safeExtra * 2,
                    height: rect.height + 8 + safeExtra * 2
                )
                return expanded.contains(point)
            case let .brush(points, strokeWidth):
                let brushTolerance = max(6.0, strokeWidth / 2.0 + 4.0 + safeExtra)
                return AnnotationGeometryHelper.hitTestPolyline(points, at: point, tolerance: brushTolerance)
            }

        case let .stepNumber(center, _):
            let hitRadius = style.sizeTier.stepNumberRadius + 4.0 + safeExtra
            return hypot(point.x - center.x, point.y - center.y) <= hitRadius

        case let .highlight(rect):
            let expanded = SelectionRect(
                x: rect.x - 4 - safeExtra,
                y: rect.y - 4 - safeExtra,
                width: rect.width + 8 + safeExtra * 2,
                height: rect.height + 8 + safeExtra * 2
            )
            return expanded.contains(point)
        }
    }
}

/// 标注矢量几何辅助计算（共享于状态机、命中测试与渲染器）。
public enum AnnotationGeometryHelper: Sendable {
    /// 将不合法（非有限）点坐标收敛为安全坐标。
    public static func sanitize(_ point: ScreenshotPoint) -> ScreenshotPoint {
        ScreenshotPoint(
            x: point.x.isFinite ? point.x : 0,
            y: point.y.isFinite ? point.y : 0
        )
    }

    /// 根据起点、当前点及可选 `Shift` 正方形/正圆锁定与边界约束构造归一化矩形。
    public static func makeShapeRect(
        from anchor: ScreenshotPoint,
        to current: ScreenshotPoint,
        isAspectLocked: Bool,
        clampedTo bounds: SelectionRect?
    ) -> SelectionRect {
        let safeAnchor = sanitize(anchor)
        let safeCurrent = sanitize(current)
        let target: ScreenshotPoint = if let bounds {
            SelectionRect.clampPoint(safeCurrent, to: bounds)
        } else {
            safeCurrent
        }

        guard isAspectLocked else {
            return SelectionRect.normalized(from: safeAnchor, to: target)
        }

        let dx = target.x - safeAnchor.x
        let dy = target.y - safeAnchor.y
        var side = max(abs(dx), abs(dy))

        if let bounds {
            let maxSideX = dx >= 0 ? max(0, bounds.maxX - safeAnchor.x) : max(0, safeAnchor.x - bounds.minX)
            let maxSideY = dy >= 0 ? max(0, bounds.maxY - safeAnchor.y) : max(0, safeAnchor.y - bounds.minY)
            side = min(side, min(maxSideX, maxSideY))
        }

        let endX = dx >= 0 ? safeAnchor.x + side : safeAnchor.x - side
        let endY = dy >= 0 ? safeAnchor.y + side : safeAnchor.y - side
        return SelectionRect.normalized(from: safeAnchor, to: ScreenshotPoint(x: endX, y: endY))
    }

    /// 计算矢量箭头的实心飞镖头部顶点与杆部衔接点。
    public static func arrowHeadPoints(
        start: ScreenshotPoint,
        end: ScreenshotPoint,
        strokeWidth: Double
    ) -> (tip: ScreenshotPoint, leftWing: ScreenshotPoint, notch: ScreenshotPoint, rightWing: ScreenshotPoint)? {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 1.0 else { return nil }

        let ux = dx / length
        let uy = dy / length
        let headLength = min(length * 0.65, max(12.0, strokeWidth * 3.8))
        let headHalfWidth = headLength * 0.48
        let notchDistance = headLength * 0.76

        let baseCenterX = end.x - ux * headLength
        let baseCenterY = end.y - uy * headLength

        let leftWing = ScreenshotPoint(
            x: baseCenterX - uy * headHalfWidth,
            y: baseCenterY + ux * headHalfWidth
        )
        let rightWing = ScreenshotPoint(
            x: baseCenterX + uy * headHalfWidth,
            y: baseCenterY - ux * headHalfWidth
        )
        let notch = ScreenshotPoint(
            x: end.x - ux * notchDistance,
            y: end.y - uy * notchDistance
        )
        return (tip: end, leftWing: leftWing, notch: notch, rightWing: rightWing)
    }

    /// 计算点集的外接矩形并可选向四周外扩内边距。
    public static func pointsBoundingRect(_ points: [ScreenshotPoint], padding: Double) -> SelectionRect {
        guard let first = points.first else {
            return SelectionRect(x: 0, y: 0, width: 0, height: 0)
        }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for pt in points.dropFirst() {
            minX = min(minX, pt.x)
            maxX = max(maxX, pt.x)
            minY = min(minY, pt.y)
            maxY = max(maxY, pt.y)
        }
        let safePadding = padding.isFinite ? max(0, padding) : 0
        return SelectionRect(
            x: minX - safePadding,
            y: minY - safePadding,
            width: (maxX - minX) + safePadding * 2.0,
            height: (maxY - minY) + safePadding * 2.0
        )
    }

    /// 判断逻辑坐标点是否命中折线路径。
    public static func hitTestPolyline(
        _ points: [ScreenshotPoint],
        at point: ScreenshotPoint,
        tolerance: Double
    ) -> Bool {
        guard let first = points.first else { return false }
        if points.count == 1 {
            return hypot(point.x - first.x, point.y - first.y) <= tolerance
        }
        for idx in 0 ..< (points.count - 1) {
            if distance(from: point, toSegmentFrom: points[idx], to: points[idx + 1]) <= tolerance {
                return true
            }
        }
        return false
    }

    /// 计算点到线段的最短欧氏距离。
    public static func distance(
        from point: ScreenshotPoint,
        toSegmentFrom a: ScreenshotPoint,
        to b: ScreenshotPoint
    ) -> Double {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lengthSquared = abx * abx + aby * aby
        guard lengthSquared > 1e-9 else {
            return hypot(point.x - a.x, point.y - a.y)
        }
        let apx = point.x - a.x
        let apy = point.y - a.y
        let t = min(max((apx * abx + apy * aby) / lengthSquared, 0), 1)
        let closestX = a.x + t * abx
        let closestY = a.y + t * aby
        return hypot(point.x - closestX, point.y - closestY)
    }
}
