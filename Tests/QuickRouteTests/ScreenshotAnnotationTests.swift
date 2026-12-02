import AppKit
import CoreGraphics
import Foundation
import QuickRouteCapture
import QuickRouteCore
import Testing

@Suite("Screenshot Annotation Engine & Renderer Tests")
struct ScreenshotAnnotationTests {
    // MARK: - Helpers

    private static func makeWhiteRetinaFrame(
        logicalWidth: Double = 200,
        logicalHeight: Double = 150,
        scale: Double = 2.0
    ) throws -> CapturedDisplayFrame {
        let pixelW = Int((logicalWidth * scale).rounded())
        let pixelH = Int((logicalHeight * scale).rounded())
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: pixelW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw AdapterError.encodingError(reason: "Failed to create white test CGContext")
        }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
        guard let image = context.makeImage() else {
            throw AdapterError.encodingError(reason: "Failed to make white test CGImage")
        }
        return CapturedDisplayFrame(
            displayID: 1,
            frameInGlobalScreenSpace: SelectionRect(x: 0, y: 0, width: logicalWidth, height: logicalHeight),
            logicalSize: ScreenshotSize(width: logicalWidth, height: logicalHeight),
            backingScaleFactor: scale,
            image: image
        )
    }

    private static func pixelRGBA(of image: CGImage, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw AdapterError.encodingError(reason: "Failed to allocate 1x1 RGBA sampling CGContext")
        }
        if let singlePixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) {
            context.draw(singlePixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (pixel[0], pixel[1], pixel[2], pixel[3])
    }

    private static func hasNonWhitePixel(
        in image: CGImage,
        region: CGRect
    ) throws -> Bool {
        let clampedX = max(0, Int(region.minX.rounded(.down)))
        let clampedY = max(0, Int(region.minY.rounded(.down)))
        let maxX = min(image.width, Int(region.maxX.rounded(.up)))
        let maxY = min(image.height, Int(region.maxY.rounded(.up)))
        guard maxX > clampedX, maxY > clampedY else { return false }

        let w = maxX - clampedX
        let h = maxY - clampedY
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        guard let context = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let subImage = image.cropping(to: CGRect(x: clampedX, y: clampedY, width: w, height: h)) else {
            throw AdapterError.encodingError(reason: "Failed to crop pixel check region")
        }
        context.draw(subImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        for index in stride(from: 0, to: bytes.count, by: 4) {
            let r = bytes[index]
            let g = bytes[index + 1]
            let b = bytes[index + 2]
            if r < 230 || g < 230 || b < 230 {
                return true
            }
        }
        return false
    }

    // MARK: - Tests

    @Test("TC-CAP-12: Draws all 5 annotation tools, enforces Shift square/circle lock, filters tiny inputs, and remembers session style")
    func drawsFiveToolsAspectLockAndStyleMemory() {
        var canvas = AnnotationCanvasState()
        #expect(canvas.activeTool == nil)
        #expect(canvas.currentStyle == .default)
        #expect(canvas.items.isEmpty)

        // 1. Toggle tool on/off and remember style across tool switches
        canvas.toggleTool(.rectangle)
        #expect(canvas.activeTool == .rectangle)
        canvas.setColor(.blue)
        canvas.setSizeTier(.large)
        #expect(canvas.currentStyle == AnnotationStyle(color: .blue, sizeTier: .large))

        // Tiny accidental rectangle click (< minimumShapeSize) should not add item
        canvas.beginDrawing(at: ScreenshotPoint(x: 20, y: 20))
        canvas.updateDrawing(to: ScreenshotPoint(x: 21, y: 22))
        #expect(canvas.finishDrawing() == nil)
        #expect(canvas.items.isEmpty)

        // Reverse drag rectangle with Shift aspect lock produces exact square
        canvas.beginDrawing(at: ScreenshotPoint(x: 150, y: 120), isAspectLocked: true)
        canvas.updateDrawing(to: ScreenshotPoint(x: 90, y: 80), isAspectLocked: true)
        #expect(canvas.renderableItems.count == 1)
        let rectItem = canvas.finishDrawing()
        #expect(rectItem != nil)
        #expect(rectItem?.style == AnnotationStyle(color: .blue, sizeTier: .large))
        if case let .rectangle(rect) = rectItem?.geometry {
            #expect(rect.width == 60)
            #expect(rect.height == 60)
            #expect(rect == SelectionRect(x: 90, y: 60, width: 60, height: 60))
        } else {
            Issue.record("Expected rectangle geometry")
        }

        // 2. Switch to ellipse; style remains remembered (blue + large); Shift toggles mid-drag
        canvas.selectTool(.ellipse)
        #expect(canvas.currentStyle == AnnotationStyle(color: .blue, sizeTier: .large))
        canvas.beginDrawing(at: ScreenshotPoint(x: 50, y: 50), isAspectLocked: false)
        canvas.updateDrawing(to: ScreenshotPoint(x: 130, y: 90), isAspectLocked: false)
        canvas.setAspectLocked(true)
        let ellipseItem = canvas.finishDrawing()
        if case let .ellipse(ellipseRect) = ellipseItem?.geometry {
            #expect(ellipseRect == SelectionRect(x: 50, y: 50, width: 80, height: 80))
        } else {
            Issue.record("Expected ellipse geometry")
        }

        // 3. Arrow tool filters ultra-short click and commits valid vector arrow
        canvas.selectTool(.arrow)
        canvas.setColor(.green)
        canvas.setSizeTier(.medium)
        canvas.beginDrawing(at: ScreenshotPoint(x: 10, y: 10))
        canvas.updateDrawing(to: ScreenshotPoint(x: 11, y: 11))
        #expect(canvas.finishDrawing() == nil)

        canvas.beginDrawing(at: ScreenshotPoint(x: 20, y: 30))
        canvas.updateDrawing(to: ScreenshotPoint(x: 120, y: 80))
        let arrowItem = canvas.finishDrawing()
        #expect(arrowItem?.geometry == .arrow(
            start: ScreenshotPoint(x: 20, y: 30),
            end: ScreenshotPoint(x: 120, y: 80)
        ))

        // 4. Pen tool deduplicates duplicate/micro points cleanly
        canvas.selectTool(.pen)
        canvas.setColor(.orange)
        canvas.beginDrawing(at: ScreenshotPoint(x: 10, y: 10))
        canvas.updateDrawing(to: ScreenshotPoint(x: 10.3, y: 10.2)) // filtered micro-step
        canvas.updateDrawing(to: ScreenshotPoint(x: 30, y: 25))
        canvas.updateDrawing(to: ScreenshotPoint(x: 60, y: 40))
        let penItem = canvas.finishDrawing()
        if case let .freehand(points) = penItem?.geometry {
            #expect(points.count == 3)
            #expect(points.first == ScreenshotPoint(x: 10, y: 10))
            #expect(points.last == ScreenshotPoint(x: 60, y: 40))
        } else {
            Issue.record("Expected freehand geometry")
        }

        // 5. Text tool ignores whitespace-only text and commits multiline text
        canvas.selectTool(.text)
        #expect(canvas.commitTextAnnotation(
            origin: ScreenshotPoint(x: 20, y: 20),
            content: "   \n  ",
            maxWidth: 120
        ) == nil)
        let textItem = canvas.commitTextAnnotation(
            origin: ScreenshotPoint(x: 20, y: 20),
            content: "Line 1\nLine 2",
            maxWidth: 140
        )
        #expect(textItem != nil)
        #expect(canvas.items.count == 5)

        // Toggling active tool off returns to pointer mode while resetting for new selection keeps style
        canvas.toggleTool(.text)
        #expect(canvas.activeTool == nil)
        canvas.resetForNewSelection()
        #expect(canvas.items.isEmpty)
        #expect(canvas.currentStyle == AnnotationStyle(color: .orange, sizeTier: .medium))
    }

    @Test("TC-CAP-13: Hit-testing matches stroke borders/topmost z-order, supports drag-moving and deleting selected annotation")
    func hitTestingMovingAndDeleting() {
        var canvas = AnnotationCanvasState()
        canvas.setColor(.red)
        canvas.setSizeTier(.medium)

        // Add large rectangle (20, 20, 140, 100)
        canvas.selectTool(.rectangle)
        canvas.beginDrawing(at: ScreenshotPoint(x: 20, y: 20))
        canvas.updateDrawing(to: ScreenshotPoint(x: 160, y: 120))
        let rectItem = canvas.finishDrawing()!

        // Add arrow overlapping near top-right corner of rectangle (140, 20) -> (180, 60)
        canvas.selectTool(.arrow)
        canvas.beginDrawing(at: ScreenshotPoint(x: 140, y: 20))
        canvas.updateDrawing(to: ScreenshotPoint(x: 180, y: 60))
        let arrowItem = canvas.finishDrawing()!

        // Add text inside rectangle interior
        let textItem = canvas.commitTextAnnotation(
            origin: ScreenshotPoint(x: 50, y: 55),
            content: "Focus",
            maxWidth: 100
        )!

        canvas.selectTool(nil)

        // Empty interior inside hollow rectangle misses rectangle and hits nil
        #expect(canvas.hitTest(at: ScreenshotPoint(x: 90, y: 100)) == nil)

        // Top border of rectangle hits rectangle
        #expect(canvas.hitTest(at: ScreenshotPoint(x: 80, y: 20))?.id == rectItem.id)

        // Overlap at (160, 40) hits topmost arrow instead of rectangle right edge
        #expect(canvas.hitTest(at: ScreenshotPoint(x: 160, y: 40))?.id == arrowItem.id)

        // Text interior hits text item
        #expect(canvas.hitTest(at: ScreenshotPoint(x: 62, y: 64))?.id == textItem.id)

        // Select and move rectangle without real movement -> does not pollute undo stack
        let undoCountBeforeNoOp = canvas.canUndo
        #expect(undoCountBeforeNoOp == true)
        #expect(canvas.selectAnnotation(at: ScreenshotPoint(x: 80, y: 20))?.id == rectItem.id)
        #expect(canvas.beginMoveSelectedAnnotation(at: ScreenshotPoint(x: 80, y: 20)) == true)
        canvas.updateMoveSelectedAnnotation(to: ScreenshotPoint(x: 80, y: 20))
        #expect(canvas.endMoveSelectedAnnotation() == false)

        // Move rectangle by (+25, +15) -> updates coordinates and pushes 1 undo step
        #expect(canvas.beginMoveSelectedAnnotation(at: ScreenshotPoint(x: 80, y: 20)) == true)
        canvas.updateMoveSelectedAnnotation(to: ScreenshotPoint(x: 105, y: 35))
        #expect(canvas.endMoveSelectedAnnotation() == true)
        let movedRect = canvas.items.first(where: { $0.id == rectItem.id })
        #expect(movedRect?.geometry == .rectangle(SelectionRect(x: 45, y: 35, width: 140, height: 100)))

        // Delete selected rectangle
        #expect(canvas.deleteSelectedAnnotation() == true)
        #expect(canvas.selectedAnnotationID == nil)
        #expect(canvas.items.contains(where: { $0.id == rectItem.id }) == false)
        #expect(canvas.items.count == 2)

        // Deleting when nothing selected returns false
        #expect(canvas.deleteSelectedAnnotation() == false)
    }

    @Test("TC-CAP-14: Undo/Redo stack handles draw, move, style edit, delete, and branch clearing cleanly")
    func undoRedoStackAndStyleEditing() {
        var canvas = AnnotationCanvasState()
        #expect(canvas.canUndo == false)
        #expect(canvas.canRedo == false)
        #expect(canvas.undo() == false)
        #expect(canvas.redo() == false)

        // Step 1: Draw rectangle
        canvas.selectTool(.rectangle)
        canvas.beginDrawing(at: ScreenshotPoint(x: 10, y: 10))
        canvas.updateDrawing(to: ScreenshotPoint(x: 90, y: 70))
        let rect = canvas.finishDrawing()!

        // Step 2: Draw ellipse
        canvas.selectTool(.ellipse)
        canvas.beginDrawing(at: ScreenshotPoint(x: 100, y: 20))
        canvas.updateDrawing(to: ScreenshotPoint(x: 160, y: 80))
        let ellipse = canvas.finishDrawing()!

        // Step 3: Move ellipse
        canvas.selectAnnotation(id: ellipse.id)
        #expect(canvas.beginMoveSelectedAnnotation(at: ScreenshotPoint(x: 130, y: 20)) == true)
        canvas.updateMoveSelectedAnnotation(to: ScreenshotPoint(x: 140, y: 35))
        #expect(canvas.endMoveSelectedAnnotation() == true)

        // Step 4: Change style of selected ellipse -> creates undo step
        canvas.setColor(.yellow, applyToSelected: true)
        #expect(canvas.selectedAnnotation?.style.color == .yellow)

        // Step 5: Delete ellipse
        #expect(canvas.deleteSelectedAnnotation() == true)
        #expect(canvas.items.count == 1)

        // Undo 5 -> ellipse restored (yellow, moved)
        #expect(canvas.undo() == true)
        #expect(canvas.items.count == 2)
        #expect(canvas.items[1].style.color == .yellow)

        // Undo 4 -> ellipse color restored to red
        #expect(canvas.undo() == true)
        #expect(canvas.items[1].style.color == .red)

        // Undo 3 -> ellipse position restored
        #expect(canvas.undo() == true)
        #expect(canvas.items[1].geometry == .ellipse(SelectionRect(x: 100, y: 20, width: 60, height: 60)))

        // Undo 2 -> only rectangle remains
        #expect(canvas.undo() == true)
        #expect(canvas.items.map(\.id) == [rect.id])

        // Undo 1 -> empty canvas
        #expect(canvas.undo() == true)
        #expect(canvas.items.isEmpty)
        #expect(canvas.canUndo == false)
        #expect(canvas.canRedo == true)

        // Redo back two steps
        #expect(canvas.redo() == true)
        #expect(canvas.redo() == true)
        #expect(canvas.items.count == 2)
        #expect(canvas.canRedo == true)

        // New edit on undo branch clears redo stack
        canvas.selectTool(.arrow)
        canvas.beginDrawing(at: ScreenshotPoint(x: 10, y: 100))
        canvas.updateDrawing(to: ScreenshotPoint(x: 80, y: 120))
        _ = canvas.finishDrawing()
        #expect(canvas.canRedo == false)
        #expect(canvas.redo() == false)
    }

    @Test("TC-CAP-15: AnnotationRenderer composites all 5 annotation types onto Retina pixels aligned with adjusted selection")
    func offscreenRetinaPixelRenderingAndSelectionAlignment() throws {
        let frame = try Self.makeWhiteRetinaFrame(logicalWidth: 200, logicalHeight: 150, scale: 2.0)

        let annotations: [AnnotationItem] = [
            // Red rectangle at (20, 20, 60, 40) -> top edge in pixels at y = 40 (cropped from y=10 => local y=20px)
            AnnotationItem(
                style: AnnotationStyle(color: .red, sizeTier: .large),
                geometry: .rectangle(SelectionRect(x: 20, y: 20, width: 60, height: 40))
            ),
            // Blue ellipse at (100, 20, 50, 40)
            AnnotationItem(
                style: AnnotationStyle(color: .blue, sizeTier: .medium),
                geometry: .ellipse(SelectionRect(x: 100, y: 20, width: 50, height: 40))
            ),
            // Green arrow from (20, 90) to (80, 90)
            AnnotationItem(
                style: AnnotationStyle(color: .green, sizeTier: .medium),
                geometry: .arrow(start: ScreenshotPoint(x: 20, y: 90), end: ScreenshotPoint(x: 80, y: 90))
            ),
            // Orange freehand stroke from (20, 120) to (80, 125)
            AnnotationItem(
                style: AnnotationStyle(color: .orange, sizeTier: .medium),
                geometry: .freehand(points: [
                    ScreenshotPoint(x: 20, y: 120),
                    ScreenshotPoint(x: 50, y: 130),
                    ScreenshotPoint(x: 80, y: 125)
                ])
            ),
            // Black multiline text at (100, 80)
            AnnotationItem(
                style: AnnotationStyle(color: .black, sizeTier: .medium),
                geometry: .text(origin: ScreenshotPoint(x: 100, y: 80), content: "Hi\nDandrift", maxWidth: 80)
            )
        ]

        // Selection starts at (10, 10) with size (170, 130) -> 340x260 pixels at 2x
        let selection = SelectionRect(x: 10, y: 10, width: 170, height: 130)
        let service = ScreenshotExportService(clipboardService: MockClipboardService())
        let rendered = try service.cropImage(
            from: frame,
            selection: selection,
            annotations: annotations,
            shadowStyle: nil
        )
        #expect(rendered.width == 340)
        #expect(rendered.height == 260)

        // Verify red rectangle top border at logical (50, 20) -> relative to selection (40, 10) -> pixel (80, 20)
        let rectStrokePixel = try Self.pixelRGBA(of: rendered, x: 80, y: 20)
        #expect(rectStrokePixel.r > 220 && rectStrokePixel.g < 90 && rectStrokePixel.b < 90)

        // Verify rectangle interior at logical (50, 40) -> pixel (80, 60) remains pure white
        let rectInteriorPixel = try Self.pixelRGBA(of: rendered, x: 80, y: 60)
        #expect(rectInteriorPixel.r == 255 && rectInteriorPixel.g == 255 && rectInteriorPixel.b == 255)

        // Verify blue ellipse top apex at logical (125, 20) -> relative (115, 10) -> pixel (230, 20)
        let ellipsePixel = try Self.pixelRGBA(of: rendered, x: 230, y: 20)
        #expect(ellipsePixel.b > 220 && ellipsePixel.r < 60)

        // Verify green arrow shaft at logical (50, 90) -> relative (40, 80) -> pixel (80, 160)
        let arrowPixel = try Self.pixelRGBA(of: rendered, x: 80, y: 160)
        #expect(arrowPixel.g > 170 && arrowPixel.r < 90)

        // Verify orange freehand stroke near midpoint logical (50, 127) -> relative (40, 117) -> pixel region around (80, 234)
        #expect(try Self.hasNonWhitePixel(in: rendered, region: CGRect(x: 70, y: 220, width: 24, height: 24)))

        // Verify black text produces non-white glyph pixels inside logical (100..175, 80..130) -> relative (90..165, 70..120) -> px (180..330, 140..240)
        #expect(try Self.hasNonWhitePixel(in: rendered, region: CGRect(x: 180, y: 140, width: 150, height: 100)))

        // Verify resizing selection rightwards (selection origin moves to x=30, y=10, width=150, height=130)
        // shifts the red rectangle edge cleanly relative to the new crop without drifting from image coords
        let tightenedSelection = SelectionRect(x: 30, y: 10, width: 150, height: 130)
        let tightenedImage = try service.cropImage(
            from: frame,
            selection: tightenedSelection,
            annotations: annotations
        )
        #expect(tightenedImage.width == 300)
        // Logical x=50 is now relative x=20 -> pixel x=40, y=20
        let shiftedRectPixel = try Self.pixelRGBA(of: tightenedImage, x: 40, y: 20)
        #expect(shiftedRectPixel.r > 220 && shiftedRectPixel.g < 90)
    }

    @Test("TC-CAP-17: CoreText measurement grows with font size tiers and multiline wrapping and guards invalid points")
    func textMeasurementAndInvalidGeometryGuards() {
        let smallBounds = AnnotationRenderer.measureTextBounds(
            content: "Hello World",
            style: AnnotationStyle(color: .black, sizeTier: .small),
            origin: ScreenshotPoint(x: 10, y: 10),
            maxWidth: 200
        )
        let largeBounds = AnnotationRenderer.measureTextBounds(
            content: "Hello World",
            style: AnnotationStyle(color: .black, sizeTier: .large),
            origin: ScreenshotPoint(x: 10, y: 10),
            maxWidth: 200
        )
        #expect(largeBounds.height > smallBounds.height)

        let narrowWrapped = AnnotationRenderer.measureTextBounds(
            content: "This is a long line that should wrap onto multiple lines",
            style: AnnotationStyle(color: .black, sizeTier: .medium),
            origin: ScreenshotPoint(x: 10, y: 10),
            maxWidth: 80
        )
        let wideSingleLine = AnnotationRenderer.measureTextBounds(
            content: "This is a long line that should wrap onto multiple lines",
            style: AnnotationStyle(color: .black, sizeTier: .medium),
            origin: ScreenshotPoint(x: 10, y: 10),
            maxWidth: 600
        )
        #expect(narrowWrapped.height > wideSingleLine.height)

        // NaN point protection does not crash
        var canvas = AnnotationCanvasState()
        canvas.selectTool(.pen)
        canvas.beginDrawing(at: ScreenshotPoint(x: .nan, y: 10))
        canvas.updateDrawing(to: ScreenshotPoint(x: 20, y: .infinity))
        _ = canvas.finishDrawing()
    }

    // MARK: - Helpers for Mosaic / Step Number / Highlight Tests

    /// Creates a high-contrast 2x Retina test frame with black/white vertical stripes in a sensitive band,
    /// a solid cyan quadrant, and a pure white reference band.
    private static func makeHighContrastRetinaFrame(
        logicalWidth: Double = 240,
        logicalHeight: Double = 180,
        scale: Double = 2.0
    ) throws -> CapturedDisplayFrame {
        let pixelW = Int((logicalWidth * scale).rounded())
        let pixelH = Int((logicalHeight * scale).rounded())
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: pixelW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw AdapterError.encodingError(reason: "Failed to create high-contrast test CGContext")
        }

        // Fill base white
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))

        // Top-left sensitive region in Y-down logical (20..100, 20..80) -> CGContext Y-up: y in [(180-80)*2, (180-20)*2] = [200, 320]
        // Paint alternating 4px black and white vertical bars simulating text/secrets
        let barY = Int((logicalHeight - 80) * scale)
        let barH = Int(60 * scale)
        for x in stride(from: Int(20 * scale), to: Int(100 * scale), by: 8) {
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: x, y: barY, width: 4, height: barH))
        }

        // Top-right colored reference region in Y-down logical (140..220, 20..80) -> vibrant blue-green
        context.setFillColor(red: 0.2, green: 0.7, blue: 0.9, alpha: 1)
        context.fill(CGRect(
            x: Int(140 * scale),
            y: Int((logicalHeight - 80) * scale),
            width: Int(80 * scale),
            height: Int(60 * scale)
        ))

        guard let image = context.makeImage() else {
            throw AdapterError.encodingError(reason: "Failed to create high-contrast CGImage")
        }
        return CapturedDisplayFrame(
            displayID: 1,
            frameInGlobalScreenSpace: SelectionRect(x: 0, y: 0, width: logicalWidth, height: logicalHeight),
            logicalSize: ScreenshotSize(width: logicalWidth, height: logicalHeight),
            backingScaleFactor: scale,
            image: image
        )
    }

    private static func readRGBABytes(
        of image: CGImage,
        region: CGRect
    ) throws -> [UInt8] {
        let clampedX = max(0, Int(region.minX.rounded(.down)))
        let clampedY = max(0, Int(region.minY.rounded(.down)))
        let maxX = min(image.width, Int(region.maxX.rounded(.up)))
        let maxY = min(image.height, Int(region.maxY.rounded(.up)))
        guard maxX > clampedX, maxY > clampedY else { return [] }

        let w = maxX - clampedX
        let h = maxY - clampedY
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        guard let context = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let subImage = image.cropping(to: CGRect(x: clampedX, y: clampedY, width: w, height: h)) else {
            throw AdapterError.encodingError(reason: "Failed to read RGBA region")
        }
        context.draw(subImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        return bytes
    }

    private static func averageLuminance(of image: CGImage, region: CGRect) throws -> Double {
        let bytes = try readRGBABytes(of: image, region: region)
        guard !bytes.isEmpty else { return 0 }
        var total = 0.0
        let count = bytes.count / 4
        for idx in stride(from: 0, to: bytes.count, by: 4) {
            let r = Double(bytes[idx])
            let g = Double(bytes[idx + 1])
            let b = Double(bytes[idx + 2])
            total += (0.299 * r + 0.587 * g + 0.114 * b)
        }
        return total / Double(count)
    }

    @Test("TC-CAP-18: Mosaic state machine supports box/brush modes, style switching, layered hit-testing, and undo/redo")
    func mosaicStateMachineAndLayeredHitTesting() {
        var canvas = AnnotationCanvasState()
        canvas.selectTool(.mosaic)
        canvas.setMosaicKind(.pixelate)
        canvas.setMosaicDrawMode(.rectangle)
        canvas.setSizeTier(.small)

        // Tiny accidental click filtered out
        canvas.beginDrawing(at: ScreenshotPoint(x: 20, y: 20))
        canvas.updateDrawing(to: ScreenshotPoint(x: 21, y: 21))
        #expect(canvas.finishDrawing() == nil)

        // Box mosaic with Shift aspect lock
        canvas.beginDrawing(at: ScreenshotPoint(x: 20, y: 20), isAspectLocked: true)
        canvas.updateDrawing(to: ScreenshotPoint(x: 80, y: 60), isAspectLocked: true)
        let boxMosaic = canvas.finishDrawing()
        #expect(boxMosaic != nil)
        #expect(boxMosaic?.tool == .mosaic)
        #expect(boxMosaic?.style.mosaicKind == .pixelate)
        if case let .mosaic(.rectangle(rect)) = boxMosaic?.geometry {
            #expect(rect == SelectionRect(x: 20, y: 20, width: 60, height: 60))
        } else {
            Issue.record("Expected rectangle mosaic geometry")
        }

        // Switch selected mosaic from pixelate -> gaussianBlur & intensity small -> large (produces undo step)
        canvas.setMosaicKind(.gaussianBlur, applyToSelected: true)
        canvas.setSizeTier(.large, applyToSelected: true)
        #expect(canvas.selectedAnnotation?.style.mosaicKind == .gaussianBlur)
        #expect(canvas.selectedAnnotation?.style.sizeTier == .large)

        // Draw brush mosaic
        canvas.setMosaicDrawMode(.brush)
        canvas.beginDrawing(at: ScreenshotPoint(x: 110, y: 40))
        canvas.updateDrawing(to: ScreenshotPoint(x: 110.2, y: 40.3)) // micro-step filtered
        canvas.updateDrawing(to: ScreenshotPoint(x: 140, y: 55))
        canvas.updateDrawing(to: ScreenshotPoint(x: 170, y: 70))
        let brushMosaic = canvas.finishDrawing()
        if case let .mosaic(.brush(points, strokeWidth)) = brushMosaic?.geometry {
            #expect(points.count == 3)
            #expect(strokeWidth == AnnotationSizeTier.large.mosaicBrushWidth)
        } else {
            Issue.record("Expected brush mosaic geometry")
        }

        // Add highlight behind/covering (10, 10, 180, 140) and foreground stepNumber inside (50, 50)
        canvas.selectTool(.highlight)
        canvas.beginDrawing(at: ScreenshotPoint(x: 10, y: 10))
        canvas.updateDrawing(to: ScreenshotPoint(x: 190, y: 150))
        let highlightItem = canvas.finishDrawing()!

        canvas.selectTool(.stepNumber)
        canvas.beginDrawing(at: ScreenshotPoint(x: 50, y: 50))
        let stepItem = canvas.finishDrawing()!

        canvas.selectTool(nil)

        // Layered hit priority: foreground stepNumber > mosaic > highlight
        #expect(canvas.hitTest(at: ScreenshotPoint(x: 50, y: 50))?.id == stepItem.id)
        #expect(canvas.hitTest(at: ScreenshotPoint(x: 30, y: 30))?.id == boxMosaic?.id)
        #expect(canvas.hitTest(at: ScreenshotPoint(x: 100, y: 120))?.id == highlightItem.id)

        // Undo removes stepNumber; redo restores it
        #expect(canvas.undo() == true)
        #expect(canvas.items.contains(where: { $0.id == stepItem.id }) == false)
        #expect(canvas.redo() == true)
        #expect(canvas.items.contains(where: { $0.id == stepItem.id }) == true)
    }

    @Test("TC-CAP-19: CoreImage mosaic pixelation & Gaussian blur irreversibly alter exported PNG pixels while keeping non-masked area intact")
    func coreImageMosaicAndBlurIrreversiblyAlterPixels() throws {
        let frame = try Self.makeHighContrastRetinaFrame(logicalWidth: 240, logicalHeight: 180, scale: 2.0)
        let selection = SelectionRect(x: 0, y: 0, width: 240, height: 180)
        let service = ScreenshotExportService(clipboardService: MockClipboardService())

        let rawCropped = try service.cropImage(from: frame, selection: selection, annotations: [])
        let sensitivePixelRect = CGRect(x: 40, y: 40, width: 160, height: 120) // logical (20..100, 20..80) * 2
        let untouchedPixelRect = CGRect(x: 280, y: 40, width: 160, height: 120) // logical (140..220, 20..80) * 2

        let rawSensitiveBytes = try Self.readRGBABytes(of: rawCropped, region: sensitivePixelRect)
        let rawUntouchedBytes = try Self.readRGBABytes(of: rawCropped, region: untouchedPixelRect)

        // Verify raw sensitive area actually contains stark pure-black (0) and pure-white (255) pixels
        #expect(rawSensitiveBytes.contains(0))
        #expect(rawSensitiveBytes.contains(255))

        // 1. Pixelate box mosaic encoded to PNG & decoded back
        let pixelateItem = AnnotationItem(
            style: AnnotationStyle(color: .red, sizeTier: .medium, mosaicKind: .pixelate, mosaicDrawMode: .rectangle),
            geometry: .mosaic(.rectangle(SelectionRect(x: 20, y: 20, width: 80, height: 60)))
        )
        let pixelatedImage = try service.cropImage(from: frame, selection: selection, annotations: [pixelateItem])
        let pixelatedPNG = try service.encodePNG(image: pixelatedImage)
        let decodedPixelated = try #require(NSBitmapImageRep(data: pixelatedPNG)?.cgImage)

        let pixelatedBytes = try Self.readRGBABytes(of: decodedPixelated, region: sensitivePixelRect)
        let pixelatedUntouchedBytes = try Self.readRGBABytes(of: decodedPixelated, region: untouchedPixelRect)
        #expect(pixelatedBytes != rawSensitiveBytes)
        #expect(pixelatedUntouchedBytes == rawUntouchedBytes)
        // High-contrast 4px stripes averaged into larger mosaic blocks -> no pure black 0 stripes remaining
        let pureBlackCountAfterPixelate = stride(from: 0, to: pixelatedBytes.count, by: 4).filter { pixelatedBytes[$0] < 10 }.count
        let pureBlackCountRaw = stride(from: 0, to: rawSensitiveBytes.count, by: 4).filter { rawSensitiveBytes[$0] < 10 }.count
        #expect(pureBlackCountAfterPixelate < pureBlackCountRaw / 2)

        // 2. Gaussian blur small vs large produces distinct pixel output from both raw and pixelate
        let blurSmallItem = AnnotationItem(
            style: AnnotationStyle(color: .red, sizeTier: .small, mosaicKind: .gaussianBlur, mosaicDrawMode: .rectangle),
            geometry: .mosaic(.rectangle(SelectionRect(x: 20, y: 20, width: 80, height: 60)))
        )
        let blurLargeItem = AnnotationItem(
            style: AnnotationStyle(color: .red, sizeTier: .large, mosaicKind: .gaussianBlur, mosaicDrawMode: .rectangle),
            geometry: .mosaic(.rectangle(SelectionRect(x: 20, y: 20, width: 80, height: 60)))
        )
        let blurSmallImage = try service.cropImage(from: frame, selection: selection, annotations: [blurSmallItem])
        let blurLargeImage = try service.cropImage(from: frame, selection: selection, annotations: [blurLargeItem])
        let blurSmallBytes = try Self.readRGBABytes(of: blurSmallImage, region: sensitivePixelRect)
        let blurLargeBytes = try Self.readRGBABytes(of: blurLargeImage, region: sensitivePixelRect)
        #expect(blurSmallBytes != rawSensitiveBytes)
        #expect(blurLargeBytes != rawSensitiveBytes)
        #expect(blurSmallBytes != pixelatedBytes)
        #expect(blurLargeBytes != blurSmallBytes)

        // 3. Brush mosaic mode alters covered stripe pixels while leaving untouched region unchanged
        let brushItem = AnnotationItem(
            style: AnnotationStyle(color: .red, sizeTier: .medium, mosaicKind: .pixelate, mosaicDrawMode: .brush),
            geometry: .mosaic(.brush(
                points: [ScreenshotPoint(x: 30, y: 50), ScreenshotPoint(x: 90, y: 50)],
                strokeWidth: AnnotationSizeTier.medium.mosaicBrushWidth
            ))
        )
        let brushImage = try service.cropImage(from: frame, selection: selection, annotations: [brushItem])
        let brushBytes = try Self.readRGBABytes(of: brushImage, region: sensitivePixelRect)
        let brushUntouched = try Self.readRGBABytes(of: brushImage, region: untouchedPixelRect)
        #expect(brushBytes != rawSensitiveBytes)
        #expect(brushUntouched == rawUntouchedBytes)
    }

    @Test("TC-CAP-20: Step number auto-increments via max+1 across undo/redo/delete, supports drag-move, and renders sized badges")
    func stepNumberSequencingUndoDeleteAndRendering() throws {
        var canvas = AnnotationCanvasState()
        #expect(canvas.nextStepNumber == 1)
        canvas.selectTool(.stepNumber)
        canvas.setColor(.blue)
        canvas.setSizeTier(.small)

        // Place 1, 2, 3 (including slight drag adjustment on placement -> 1 undo step)
        canvas.beginDrawing(at: ScreenshotPoint(x: 30, y: 30))
        canvas.updateDrawing(to: ScreenshotPoint(x: 35, y: 32))
        let step1 = canvas.finishDrawing()!
        #expect(step1.geometry == .stepNumber(center: ScreenshotPoint(x: 35, y: 32), number: 1))
        #expect(canvas.nextStepNumber == 2)

        canvas.beginDrawing(at: ScreenshotPoint(x: 80, y: 30))
        let step2 = canvas.finishDrawing()!
        #expect(step2.geometry == .stepNumber(center: ScreenshotPoint(x: 80, y: 30), number: 2))
        #expect(canvas.nextStepNumber == 3)

        canvas.beginDrawing(at: ScreenshotPoint(x: 130, y: 30))
        let step3 = canvas.finishDrawing()!
        #expect(step3.geometry == .stepNumber(center: ScreenshotPoint(x: 130, y: 30), number: 3))
        #expect(canvas.nextStepNumber == 4)

        // Undo 3 -> nextStepNumber reverts to 3; placing again yields 3; Redo restores after undo
        #expect(canvas.undo() == true)
        #expect(canvas.nextStepNumber == 3)
        #expect(canvas.redo() == true)
        #expect(canvas.nextStepNumber == 4)

        // Delete middle step 2 (remaining: 1, 3) -> nextStepNumber is max+1 = 4 (prevents duplicate 3)
        canvas.selectAnnotation(id: step2.id)
        #expect(canvas.deleteSelectedAnnotation() == true)
        #expect(canvas.nextStepNumber == 4)

        // Undo delete restores 2; delete trailing step 3 (remaining: 1, 2) -> nextStepNumber reverts to 3
        #expect(canvas.undo() == true)
        canvas.selectAnnotation(id: step3.id)
        #expect(canvas.deleteSelectedAnnotation() == true)
        #expect(canvas.nextStepNumber == 3)

        // Drag-move step 1
        canvas.selectAnnotation(id: step1.id)
        #expect(canvas.beginMoveSelectedAnnotation(at: ScreenshotPoint(x: 35, y: 32)) == true)
        canvas.updateMoveSelectedAnnotation(to: ScreenshotPoint(x: 50, y: 60))
        #expect(canvas.endMoveSelectedAnnotation() == true)
        #expect(canvas.items.first(where: { $0.id == step1.id })?.geometry == .stepNumber(
            center: ScreenshotPoint(x: 50, y: 60),
            number: 1
        ))

        // Reset for new selection resets nextStepNumber to 1
        canvas.resetForNewSelection()
        #expect(canvas.nextStepNumber == 1)

        // Verify Retina rendering of small vs large stepNumber badges
        let frame = try Self.makeWhiteRetinaFrame(logicalWidth: 200, logicalHeight: 150, scale: 2.0)
        let smallStep = AnnotationItem(
            style: AnnotationStyle(color: .blue, sizeTier: .small),
            geometry: .stepNumber(center: ScreenshotPoint(x: 50, y: 75), number: 1)
        )
        let largeStep = AnnotationItem(
            style: AnnotationStyle(color: .red, sizeTier: .large),
            geometry: .stepNumber(center: ScreenshotPoint(x: 140, y: 75), number: 12)
        )
        let service = ScreenshotExportService(clipboardService: MockClipboardService())
        let rendered = try service.cropImage(
            from: frame,
            selection: SelectionRect(x: 0, y: 0, width: 200, height: 150),
            annotations: [smallStep, largeStep]
        )

        // Small blue badge at (50, 75) -> pixel (100, 150), radius 11pt = 22px -> edge at (100 - 18 = 82, 150) is blue, outside at (100 - 28 = 72, 150) is white
        let smallEdge = try Self.pixelRGBA(of: rendered, x: 82, y: 150)
        let smallOutside = try Self.pixelRGBA(of: rendered, x: 72, y: 150)
        #expect(smallEdge.b > 200 && smallEdge.r < 60)
        #expect(smallOutside.r == 255 && smallOutside.g == 255 && smallOutside.b == 255)

        // Large red badge at (140, 75) -> pixel (280, 150), radius 18pt = 36px -> edge at (280 - 30 = 250, 150) is red
        let largeEdge = try Self.pixelRGBA(of: rendered, x: 250, y: 150)
        #expect(largeEdge.r > 200 && largeEdge.b < 80)
    }

    @Test("TC-CAP-21: Highlight spotlight renders single/overlapping union cutouts without inversion, dims background by tier, and supports move/delete/undo")
    func highlightSpotlightUnionAndDimmingTiers() throws {
        var canvas = AnnotationCanvasState()
        canvas.selectTool(.highlight)
        canvas.setSizeTier(.medium)

        // Draw two overlapping highlight rects: (20, 20, 60, 60) and (50, 40, 60, 60)
        // Overlap region is (50..80, 40..80)
        canvas.beginDrawing(at: ScreenshotPoint(x: 20, y: 20))
        canvas.updateDrawing(to: ScreenshotPoint(x: 80, y: 80))
        let h1 = canvas.finishDrawing()!

        canvas.beginDrawing(at: ScreenshotPoint(x: 50, y: 40))
        canvas.updateDrawing(to: ScreenshotPoint(x: 110, y: 100))
        let h2 = canvas.finishDrawing()!

        let frame = try Self.makeWhiteRetinaFrame(logicalWidth: 200, logicalHeight: 150, scale: 2.0)
        let selection = SelectionRect(x: 0, y: 0, width: 200, height: 150)
        let service = ScreenshotExportService(clipboardService: MockClipboardService())
        let rendered = try service.cropImage(from: frame, selection: selection, annotations: canvas.items)

        // Inside h1 only: logical (30, 30) -> pixel (60, 60) remains pure white
        let insideH1 = try Self.pixelRGBA(of: rendered, x: 60, y: 60)
        #expect(insideH1.r == 255 && insideH1.g == 255 && insideH1.b == 255)

        // Inside overlap (h1 ∩ h2): logical (65, 60) -> pixel (130, 120) MUST remain pure white (true union, no evenOdd inversion)
        let overlapPixel = try Self.pixelRGBA(of: rendered, x: 130, y: 120)
        #expect(overlapPixel.r == 255 && overlapPixel.g == 255 && overlapPixel.b == 255)

        // Outside highlights: logical (160, 120) -> pixel (320, 240) is dimmed gray
        let outsidePixel = try Self.pixelRGBA(of: rendered, x: 320, y: 240)
        #expect(outsidePixel.r < 160 && outsidePixel.g < 160 && outsidePixel.b < 160)

        // Compare small vs large mask darkness
        let lightHighlight = [AnnotationItem(style: AnnotationStyle(sizeTier: .small), geometry: .highlight(SelectionRect(x: 20, y: 20, width: 40, height: 40)))]
        let darkHighlight = [AnnotationItem(style: AnnotationStyle(sizeTier: .large), geometry: .highlight(SelectionRect(x: 20, y: 20, width: 40, height: 40)))]
        let lightImg = try service.cropImage(from: frame, selection: selection, annotations: lightHighlight)
        let darkImg = try service.cropImage(from: frame, selection: selection, annotations: darkHighlight)
        let lightOutsideLum = try Self.averageLuminance(of: lightImg, region: CGRect(x: 260, y: 200, width: 80, height: 60))
        let darkOutsideLum = try Self.averageLuminance(of: darkImg, region: CGRect(x: 260, y: 200, width: 80, height: 60))
        #expect(darkOutsideLum < lightOutsideLum - 30.0)

        // Move, delete, undo on highlight item
        canvas.selectTool(nil)
        #expect(canvas.selectAnnotation(at: ScreenshotPoint(x: 95, y: 80))?.id == h2.id)
        #expect(canvas.beginMoveSelectedAnnotation(at: ScreenshotPoint(x: 95, y: 80)) == true)
        canvas.updateMoveSelectedAnnotation(to: ScreenshotPoint(x: 115, y: 90))
        #expect(canvas.endMoveSelectedAnnotation() == true)
        #expect(canvas.items.first(where: { $0.id == h2.id })?.geometry == .highlight(SelectionRect(x: 70, y: 50, width: 60, height: 60)))

        #expect(canvas.deleteSelectedAnnotation() == true)
        #expect(canvas.items.map(\.id) == [h1.id])
        #expect(canvas.undo() == true)
        #expect(canvas.items.count == 2)
    }

    @Test("TC-CAP-22: Layer ordering renders Base -> Mosaic -> Highlight Dim Mask -> Foreground without dimming text or step numbers across all exits")
    func layerOrderAndMultiExitConsistencyWithMosaicHighlightAndSteps() async throws {
        let tempDir = try TestTempDirectory(prefix: "screenshot-layers")
        defer { tempDir.cleanup() }

        let mediaStore = TempMediaStore(
            tmpDirectory: try tempDir.subdirectory("tmp-media"),
            retryDirectory: try tempDir.subdirectory("retry-media")
        )
        let mockClipboard = MockClipboardService()
        let service = ScreenshotExportService(
            tempMediaStore: mediaStore,
            clipboardService: mockClipboard,
            dateProvider: FixedDateProvider()
        )
        let frame = try Self.makeHighContrastRetinaFrame(logicalWidth: 240, logicalHeight: 180, scale: 2.0)
        let selection = SelectionRect(x: 0, y: 0, width: 240, height: 180)

        // Intentionally supply items out of layer order (foreground stepNumber BEFORE highlight, mosaic AFTER highlight)
        // Renderer MUST enforce: Base -> Mosaic -> Highlight -> Foreground
        let annotations: [AnnotationItem] = [
            // Foreground white rectangle & red step number placed inside the dimmed area (outside highlight)
            AnnotationItem(
                style: AnnotationStyle(color: .white, sizeTier: .large),
                geometry: .rectangle(SelectionRect(x: 20, y: 110, width: 50, height: 40))
            ),
            AnnotationItem(
                style: AnnotationStyle(color: .red, sizeTier: .medium),
                geometry: .stepNumber(center: ScreenshotPoint(x: 110, y: 130), number: 1)
            ),
            // Highlight only covers top-right (140..220, 20..80), so bottom half & top-left are dimmed
            AnnotationItem(
                style: AnnotationStyle(sizeTier: .medium),
                geometry: .highlight(SelectionRect(x: 140, y: 20, width: 80, height: 60))
            ),
            // Mosaic covers top-left sensitive stripes (20..100, 20..80)
            AnnotationItem(
                style: AnnotationStyle(sizeTier: .medium, mosaicKind: .pixelate, mosaicDrawMode: .rectangle),
                geometry: .mosaic(.rectangle(SelectionRect(x: 20, y: 20, width: 80, height: 60)))
            )
        ]

        let rendered = try service.cropImage(
            from: frame,
            selection: selection,
            annotations: annotations,
            shadowStyle: nil
        )

        // 1. Inside highlight (180, 50) -> pixel (360, 100) preserves original vibrant cyan (0.2, 0.7, 0.9)
        let highlightedCyan = try Self.pixelRGBA(of: rendered, x: 360, y: 100)
        #expect(highlightedCyan.b > 210 && highlightedCyan.g > 160 && highlightedCyan.r < 70)

        // 2. Dimmed background outside highlight (180, 130) -> pixel (360, 260) is darkened (< 160)
        let dimmedWhiteBg = try Self.pixelRGBA(of: rendered, x: 360, y: 260)
        #expect(dimmedWhiteBg.r < 160 && dimmedWhiteBg.g < 160 && dimmedWhiteBg.b < 160)

        // 3. White rectangle top border inside dimmed zone (45, 110) -> pixel (90, 220) MUST remain bright white (> 240) above the dark mask!
        let fgWhiteRectEdge = try Self.pixelRGBA(of: rendered, x: 90, y: 220)
        #expect(fgWhiteRectEdge.r > 240 && fgWhiteRectEdge.g > 240 && fgWhiteRectEdge.b > 240)

        // 4. Red step number badge inside dimmed zone (110, 130) -> pixel (220 - 16 = 204, 260) MUST remain vibrant red (> 230), NOT dimmed!
        let fgStepBadge = try Self.pixelRGBA(of: rendered, x: 204, y: 260)
        #expect(fgStepBadge.r > 230 && fgStepBadge.g < 80 && fgStepBadge.b < 80)

        // 5. All 3 exits with window shadow succeed with identical dimensions
        let shadowStyle = ScreenshotShadowStyle.macOSDefault
        let expectedSize = shadowStyle.canvasPixelSize(
            for: ScreenshotPixelSize(width: 480, height: 360),
            backingScaleFactor: 2.0
        )
        let clipOutcome = try service.exportToClipboard(from: frame, selection: selection, annotations: annotations, shadowStyle: shadowStyle)
        #expect(clipOutcome == .copiedToClipboard(pixelSize: expectedSize))

        let saveURL = try tempDir.subdirectory("saved").appendingPathComponent("layered.png")
        let saveOutcome = try service.exportToFile(from: frame, selection: selection, destinationURL: saveURL, annotations: annotations, shadowStyle: shadowStyle)
        #expect(saveOutcome == .savedToFile(url: saveURL, pixelSize: expectedSize))

        let panelOutcome = try await service.exportToCapturePanel(from: frame, selection: selection, annotations: annotations, shadowStyle: shadowStyle)
        guard case let .sendToCapturePanel(attachment) = panelOutcome else {
            Issue.record("Expected .sendToCapturePanel")
            return
        }
        let panelRep = try #require(NSBitmapImageRep(data: try Data(contentsOf: attachment.localURL)))
        #expect(panelRep.pixelsWide == expectedSize.width)
        #expect(panelRep.pixelsHigh == expectedSize.height)
    }
}
