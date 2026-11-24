import Foundation
import QuickRouteCore

/// `MediaHosting` 测试替身，可配置启用状态、返回 URL 或抛出 `AdapterError.mediaUploadFailed`。
final class MockMediaHost: MediaHosting, @unchecked Sendable {
    struct UploadedFileRecord: Equatable, Sendable {
        let fileURL: URL
        let mimeType: String
    }

    private let lock = NSLock()
    private var _isConfigured: Bool
    private var queuedResults: [Result<URL, Error>] = []
    private var defaultResult: Result<URL, Error>
    private var uploads: [UploadedFileRecord] = []

    init(
        isConfigured: Bool = true,
        defaultURL: URL = URL(string: "https://cdn.example.com/media/mock.png")!
    ) {
        self._isConfigured = isConfigured
        self.defaultResult = .success(defaultURL)
    }

    var isConfigured: Bool {
        lock.withLock { _isConfigured }
    }

    var uploadedFiles: [UploadedFileRecord] {
        lock.withLock { uploads }
    }

    func setConfigured(_ configured: Bool) {
        lock.withLock {
            _isConfigured = configured
        }
    }

    func setDefaultResult(_ result: Result<URL, Error>) {
        lock.withLock {
            defaultResult = result
        }
    }

    func enqueue(url: URL) {
        lock.withLock {
            queuedResults.append(.success(url))
        }
    }

    func enqueue(error: Error) {
        lock.withLock {
            queuedResults.append(.failure(error))
        }
    }

    func uploadImage(at fileURL: URL, mimeType: String) async throws -> URL {
        let result: Result<URL, Error> = lock.withLock {
            uploads.append(UploadedFileRecord(fileURL: fileURL, mimeType: mimeType))
            if !queuedResults.isEmpty {
                return queuedResults.removeFirst()
            }
            return defaultResult
        }
        return try result.get()
    }
}
