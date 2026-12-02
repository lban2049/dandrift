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
}
