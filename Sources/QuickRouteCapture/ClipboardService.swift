import AppKit
import Foundation
import QuickRouteCore
import UniformTypeIdentifiers

/// 基于 `AppKit.NSPasteboard` 的系统剪贴板读写实现，支持通过自定义剪贴板名称进行隔离测试。
public final class ClipboardService: ClipboardServicing, @unchecked Sendable {
    private static let pngMagicBytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    private let pasteboardNameRawValue: String?
    private static let pasteboardLock = NSLock()

    /// 创建剪贴板服务实例。
    /// - Parameter pasteboardName: 可选剪贴板名称；传入 `nil` 时使用系统共享的 `.general` 剪贴板。
    public init(pasteboardName: NSPasteboard.Name? = nil) {
        self.pasteboardNameRawValue = pasteboardName?.rawValue
    }

    /// 使用既有 `NSPasteboard` 实例的名称创建剪贴板服务（适合单测注入 `NSPasteboard.withUniqueName()`）。
    public convenience init(pasteboard: NSPasteboard) {
        self.init(pasteboardName: pasteboard.name)
    }

    private func resolvePasteboard() -> NSPasteboard {
        if let pasteboardNameRawValue {
            return NSPasteboard(name: NSPasteboard.Name(pasteboardNameRawValue))
        }
        return NSPasteboard.general
    }

    /// 将纯文本写入剪贴板。
    public func writeText(_ text: String) throws {
        try Self.pasteboardLock.withLock {
            let pasteboard = resolvePasteboard()
            pasteboard.clearContents()
            guard pasteboard.setString(text, forType: .string) else {
                throw AdapterError.handoffFailed(reason: "写入文本到剪贴板失败。")
            }
        }
    }

    /// 将指定本地图片文件内容写入剪贴板。
    public func writeImage(at url: URL) throws {
        let representations = try loadImageRepresentations(at: url)
        try writeRepresentations(representations, text: nil, failureReason: "写入图片到剪贴板失败。")
    }

    /// 将内存中的图片二进制数据（如 PNG）标准化后写入剪贴板。
    public func writeImageData(_ data: Data) throws {
        let representations = try encodeImageRepresentations(from: data, sourceDescription: "内存图片数据")
        try writeRepresentations(representations, text: nil, failureReason: "写入图片到剪贴板失败。")
    }

    /// 按需同时将文本与可选首图写入剪贴板。
    public func writeTextAndImage(text: String, imageURL: URL?) throws {
        guard let imageURL else {
            try writeText(text)
            return
        }

        let representations = try loadImageRepresentations(at: imageURL)
        let optionalText = text.isEmpty ? nil : text
        try writeRepresentations(representations, text: optionalText, failureReason: "写入图文内容到剪贴板失败。")
    }

    /// 读取当前剪贴板中的图片并统一标准化为 PNG `Data` 列表。
    public func readImages() -> [Data] {
        Self.pasteboardLock.withLock {
            let pasteboard = resolvePasteboard()
            var results: [Data] = []

            if let items = pasteboard.pasteboardItems, !items.isEmpty {
                for item in items {
                    if let normalized = extractNormalizedPNG(from: item) {
                        results.append(normalized)
                    }
                }
            }

            if results.isEmpty,
               let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage] {
                results.append(contentsOf: images.compactMap(Self.pngData(from:)))
            }

            return results
        }
    }

    /// 读取当前剪贴板中的纯文本内容。
    public func readText() -> String? {
        Self.pasteboardLock.withLock {
            let pasteboard = resolvePasteboard()
            return pasteboard.string(forType: .string)
        }
    }

    // MARK: - Private Helpers

    private struct EncodedImageRepresentations {
        let pngData: Data
        let tiffData: Data?
    }

    private func writeRepresentations(
        _ representations: EncodedImageRepresentations,
        text: String?,
        failureReason: String
    ) throws {
        try Self.pasteboardLock.withLock {
            let pasteboard = resolvePasteboard()
            pasteboard.clearContents()
            let item = makePasteboardItem(text: text, representations: representations)
            guard pasteboard.writeObjects([item]) else {
                throw AdapterError.handoffFailed(reason: failureReason)
            }
        }
    }

    private func loadImageRepresentations(at url: URL) throws -> EncodedImageRepresentations {
        let rawData: Data
        do {
            rawData = try Data(contentsOf: url)
        } catch {
            throw AdapterError.fileSystemError(reason: "读取图片文件失败：\(error.localizedDescription)")
        }

        return try encodeImageRepresentations(from: rawData, sourceDescription: url.lastPathComponent)
    }

    private func encodeImageRepresentations(
        from rawData: Data,
        sourceDescription: String
    ) throws -> EncodedImageRepresentations {
        guard !rawData.isEmpty,
              let image = NSImage(data: rawData),
              let pngData = Self.normalizedPNGData(from: rawData) ?? Self.pngData(from: image) else {
            throw AdapterError.encodingError(reason: "无法解析或编码图片：\(sourceDescription)")
        }

        return EncodedImageRepresentations(
            pngData: pngData,
            tiffData: image.tiffRepresentation
        )
    }

    private func makePasteboardItem(
        text: String?,
        representations: EncodedImageRepresentations
    ) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        if let text {
            item.setString(text, forType: .string)
        }
        item.setData(representations.pngData, forType: .png)
        if let tiffData = representations.tiffData {
            item.setData(tiffData, forType: .tiff)
        }
        return item
    }

    private func extractNormalizedPNG(from item: NSPasteboardItem) -> Data? {
        if let pngData = item.data(forType: .png),
           let normalized = Self.normalizedPNGData(from: pngData) {
            return normalized
        }

        if let tiffData = item.data(forType: .tiff),
           let normalized = Self.normalizedPNGData(from: tiffData) {
            return normalized
        }

        for type in item.types {
            if type == .png || type == .tiff || type == .string || type == .fileURL {
                continue
            }
            if let utType = UTType(type.rawValue), utType.conforms(to: .image),
               let data = item.data(forType: type),
               let normalized = Self.normalizedPNGData(from: data) {
                return normalized
            }
        }

        if let urlString = item.string(forType: .fileURL),
           let fileURL = URL(string: urlString),
           fileURL.isFileURL,
           let fileData = try? Data(contentsOf: fileURL),
           let normalized = Self.normalizedPNGData(from: fileData) {
            return normalized
        }

        return nil
    }

    private static func normalizedPNGData(from data: Data) -> Data? {
        guard !data.isEmpty else { return nil }

        if isPNGData(data), NSBitmapImageRep(data: data) != nil {
            return data
        }

        if let bitmapRep = NSBitmapImageRep(data: data),
           let pngData = bitmapRep.representation(using: .png, properties: [:]) {
            return pngData
        }

        if let image = NSImage(data: data) {
            return pngData(from: image)
        }

        return nil
    }

    private static func pngData(from image: NSImage) -> Data? {
        if let tiffData = image.tiffRepresentation,
           let bitmapRep = NSBitmapImageRep(data: tiffData),
           let pngData = bitmapRep.representation(using: .png, properties: [:]) {
            return pngData
        }

        var proposedRect = NSRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            return nil
        }
        let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
        return bitmapRep.representation(using: .png, properties: [:])
    }

    private static func isPNGData(_ data: Data) -> Bool {
        guard data.count >= pngMagicBytes.count else { return false }
        return Array(data.prefix(pngMagicBytes.count)) == pngMagicBytes
    }
}
