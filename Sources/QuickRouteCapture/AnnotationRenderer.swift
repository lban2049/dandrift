import CoreGraphics
import CoreImage
import CoreText
import Foundation
import QuickRouteCore

private final class SendableCIContext: @unchecked Sendable {
    let context = CIContext(options: [.cacheIntermediates: false])
}

/// 基于 `CoreImage` + `CoreGraphics` + `CoreText` 的分层标注与 Retina 离屏合成渲染器。
///
/// 该渲染器不依赖 `AppKit` 视图层级，使实时蒙层预览与三出口（分发页/剪贴板/保存本地）导出共享同一套渲染管线，严格遵循：
/// `底图 → 马赛克/高斯模糊 → 高亮聚光灯暗色遮罩（并集镂空） → 前景标注（矩形/椭圆/箭头/画笔/文字/步骤序号）`。
public enum AnnotationRenderer: Sendable {
    private static let minimumTextWrapWidth: Double = 40.0
    private static let unconstrainedTextWidth: Double = 10_000.0
    private static let sharedCIContext = SendableCIContext()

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

    /// 将多条标注按图层优先级（马赛克/模糊 → 高亮聚光灯暗色遮罩 → 前景标注）绘制到 Y-down 逻辑坐标系 `CGContext` 中。
    public static func drawAnnotations(
        _ items: [AnnotationItem],
        in context: CGContext,
        clipRect: SelectionRect? = nil,
        sourceImage: CGImage? = nil,
        sourceBounds: SelectionRect? = nil
    ) {
        guard !items.isEmpty else { return }

        let mosaicItems = items.filter { $0.renderLayer == .mosaic }
        let highlightItems = items.filter { $0.renderLayer == .highlight }
        let foregroundItems = items.filter { $0.renderLayer == .foreground }

        context.saveGState()
        if let clipRect {
            context.clip(to: clipRect.cgRect)
        }

        // 第 1 层：马赛克 / 高斯模糊（对底图区域进行像素级不可逆重绘）
        for item in mosaicItems {
            drawMosaic(item, in: context, sourceImage: sourceImage, sourceBounds: sourceBounds)
        }

        // 第 2 层：高亮聚光灯暗色遮罩（多个高亮框取并集镂空，避免 evenOdd 重叠反相）
        drawHighlightOverlay(highlightItems, in: context, clipRect: clipRect)

        // 第 3 层：前景矢量、文字与步骤序号标注（不被聚光灯暗色遮罩压暗）
        for item in foregroundItems {
            drawAnnotation(item, in: context)
        }

        context.restoreGState()
    }

    /// 绘制单条前景或矢量标注到 Y-down 逻辑坐标 `CGContext`。
    public static func drawAnnotation(
        _ item: AnnotationItem,
        in context: CGContext,
        sourceImage: CGImage? = nil,
        sourceBounds: SelectionRect? = nil
    ) {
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

        case .mosaic:
            drawMosaic(item, in: context, sourceImage: sourceImage, sourceBounds: sourceBounds)

        case let .stepNumber(center, number):
            drawStepNumber(center: center, number: number, style: item.style, in: context)

        case .highlight:
            drawHighlightOverlay([item], in: context, clipRect: nil)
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
        drawAnnotations(
            annotations,
            in: context,
            clipRect: selection,
            sourceImage: croppedImage,
            sourceBounds: selection
        )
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

        let path = CGMutablePath()
        addSmoothFreehandPath(points: points, to: path)
        context.addPath(path)
        context.strokePath()
    }

    private static func addSmoothFreehandPath(points: [ScreenshotPoint], to path: CGMutablePath) {
        guard let first = points.first else { return }
        path.move(to: first.cgPoint)
        if points.count == 2 {
            path.addLine(to: points[1].cgPoint)
            return
        }
        for index in 1 ..< (points.count - 1) {
            let current = points[index]
            let next = points[index + 1]
            let mid = CGPoint(
                x: CGFloat((current.x + next.x) / 2.0),
                y: CGFloat((current.y + next.y) / 2.0)
            )
            path.addQuadCurve(to: mid, control: current.cgPoint)
        }
        if let last = points.last {
            path.addLine(to: last.cgPoint)
        }
    }

    private static func drawMosaic(
        _ item: AnnotationItem,
        in context: CGContext,
        sourceImage: CGImage?,
        sourceBounds: SelectionRect?
    ) {
        guard case let .mosaic(shape) = item.geometry else { return }

        let logicalRect: SelectionRect = switch shape {
        case let .rectangle(rect):
            rect
        case let .brush(points, strokeWidth):
            AnnotationGeometryHelper.pointsBoundingRect(points, padding: strokeWidth / 2.0)
        }
        guard !logicalRect.isEmpty else { return }

        guard let sourceImage,
              let sourceBounds,
              !sourceBounds.isEmpty,
              sourceImage.width > 0,
              sourceImage.height > 0 else {
            // 无底图参考时的安全兜底填充
            context.saveGState()
            if case let .rectangle(rect) = shape {
                context.setFillColor(CGColor(gray: 0.5, alpha: 0.35))
                context.fill(rect.cgRect)
            }
            context.restoreGState()
            return
        }

        let clampedLogical = logicalRect.clamped(to: sourceBounds)
        guard !clampedLogical.isEmpty else { return }

        let scaleX = Double(sourceImage.width) / sourceBounds.width
        let scaleY = Double(sourceImage.height) / sourceBounds.height
        let avgScale = max(1.0, (scaleX + scaleY) / 2.0)

        let rawPxX = Int(((clampedLogical.x - sourceBounds.x) * scaleX).rounded(.down))
        let rawPxY = Int(((clampedLogical.y - sourceBounds.y) * scaleY).rounded(.down))
        let pxX = min(max(0, rawPxX), sourceImage.width - 1)
        let pxY = min(max(0, rawPxY), sourceImage.height - 1)
        let rawPxMaxX = Int(((clampedLogical.maxX - sourceBounds.x) * scaleX).rounded(.up))
        let rawPxMaxY = Int(((clampedLogical.maxY - sourceBounds.y) * scaleY).rounded(.up))
        let pxW = min(max(1, rawPxMaxX - pxX), sourceImage.width - pxX)
        let pxH = min(max(1, rawPxMaxY - pxY), sourceImage.height - pxY)
        let pixelCropRect = CGRect(x: pxX, y: pxY, width: pxW, height: pxH)

        guard let subCG = sourceImage.cropping(to: pixelCropRect),
              let filteredCG = applyMosaicFilter(
                  to: subCG,
                  kind: item.style.mosaicKind,
                  sizeTier: item.style.sizeTier,
                  pixelScale: avgScale
              ) else {
            return
        }

        let targetLogicalRect = CGRect(
            x: sourceBounds.x + Double(pxX) / scaleX,
            y: sourceBounds.y + Double(pxY) / scaleY,
            width: Double(pxW) / scaleX,
            height: Double(pxH) / scaleY
        )

        context.saveGState()
        switch shape {
        case let .rectangle(rect):
            context.clip(to: rect.cgRect)
        case let .brush(points, strokeWidth):
            guard let first = points.first else {
                context.restoreGState()
                return
            }
            if points.count == 1 {
                let r = CGFloat(strokeWidth / 2.0)
                context.addEllipse(in: CGRect(
                    x: CGFloat(first.x) - r,
                    y: CGFloat(first.y) - r,
                    width: r * 2.0,
                    height: r * 2.0
                ))
                context.clip()
            } else {
                let path = CGMutablePath()
                addSmoothFreehandPath(points: points, to: path)
                let stroked = path.copy(
                    strokingWithWidth: CGFloat(max(2.0, strokeWidth)),
                    lineCap: .round,
                    lineJoin: .round,
                    miterLimit: 2.0
                )
                context.addPath(stroked)
                context.clip()
            }
        }

        context.translateBy(x: targetLogicalRect.minX, y: targetLogicalRect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(filteredCG, in: CGRect(origin: .zero, size: targetLogicalRect.size))
        context.restoreGState()
    }

    private static func applyMosaicFilter(
        to subCGImage: CGImage,
        kind: AnnotationMosaicKind,
        sizeTier: AnnotationSizeTier,
        pixelScale: Double
    ) -> CGImage? {
        let ciInput = CIImage(cgImage: subCGImage)
        let extent = ciInput.extent
        guard !extent.isEmpty else { return nil }

        let clampedInput = ciInput.clampedToExtent()
        let filteredOutput: CIImage?

        switch kind {
        case .pixelate:
            let blockPixels = max(4.0, sizeTier.mosaicPixelScale * pixelScale)
            // 先做块内预平滑再像素化，确保细线条/文字在每个马赛克方块内真实均值融合而非单点采样走样
            let preBlurRadius = max(1.5, blockPixels * 0.35)
            let preBlur = CIFilter(name: "CIGaussianBlur")
            preBlur?.setValue(clampedInput, forKey: kCIInputImageKey)
            preBlur?.setValue(preBlurRadius, forKey: kCIInputRadiusKey)
            let smoothedInput = preBlur?.outputImage ?? clampedInput

            let filter = CIFilter(name: "CIPixellate")
            filter?.setValue(smoothedInput, forKey: kCIInputImageKey)
            filter?.setValue(blockPixels, forKey: kCIInputScaleKey)
            filter?.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)
            filteredOutput = filter?.outputImage?.cropped(to: extent)

        case .gaussianBlur:
            let radiusPixels = max(2.0, sizeTier.mosaicBlurRadius * pixelScale)
            let filter = CIFilter(name: "CIGaussianBlur")
            filter?.setValue(clampedInput, forKey: kCIInputImageKey)
            filter?.setValue(radiusPixels, forKey: kCIInputRadiusKey)
            filteredOutput = filter?.outputImage?.cropped(to: extent)
        }

        guard let outputImage = filteredOutput else { return nil }
        let targetColorSpace: CGColorSpace = {
            if let sourceSpace = subCGImage.colorSpace, sourceSpace.model == .rgb {
                return sourceSpace
            }
            return CGColorSpaceCreateDeviceRGB()
        }()
        return sharedCIContext.context.createCGImage(
            outputImage,
            from: extent,
            format: .RGBA8,
            colorSpace: targetColorSpace
        )
    }

    private static func drawHighlightOverlay(
        _ highlightItems: [AnnotationItem],
        in context: CGContext,
        clipRect: SelectionRect?
    ) {
        let validItems: [(rect: SelectionRect, alpha: Double)] = highlightItems.compactMap { item in
            guard case let .highlight(rect) = item.geometry, !rect.isEmpty else { return nil }
            return (rect, item.style.sizeTier.highlightMaskAlpha)
        }
        guard !validItems.isEmpty else { return }

        let maskRect = clipRect?.cgRect ?? context.boundingBoxOfClipPath
        guard !maskRect.isEmpty else { return }

        let effectiveAlpha = validItems.last?.alpha ?? AnnotationSizeTier.medium.highlightMaskAlpha
        let maskColor = CGColor(
            colorSpace: CGColorSpaceCreateDeviceRGB(),
            components: [0, 0, 0, CGFloat(effectiveAlpha)]
        ) ?? CGColor(gray: 0, alpha: CGFloat(effectiveAlpha))

        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(maskColor)
        context.fill(maskRect)

        // 使用 .clear 在透明层上逐一镂空各高亮矩形，确保多框重叠严格取几何并集
        context.setBlendMode(.clear)
        for entry in validItems {
            context.fill(entry.rect.cgRect)
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private static func drawStepNumber(
        center: ScreenshotPoint,
        number: Int,
        style: AnnotationStyle,
        in context: CGContext
    ) {
        let safeCenter = AnnotationGeometryHelper.sanitize(center)
        let radius = CGFloat(style.sizeTier.stepNumberRadius)
        let circleRect = CGRect(
            x: CGFloat(safeCenter.x) - radius,
            y: CGFloat(safeCenter.y) - radius,
            width: radius * 2.0,
            height: radius * 2.0
        )

        context.saveGState()
        context.setFillColor(style.color.cgColor)
        context.fillEllipse(in: circleRect)

        let ringColor: CGColor = if style.color == .white {
            AnnotationRGBA(red: 0.15, green: 0.15, blue: 0.18, alpha: 0.72).cgColor
        } else {
            AnnotationRGBA(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.92).cgColor
        }
        context.setStrokeColor(ringColor)
        context.setLineWidth(1.5)
        context.strokeEllipse(in: circleRect.insetBy(dx: 0.75, dy: 0.75))

        let label = "\(max(1, number))"
        let baseFontSize = style.sizeTier.stepNumberFontSize
        let scaledFontSize: Double = if label.count >= 3 {
            baseFontSize * 0.68
        } else if label.count == 2 {
            baseFontSize * 0.84
        } else {
            baseFontSize
        }
        let font = makeStepNumberCTFont(size: scaledFontSize)
        let textColor: CGColor = (style.color == .white || style.color == .yellow)
            ? AnnotationRGBA(red: 0.11, green: 0.11, blue: 0.12).cgColor
            : AnnotationRGBA(red: 1.0, green: 1.0, blue: 1.0).cgColor

        let attrString = makeAttributedString(content: label, font: font, color: textColor)
        let line = CTLineCreateWithAttributedString(attrString)
        let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

        let textX = CGFloat(safeCenter.x) - glyphBounds.midX
        let textY = CGFloat(safeCenter.y) + glyphBounds.midY

        context.translateBy(x: textX, y: textY)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private static func makeStepNumberCTFont(size: Double) -> CTFont {
        let clampedSize = CGFloat(size.isFinite ? max(8.0, size) : 15.0)
        let baseFont = CTFontCreateUIFontForLanguage(.system, clampedSize, nil)
            ?? CTFontCreateWithName("HelveticaNeue-Bold" as CFString, clampedSize, nil)
        let traits: [CFString: Any] = [kCTFontWeightTrait: 0.4]
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontTraitsAttribute: traits] as CFDictionary)
        return CTFontCreateCopyWithAttributes(baseFont, clampedSize, nil, descriptor)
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
