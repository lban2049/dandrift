import CoreGraphics
import CoreText
import Foundation
import QuickRouteCore

/// 基于 `CoreGraphics` + `CoreText` 的矢量标注与 Retina 离屏合成渲染器。
///
/// 该渲染器不依赖 `AppKit` 视图层级，使实时蒙层预览与三出口（分发页/剪贴板/保存本地）导出共享同一套矢量几何与文本排版管线，保证严格所见即所得。
public enum AnnotationRenderer: Sendable {
    private static let minimumTextWrapWidth: Double = 40.0
    private static let unconstrainedTextWidth: Double = 10_000.0

    /// 测量多行/自动换行文本在 Y-down 逻辑坐标系中的排版包围矩形。
    public static func measureTextBounds(
        content: String,
        style: AnnotationStyle,
        origin: ScreenshotPoint,
        maxWidth: Double?
    ) -> SelectionRect {
        let safeOrigin = AnnotationGeometryHelper.sanitize(origin)
        let constraintWidth = resolvedTextConstraintWidth(maxWidth)
        let font = makeCTFont(size: style.fontSize)

        guard !content.isEmpty else {
            return SelectionRect(
                x: safeOrigin.x,
                y: safeOrigin.y,
                width: 24.0,
                height: ceil(style.fontSize * 1.25)
            )
        }

        let attrString = makeAttributedString(content: content, font: font, color: style.color.cgColor)
        let framesetter = CTFramesetterCreateWithAttributedString(attrString)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: constraintWidth, height: CGFloat.greatestFiniteMagnitude),
            nil
        )

        let measuredWidth = max(24.0, ceil(Double(suggested.width)))
        let measuredHeight = max(ceil(style.fontSize * 1.25), ceil(Double(suggested.height)))
        return SelectionRect(
            x: safeOrigin.x,
            y: safeOrigin.y,
            width: measuredWidth,
            height: measuredHeight
        )
    }

    /// 将多条标注绘制到已配置为 Y-down 显示器本地逻辑坐标系的 `CGContext` 中（同时用于 `NSView(isFlipped: true)` 预览与离屏渲染）。
    public static func drawAnnotations(
        _ items: [AnnotationItem],
        in context: CGContext,
        clipRect: SelectionRect? = nil
    ) {
        guard !items.isEmpty else { return }

        context.saveGState()
        if let clipRect {
            context.clip(to: clipRect.cgRect)
        }
        for item in items {
            drawAnnotation(item, in: context)
        }
        context.restoreGState()
    }

    /// 绘制单条标注到 Y-down 逻辑坐标 `CGContext`。
    public static func drawAnnotation(_ item: AnnotationItem, in context: CGContext) {
        let strokeColor = item.style.color.cgColor
        let lineWidth = CGFloat(item.style.strokeWidth)

        context.saveGState()
        context.setStrokeColor(strokeColor)
        context.setFillColor(strokeColor)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch item.geometry {
        case let .rectangle(rect):
            guard !rect.isEmpty else { break }
            context.stroke(rect.cgRect)

        case let .ellipse(rect):
            guard !rect.isEmpty else { break }
            context.strokeEllipse(in: rect.cgRect)

        case let .arrow(start, end):
            drawArrow(start: start, end: end, strokeWidth: item.style.strokeWidth, in: context)

        case let .freehand(points):
            drawFreehand(points: points, strokeWidth: item.style.strokeWidth, in: context)

        case let .text(origin, content, maxWidth):
            drawText(
                content: content,
                style: item.style,
                origin: origin,
                maxWidth: maxWidth,
                in: context
            )
        }

        context.restoreGState()
    }

    /// 在已裁剪的底图 `CGImage` 上按 Retina 缩放倍率离屏合成全部标注，返回最终 `CGImage`。
    public static func render(
        onto croppedImage: CGImage,
        selection: SelectionRect,
        scaleX: Double,
        scaleY: Double,
        annotations: [AnnotationItem]
    ) throws -> CGImage {
        guard !annotations.isEmpty else {
            return croppedImage
        }

        let pixelW = croppedImage.width
        let pixelH = croppedImage.height
        guard pixelW > 0, pixelH > 0, scaleX > 0, scaleY > 0 else {
            throw AdapterError.encodingError(reason: "标注离屏渲染画布尺寸无效。")
        }

        let rgbColorSpace: CGColorSpace = {
            if let sourceSpace = croppedImage.colorSpace, sourceSpace.model == .rgb {
                return sourceSpace
            }
            return CGColorSpaceCreateDeviceRGB()
        }()

        guard let context = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: rgbColorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw AdapterError.encodingError(reason: "初始化标注离屏合成画布失败。")
        }

        let fullPixelRect = CGRect(x: 0, y: 0, width: pixelW, height: pixelH)
        context.clear(fullPixelRect)
        context.draw(croppedImage, in: fullPixelRect)

        // 将标准 CoreGraphics（左下原点、+y 向上）变换为与选区一致的逻辑坐标系（左上原点、+y 向下）
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(pixelH))
        context.scaleBy(x: CGFloat(scaleX), y: -CGFloat(scaleY))
        context.translateBy(x: -CGFloat(selection.x), y: -CGFloat(selection.y))
        drawAnnotations(annotations, in: context, clipRect: selection)
        context.restoreGState()

        guard let rendered = context.makeImage() else {
            throw AdapterError.encodingError(reason: "生成带标注合成图像失败。")
        }
        return rendered
    }

    // MARK: - Private Drawing Primitives

    private static func drawArrow(
        start: ScreenshotPoint,
        end: ScreenshotPoint,
        strokeWidth: Double,
        in context: CGContext
    ) {
        guard let head = AnnotationGeometryHelper.arrowHeadPoints(
            start: start,
            end: end,
            strokeWidth: strokeWidth
        ) else {
            return
        }

        // 箭杆末端略微收进箭头底边内侧，避免圆头线帽探出箭头尖端
        context.beginPath()
        context.move(to: start.cgPoint)
        context.addLine(to: head.notch.cgPoint)
        context.strokePath()

        context.beginPath()
        context.move(to: head.tip.cgPoint)
        context.addLine(to: head.leftWing.cgPoint)
        context.addLine(to: head.notch.cgPoint)
        context.addLine(to: head.rightWing.cgPoint)
        context.closePath()
        context.fillPath()
    }

    private static func drawFreehand(
        points: [ScreenshotPoint],
        strokeWidth: Double,
        in context: CGContext
    ) {
        guard let first = points.first else { return }

        if points.count == 1 {
            let radius = CGFloat(strokeWidth / 2.0)
            let dotRect = CGRect(
                x: CGFloat(first.x) - radius,
                y: CGFloat(first.y) - radius,
                width: radius * 2.0,
                height: radius * 2.0
            )
            context.fillEllipse(in: dotRect)
            return
        }

        if points.count == 2 {
            context.beginPath()
            context.move(to: first.cgPoint)
            context.addLine(to: points[1].cgPoint)
            context.strokePath()
            return
        }

        context.beginPath()
        context.move(to: first.cgPoint)
        for index in 1 ..< (points.count - 1) {
            let current = points[index]
            let next = points[index + 1]
            let mid = CGPoint(
                x: CGFloat((current.x + next.x) / 2.0),
                y: CGFloat((current.y + next.y) / 2.0)
            )
            context.addQuadCurve(to: mid, control: current.cgPoint)
        }
        if let last = points.last {
            context.addLine(to: last.cgPoint)
        }
        context.strokePath()
    }

    private static func drawText(
        content: String,
        style: AnnotationStyle,
        origin: ScreenshotPoint,
        maxWidth: Double?,
        in context: CGContext
    ) {
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let safeOrigin = AnnotationGeometryHelper.sanitize(origin)
        let constraintWidth = resolvedTextConstraintWidth(maxWidth)
        let font = makeCTFont(size: style.fontSize)
        let attrString = makeAttributedString(content: content, font: font, color: style.color.cgColor)
        let framesetter = CTFramesetterCreateWithAttributedString(attrString)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: constraintWidth, height: CGFloat.greatestFiniteMagnitude),
            nil
        )

        let frameHeight = max(CGFloat(style.fontSize * 1.3), ceil(suggested.height) + 4.0)
        let frameRect = CGRect(x: 0, y: 0, width: constraintWidth, height: frameHeight)
        let path = CGPath(rect: frameRect, transform: nil)
        let ctFrame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)

        guard let lines = CTFrameGetLines(ctFrame) as? [CTLine], !lines.isEmpty else { return }
        var lineOrigins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(ctFrame, CFRange(location: 0, length: 0), &lineOrigins)

        for (line, lineOrigin) in zip(lines, lineOrigins) {
            let baselineX = CGFloat(safeOrigin.x) + lineOrigin.x
            // CoreText CTFrame 原点在左下角 (+y 向上)，转换回当前 Y-down 坐标系的基线 Y
            let baselineY = CGFloat(safeOrigin.y) + (frameHeight - lineOrigin.y)

            context.saveGState()
            context.translateBy(x: baselineX, y: baselineY)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    private static func resolvedTextConstraintWidth(_ maxWidth: Double?) -> CGFloat {
        guard let maxWidth, maxWidth.isFinite else {
            return CGFloat(unconstrainedTextWidth)
        }
        return CGFloat(max(minimumTextWrapWidth, maxWidth))
    }

    private static func makeCTFont(size: Double) -> CTFont {
        let clampedSize = CGFloat(size.isFinite ? max(8.0, size) : 18.0)
        let baseFont = CTFontCreateUIFontForLanguage(.system, clampedSize, nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, clampedSize, nil)
        let traits: [CFString: Any] = [kCTFontWeightTrait: 0.23]
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontTraitsAttribute: traits] as CFDictionary)
        return CTFontCreateCopyWithAttributes(baseFont, clampedSize, nil, descriptor)
    }

    private static func makeAttributedString(
        content: String,
        font: CTFont,
        color: CGColor
    ) -> CFAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        return NSAttributedString(string: content, attributes: attributes) as CFAttributedString
    }
}
