import AppKit
import Foundation
import QuickRouteCapture
import QuickRouteCore
import Testing

@Suite("ClipboardService Isolated Pasteboard Tests", .serialized)
struct ClipboardServiceTests {
    // MARK: - Helpers

    private static let pngMagicBytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    private static func makeBitmapImage(width: Int = 4, height: Int = 4) throws -> (image: NSImage, pngData: Data, tiffData: Data) {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw AdapterError.encodingError(reason: "Failed to create test bitmap")
        }
        rep.setColor(NSColor(deviceRed: 0.2, green: 0.7, blue: 0.3, alpha: 1.0), atX: 0, y: 0)

        guard let pngData = rep.representation(using: .png, properties: [:]),
              let tiffData = rep.representation(using: .tiff, properties: [:]) else {
            throw AdapterError.encodingError(reason: "Failed to encode test image data")
        }

        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        return (image, pngData, tiffData)
    }

    private static func isValidPNG(_ data: Data, expectedWidth: Int? = nil, expectedHeight: Int? = nil) -> Bool {
        guard data.count >= pngMagicBytes.count,
              Array(data.prefix(pngMagicBytes.count)) == pngMagicBytes,
              let rep = NSBitmapImageRep(data: data) else {
            return false
        }
        if let expectedWidth, rep.pixelsWide != expectedWidth {
            return false
        }
        if let expectedHeight, rep.pixelsHigh != expectedHeight {
            return false
        }
        return true
    }

    // MARK: - Tests

    @Test("writeText and readText round-trip on isolated pasteboard")
    func writeAndReadText() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let service = ClipboardService(pasteboardName: pasteboard.name)

        try service.writeText("记录想法 #Swift #QuickRoute\n第二行")
        #expect(service.readText() == "记录想法 #Swift #QuickRoute\n第二行")
        #expect(service.readImages().isEmpty)

        // Overwrite with new text
        try service.writeText("Updated text")
        #expect(service.readText() == "Updated text")
    }

    @Test("writeImage(at:) writes image and readImages() returns valid PNG Data")
    func writeImageAndReadImages() throws {
        let tempDir = try TestTempDirectory(prefix: "clipboard-image")
        defer { tempDir.cleanup() }

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let (_, pngData, _) = try Self.makeBitmapImage(width: 6, height: 4)
        let imageURL = tempDir.fileURL(named: "sample.png")
        try pngData.write(to: imageURL, options: .atomic)

        let service = ClipboardService(pasteboardName: pasteboard.name)
        try service.writeImage(at: imageURL)

        let readBack = service.readImages()
        #expect(readBack.count == 1)
        let first = try #require(readBack.first)
        #expect(Self.isValidPNG(first, expectedWidth: 6, expectedHeight: 4))
        #expect(service.readText() == nil)
    }

    @Test("writeImage(at:) throws AdapterError for missing or invalid file")
    func writeImageInvalidInputsThrowAdapterError() throws {
        let tempDir = try TestTempDirectory(prefix: "clipboard-invalid-image")
        defer { tempDir.cleanup() }

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let service = ClipboardService(pasteboardName: pasteboard.name)

        let missingURL = tempDir.fileURL(named: "does-not-exist.png")
        #expect(throws: AdapterError.self) {
            try service.writeImage(at: missingURL)
        }

        let invalidImageURL = tempDir.fileURL(named: "not-an-image.txt")
        try Data("not image bytes".utf8).write(to: invalidImageURL, options: .atomic)
        #expect(throws: AdapterError.self) {
            try service.writeImage(at: invalidImageURL)
        }
    }

    @Test("writeTextAndImage writes both text and PNG image when imageURL is provided")
    func writeTextAndImageBothPresent() throws {
        let tempDir = try TestTempDirectory(prefix: "clipboard-text-image")
        defer { tempDir.cleanup() }

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let (_, pngData, _) = try Self.makeBitmapImage(width: 8, height: 8)
        let imageURL = tempDir.fileURL(named: "cover.png")
        try pngData.write(to: imageURL, options: .atomic)

        let service = ClipboardService(pasteboardName: pasteboard.name)
        try service.writeTextAndImage(text: "带图文案 #QuickRoute", imageURL: imageURL)

        #expect(service.readText() == "带图文案 #QuickRoute")
        let images = service.readImages()
        #expect(images.count == 1)
        let first = try #require(images.first)
        #expect(Self.isValidPNG(first, expectedWidth: 8, expectedHeight: 8))
    }

    @Test("writeTextAndImage with nil imageURL writes text only and clears previous image")
    func writeTextAndImageWithoutImage() throws {
        let tempDir = try TestTempDirectory(prefix: "clipboard-text-only")
        defer { tempDir.cleanup() }

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let (_, pngData, _) = try Self.makeBitmapImage()
        let imageURL = tempDir.fileURL(named: "old.png")
        try pngData.write(to: imageURL, options: .atomic)

        let service = ClipboardService(pasteboardName: pasteboard.name)
        try service.writeImage(at: imageURL)
        #expect(service.readImages().count == 1)

        try service.writeTextAndImage(text: "纯文本模式", imageURL: nil)
        #expect(service.readText() == "纯文本模式")
        #expect(service.readImages().isEmpty)
    }

    @Test("writeTextAndImage with empty text and imageURL writes image cleanly")
    func writeTextAndImageEmptyTextWithImage() throws {
        let tempDir = try TestTempDirectory(prefix: "clipboard-empty-text-image")
        defer { tempDir.cleanup() }

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let (_, pngData, _) = try Self.makeBitmapImage(width: 5, height: 3)
        let imageURL = tempDir.fileURL(named: "only-img.png")
        try pngData.write(to: imageURL, options: .atomic)

        let service = ClipboardService(pasteboardName: pasteboard.name)
        try service.writeTextAndImage(text: "", imageURL: imageURL)

        let images = service.readImages()
        #expect(images.count == 1)
        let first = try #require(images.first)
        #expect(Self.isValidPNG(first, expectedWidth: 5, expectedHeight: 3))
    }

    @Test("readImages normalizes TIFF and NSImage pasteboard contents to PNG Data without duplication")
    func readImagesNormalizesTIFFAndNSImageToPNG() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let (nsImage, pngData, tiffData) = try Self.makeBitmapImage(width: 10, height: 6)
        let service = ClipboardService(pasteboardName: pasteboard.name)

        // 1. Raw TIFF data on pasteboard -> converted to PNG
        pasteboard.clearContents()
        pasteboard.setData(tiffData, forType: .tiff)
        let tiffConverted = service.readImages()
        #expect(tiffConverted.count == 1)
        let convertedPNG = try #require(tiffConverted.first)
        #expect(Self.isValidPNG(convertedPNG, expectedWidth: 10, expectedHeight: 6))

        // 2. NSImage written directly via writeObjects -> converted to PNG
        pasteboard.clearContents()
        #expect(pasteboard.writeObjects([nsImage]))
        let fromNSImage = service.readImages()
        #expect(fromNSImage.count == 1)
        let nsImagePNG = try #require(fromNSImage.first)
        #expect(Self.isValidPNG(nsImagePNG, expectedWidth: 10, expectedHeight: 6))

        // 3. Item containing both PNG and TIFF representations -> returns single PNG without duplicates
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)
        item.setData(tiffData, forType: .tiff)
        #expect(pasteboard.writeObjects([item]))
        let deduplicated = service.readImages()
        #expect(deduplicated.count == 1)
        let dedupPNG = try #require(deduplicated.first)
        #expect(Self.isValidPNG(dedupPNG, expectedWidth: 10, expectedHeight: 6))
    }

    @Test("TC-CAP-07: writeImageData(_:) writes raw PNG bytes to isolated pasteboard and rejects invalid bytes")
    func writeImageDataRoundTripAndValidation() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let (_, pngData, _) = try Self.makeBitmapImage(width: 8, height: 5)
        let service = ClipboardService(pasteboardName: pasteboard.name)

        try service.writeImageData(pngData)
        let readBack = service.readImages()
        #expect(readBack.count == 1)
        let first = try #require(readBack.first)
        #expect(Self.isValidPNG(first, expectedWidth: 8, expectedHeight: 5))
        #expect(service.readText() == nil)

        #expect(throws: AdapterError.self) {
            try service.writeImageData(Data([0x00, 0x01, 0x02]))
        }
        #expect(throws: AdapterError.self) {
            try service.writeImageData(Data())
        }
    }
}
