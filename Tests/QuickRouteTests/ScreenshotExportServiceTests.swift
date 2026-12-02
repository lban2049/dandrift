import AppKit
import CoreGraphics
import Foundation
import QuickRouteCapture
import QuickRouteCore
import Testing

@Suite("ScreenshotExportService Isolated Tests")
struct ScreenshotExportServiceTests {
    // MARK: - Helpers

    /// Creates a synthetic 4-quadrant CGImage (top-left red, top-right green, bottom-left blue, bottom-right yellow)
    /// so cropping tests verify exact pixel coordinates and Retina scaling without touching ScreenCaptureKit.
    private static func makeQuadrantCGImage(pixelWidth: Int, pixelHeight: Int) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: pixelWidth * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw AdapterError.encodingError(reason: "Failed to allocate test CGContext")
        }

        let halfW = pixelWidth / 2
        let halfH = pixelHeight / 2

        // CGContext uses bottom-left origin:
        // y in [halfH, pixelHeight) is TOP half in image display coordinates;
        // y in [0, halfH) is BOTTOM half in image display coordinates.
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1) // top-left: Red
        context.fill(CGRect(x: 0, y: halfH, width: halfW, height: pixelHeight - halfH))

        context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1) // top-right: Green
        context.fill(CGRect(x: halfW, y: halfH, width: pixelWidth - halfW, height: pixelHeight - halfH))

        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1) // bottom-left: Blue
        context.fill(CGRect(x: 0, y: 0, width: halfW, height: halfH))

        context.setFillColor(red: 1, green: 1, blue: 0, alpha: 1) // bottom-right: Yellow
        context.fill(CGRect(x: halfW, y: 0, width: pixelWidth - halfW, height: halfH))

        guard let image = context.makeImage() else {
            throw AdapterError.encodingError(reason: "Failed to make test CGImage")
        }
        return image
    }

    private static func centerPixelRGB(of image: CGImage) throws -> (r: UInt8, g: UInt8, b: UInt8) {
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
            throw AdapterError.encodingError(reason: "Failed to allocate 1x1 sampling CGContext")
        }
        let cx = image.width / 2
        let cy = image.height / 2
        if let singlePixel = image.cropping(to: CGRect(x: cx, y: cy, width: 1, height: 1)) {
            context.draw(singlePixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (pixel[0], pixel[1], pixel[2])
    }

    private static func makeRetinaFrame() throws -> CapturedDisplayFrame {
        let image = try makeQuadrantCGImage(pixelWidth: 400, pixelHeight: 300)
        return CapturedDisplayFrame(
            displayID: 1,
            frameInGlobalScreenSpace: SelectionRect(x: 0, y: 0, width: 200, height: 150),
            logicalSize: ScreenshotSize(width: 200, height: 150),
            backingScaleFactor: 2.0,
            image: image
        )
    }

    // MARK: - Tests

    @Test("TC-CAP-05: Crops Retina CGImage accurately by logical coordinates and encodes valid PNG")
    func cropsRetinaCGImageAccurately() throws {
        let tempDir = try TestTempDirectory(prefix: "screenshot-crop")
        defer { tempDir.cleanup() }

        let mediaStore = TempMediaStore(
            tmpDirectory: try tempDir.subdirectory("tmp-media"),
            retryDirectory: try tempDir.subdirectory("retry-media")
        )
        let service = ScreenshotExportService(
            tempMediaStore: mediaStore,
            clipboardService: MockClipboardService(),
            dateProvider: FixedDateProvider()
        )
        let frame = try Self.makeRetinaFrame()

        // Crop top-right quadrant (logical x: 110..190, y: 10..65 -> 80x55 pt -> 160x110 px) -> Green
        let topRightSelection = SelectionRect(x: 110, y: 10, width: 80, height: 55)
        let croppedTopRight = try service.cropImage(from: frame, selection: topRightSelection)
        #expect(croppedTopRight.width == 160)
        #expect(croppedTopRight.height == 110)
        let topRightRGB = try Self.centerPixelRGB(of: croppedTopRight)
        #expect(topRightRGB.r < 20 && topRightRGB.g > 230 && topRightRGB.b < 20)

        // Crop bottom-left quadrant (logical x: 10..90, y: 85..140 -> 80x55 pt -> 160x110 px) -> Blue
        let bottomLeftSelection = SelectionRect(x: 10, y: 85, width: 80, height: 55)
        let croppedBottomLeft = try service.cropImage(from: frame, selection: bottomLeftSelection)
        #expect(croppedBottomLeft.width == 160)
        #expect(croppedBottomLeft.height == 110)
        let bottomLeftRGB = try Self.centerPixelRGB(of: croppedBottomLeft)
        #expect(bottomLeftRGB.r < 20 && bottomLeftRGB.g < 20 && bottomLeftRGB.b > 230)

        // Encode PNG and verify NSBitmapImageRep decodes exact dimensions
        let pngData = try service.encodePNG(image: croppedTopRight)
        let rep = try #require(NSBitmapImageRep(data: pngData))
        #expect(rep.pixelsWide == 160)
        #expect(rep.pixelsHigh == 110)
    }

    @Test("TC-CAP-06: Multi-exit exports write to TempMediaStore, ClipboardService, or user destination cleanly and propagate errors")
    func multiExitExportsAndErrorHandling() async throws {
        let tempDir = try TestTempDirectory(prefix: "screenshot-export")
        defer { tempDir.cleanup() }

        let tmpMediaDir = try tempDir.subdirectory("tmp-media")
        let retryMediaDir = try tempDir.subdirectory("retry-media")
        let saveDir = try tempDir.subdirectory("saved")
        let mediaStore = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)
        let mockClipboard = MockClipboardService()
        let fixedDate = Date(timeIntervalSince1970: 1_732_600_000)
        let service = ScreenshotExportService(
            tempMediaStore: mediaStore,
            clipboardService: mockClipboard,
            dateProvider: FixedDateProvider(now: fixedDate)
        )
        let frame = try Self.makeRetinaFrame()
        let selection = SelectionRect(x: 10, y: 10, width: 60, height: 40) // 120x80 px

        // 1. Copy to clipboard writes PNG data without creating temp-media files
        let copyOutcome = try service.exportToClipboard(from: frame, selection: selection)
        #expect(copyOutcome == .copiedToClipboard(pixelSize: ScreenshotPixelSize(width: 120, height: 80)))
        #expect(mockClipboard.writtenImageDatas.count == 1)
        let copiedRep = try #require(NSBitmapImageRep(data: mockClipboard.writtenImageDatas[0]))
        #expect(copiedRep.pixelsWide == 120)
        #expect(copiedRep.pixelsHigh == 80)
        let tmpFilesAfterCopy = try FileManager.default.contentsOfDirectory(at: tmpMediaDir, includingPropertiesForKeys: nil)
        #expect(tmpFilesAfterCopy.isEmpty)

        // 2. Save to file writes PNG directly to destination URL without polluting tmp-media
        let saveURL = saveDir.appendingPathComponent("custom-capture.png")
        let saveOutcome = try service.exportToFile(from: frame, selection: selection, destinationURL: saveURL)
        #expect(saveOutcome == .savedToFile(url: saveURL, pixelSize: ScreenshotPixelSize(width: 120, height: 80)))
        #expect(FileManager.default.fileExists(atPath: saveURL.path))
        let savedRep = try #require(NSBitmapImageRep(data: try Data(contentsOf: saveURL)))
        #expect(savedRep.pixelsWide == 120)
        #expect(savedRep.pixelsHigh == 80)
        let tmpFilesAfterSave = try FileManager.default.contentsOfDirectory(at: tmpMediaDir, includingPropertiesForKeys: nil)
        #expect(tmpFilesAfterSave.isEmpty)

        // 3. Send to capture panel writes PNG to TempMediaStore and returns AttachmentImage
        let panelOutcome = try await service.exportToCapturePanel(from: frame, selection: selection)
        guard case let .sendToCapturePanel(attachment) = panelOutcome else {
            Issue.record("Expected .sendToCapturePanel, got \(panelOutcome)")
            return
        }
        #expect(attachment.mimeType == "image/png")
        #expect(attachment.createdAt == fixedDate)
        #expect(attachment.localURL.deletingLastPathComponent().standardizedFileURL == tmpMediaDir.standardizedFileURL)
        #expect(FileManager.default.fileExists(atPath: attachment.localURL.path))

        // 4. Empty selection and clipboard error throw AdapterError
        #expect(throws: AdapterError.self) {
            _ = try service.cropImage(from: frame, selection: SelectionRect(x: 10, y: 10, width: 0, height: 20))
        }

        mockClipboard.setWriteError(AdapterError.handoffFailed(reason: "pasteboard unavailable"))
        #expect(throws: AdapterError.self) {
            _ = try service.exportToClipboard(from: frame, selection: selection)
        }
    }

    @Test("TC-CAP-11: Window shadow compositing adds transparent padding, rounded corners, and soft shadow consistently across all 3 exits")
    func windowShadowCompositingAcrossAllExits() async throws {
        let tempDir = try TestTempDirectory(prefix: "screenshot-shadow")
        defer { tempDir.cleanup() }

        let tmpMediaDir = try tempDir.subdirectory("tmp-media")
        let retryMediaDir = try tempDir.subdirectory("retry-media")
        let saveDir = try tempDir.subdirectory("saved")
        let mediaStore = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)
        let mockClipboard = MockClipboardService()
        let service = ScreenshotExportService(
            tempMediaStore: mediaStore,
            clipboardService: mockClipboard,
            dateProvider: FixedDateProvider()
        )
        let frame = try Self.makeRetinaFrame()
        let selection = SelectionRect(x: 10, y: 10, width: 80, height: 60) // 160x120 px at 2x
        let style = ScreenshotShadowStyle(
            padding: 20,
            cornerRadius: 8,
            shadowBlurRadius: 10,
            shadowOffsetY: 4,
            shadowOpacity: 0.45
        )
        let expectedSize = style.canvasPixelSize(
            for: ScreenshotPixelSize(width: 160, height: 120),
            backingScaleFactor: 2.0
        )
        #expect(expectedSize == ScreenshotPixelSize(width: 240, height: 200))

        // 1. Direct render with shadow produces expanded RGBA image with transparent outer corners and soft bottom shadow
        let shadowed = try service.cropImage(from: frame, selection: selection, shadowStyle: style)
        #expect(shadowed.width == 240)
        #expect(shadowed.height == 200)

        let cornerAlpha = try Self.pixelRGBA(of: shadowed, x: 0, y: 0).a
        #expect(cornerAlpha == 0)

        let bottomShadowAlpha = try Self.pixelRGBA(of: shadowed, x: 120, y: 168).a
        #expect(bottomShadowAlpha > 0)

        let centerPixel = try Self.pixelRGBA(of: shadowed, x: 120, y: 100)
        #expect(centerPixel.a == 255)

        // 2. All 3 export paths apply shadow consistently
        let clipOutcome = try service.exportToClipboard(from: frame, selection: selection, shadowStyle: style)
        #expect(clipOutcome == .copiedToClipboard(pixelSize: expectedSize))
        let clipRep = try #require(NSBitmapImageRep(data: mockClipboard.writtenImageDatas[0]))
        #expect(clipRep.pixelsWide == 240)
        #expect(clipRep.pixelsHigh == 200)

        let saveURL = saveDir.appendingPathComponent("window-shadow.png")
        let saveOutcome = try service.exportToFile(
            from: frame,
            selection: selection,
            destinationURL: saveURL,
            shadowStyle: style
        )
        #expect(saveOutcome == .savedToFile(url: saveURL, pixelSize: expectedSize))
        let savedRep = try #require(NSBitmapImageRep(data: try Data(contentsOf: saveURL)))
        #expect(savedRep.pixelsWide == 240)
        #expect(savedRep.pixelsHigh == 200)

        let panelOutcome = try await service.exportToCapturePanel(
            from: frame,
            selection: selection,
            shadowStyle: style
        )
        guard case let .sendToCapturePanel(attachment) = panelOutcome else {
            Issue.record("Expected .sendToCapturePanel, got \(panelOutcome)")
            return
        }
        let panelRep = try #require(NSBitmapImageRep(data: try Data(contentsOf: attachment.localURL)))
        #expect(panelRep.pixelsWide == 240)
        #expect(panelRep.pixelsHigh == 200)

        // 3. Without shadow (nil) produces compact tight crop
        let compact = try service.cropImage(from: frame, selection: selection, shadowStyle: nil)
        #expect(compact.width == 160)
        #expect(compact.height == 120)
    }

    @Test("TC-CAP-16: Export composites annotations before window shadow consistently across all 3 exits")
    func annotatedExportWithWindowShadowAcrossAllExits() async throws {
        let tempDir = try TestTempDirectory(prefix: "screenshot-annotated-shadow")
        defer { tempDir.cleanup() }

        let tmpMediaDir = try tempDir.subdirectory("tmp-media")
        let retryMediaDir = try tempDir.subdirectory("retry-media")
        let saveDir = try tempDir.subdirectory("saved")
        let mediaStore = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)
        let mockClipboard = MockClipboardService()
        let service = ScreenshotExportService(
            tempMediaStore: mediaStore,
            clipboardService: mockClipboard,
            dateProvider: FixedDateProvider()
        )
        let frame = try Self.makeRetinaFrame()
        let selection = SelectionRect(x: 10, y: 10, width: 80, height: 60) // 160x120 px at 2x
        let style = ScreenshotShadowStyle(
            padding: 20,
            cornerRadius: 8,
            shadowBlurRadius: 10,
            shadowOffsetY: 4,
            shadowOpacity: 0.45
        )
        let annotations: [AnnotationItem] = [
            // Bright white rectangle centered over quadrant seam so annotation stroke is unmistakably white
            AnnotationItem(
                style: AnnotationStyle(color: .white, sizeTier: .large),
                geometry: .rectangle(SelectionRect(x: 30, y: 25, width: 40, height: 30))
            )
        ]

        // 1. Rendered image includes padding + shadow + white rectangle stroke at (padding=40 + relX=20*2 = 80, padding=40 + relY=15*2 = 70)
        let rendered = try service.cropImage(
            from: frame,
            selection: selection,
            annotations: annotations,
            shadowStyle: style
        )
        #expect(rendered.width == 240)
        #expect(rendered.height == 200)
        #expect(try Self.pixelRGBA(of: rendered, x: 0, y: 0).a == 0)
        let strokePixel = try Self.pixelRGBA(of: rendered, x: 100, y: 70)
        #expect(strokePixel.r > 235 && strokePixel.g > 235 && strokePixel.b > 235 && strokePixel.a == 255)

        // 2. All 3 exits produce identical 240x200 annotated+shadowed PNG dimensions
        let clipOutcome = try service.exportToClipboard(
            from: frame,
            selection: selection,
            annotations: annotations,
            shadowStyle: style
        )
        #expect(clipOutcome == .copiedToClipboard(pixelSize: ScreenshotPixelSize(width: 240, height: 200)))
        let clipRep = try #require(NSBitmapImageRep(data: mockClipboard.writtenImageDatas[0]))
        #expect(clipRep.pixelsWide == 240)
        #expect(clipRep.pixelsHigh == 200)

        let saveURL = saveDir.appendingPathComponent("annotated-shadow.png")
        let saveOutcome = try service.exportToFile(
            from: frame,
            selection: selection,
            destinationURL: saveURL,
            annotations: annotations,
            shadowStyle: style
        )
        #expect(saveOutcome == .savedToFile(url: saveURL, pixelSize: ScreenshotPixelSize(width: 240, height: 200)))
        let savedRep = try #require(NSBitmapImageRep(data: try Data(contentsOf: saveURL)))
        #expect(savedRep.pixelsWide == 240)
        #expect(savedRep.pixelsHigh == 200)

        let panelOutcome = try await service.exportToCapturePanel(
            from: frame,
            selection: selection,
            annotations: annotations,
            shadowStyle: style
        )
        guard case let .sendToCapturePanel(attachment) = panelOutcome else {
            Issue.record("Expected .sendToCapturePanel, got \(panelOutcome)")
            return
        }
        let panelRep = try #require(NSBitmapImageRep(data: try Data(contentsOf: attachment.localURL)))
        #expect(panelRep.pixelsWide == 240)
        #expect(panelRep.pixelsHigh == 200)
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
}
