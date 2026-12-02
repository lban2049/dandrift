import Foundation
import QuickRouteCore

/// 内存态 `ClipboardServicing` 测试替身，彻底隔离系统 `NSPasteboard`。
final class MockClipboardService: ClipboardServicing, @unchecked Sendable {
    struct TextAndImageRecord: Equatable, Sendable {
        let text: String
        let imageURL: URL?
    }

    private let lock = NSLock()
    private var _writtenTexts: [String] = []
    private var _writtenImageURLs: [URL] = []
    private var _writtenImageDatas: [Data] = []
    private var _writtenTextAndImages: [TextAndImageRecord] = []
    private var _imagesToRead: [Data]
    private var writeError: Error?

    init(imagesToRead: [Data] = []) {
        self._imagesToRead = imagesToRead
    }

    var writtenTexts: [String] {
        lock.withLock { _writtenTexts }
    }

    var writtenImageURLs: [URL] {
        lock.withLock { _writtenImageURLs }
    }

    var writtenImageDatas: [Data] {
        lock.withLock { _writtenImageDatas }
    }

    var writtenTextAndImages: [TextAndImageRecord] {
        lock.withLock { _writtenTextAndImages }
    }

    var imagesToRead: [Data] {
        get { lock.withLock { _imagesToRead } }
        set { lock.withLock { _imagesToRead = newValue } }
    }

    func setWriteError(_ error: Error?) {
        lock.withLock {
            writeError = error
        }
    }

    func writeText(_ text: String) throws {
        try lock.withLock {
            if let writeError {
                throw writeError
            }
            _writtenTexts.append(text)
        }
    }

    func writeImage(at url: URL) throws {
        try lock.withLock {
            if let writeError {
                throw writeError
            }
            _writtenImageURLs.append(url)
        }
    }

    func writeImageData(_ data: Data) throws {
        try lock.withLock {
            if let writeError {
                throw writeError
            }
            _writtenImageDatas.append(data)
        }
    }

    func writeTextAndImage(text: String, imageURL: URL?) throws {
        try lock.withLock {
            if let writeError {
                throw writeError
            }
            _writtenTextAndImages.append(TextAndImageRecord(text: text, imageURL: imageURL))
        }
    }

    func readImages() -> [Data] {
        lock.withLock { _imagesToRead }
    }
}
