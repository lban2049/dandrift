import Foundation

/// 为每个单元测试提供隔离的临时目录，并在作用域结束时自动清理。
final class TestTempDirectory: Sendable {
    let url: URL

    init(prefix: String = "quickroute-test") throws {
        let base = FileManager.default.temporaryDirectory
        let uniqueName = "\(prefix)-\(UUID().uuidString)"
        let directoryURL = base.appendingPathComponent(uniqueName, isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        self.url = directoryURL
    }

    func subdirectory(_ name: String, create: Bool = true) throws -> URL {
        let sub = url.appendingPathComponent(name, isDirectory: true)
        if create {
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        }
        return sub
    }

    func fileURL(named name: String) -> URL {
        url.appendingPathComponent(name, isDirectory: false)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: url)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
