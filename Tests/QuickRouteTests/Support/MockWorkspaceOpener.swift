import Foundation
import QuickRouteCore

/// `WorkspaceOpening` 测试替身，记录所有尝试打开的 URL 并可配置返回成功或失败。
final class MockWorkspaceOpener: WorkspaceOpening, @unchecked Sendable {
    private let lock = NSLock()
    private var _openedURLs: [URL] = []
    private var _shouldSucceed: Bool

    init(shouldSucceed: Bool = true) {
        self._shouldSucceed = shouldSucceed
    }

    var openedURLs: [URL] {
        lock.withLock { _openedURLs }
    }

    var shouldSucceed: Bool {
        get { lock.withLock { _shouldSucceed } }
        set { lock.withLock { _shouldSucceed = newValue } }
    }

    @discardableResult
    func open(_ url: URL) -> Bool {
        lock.withLock {
            _openedURLs.append(url)
            return _shouldSucceed
        }
    }
}
