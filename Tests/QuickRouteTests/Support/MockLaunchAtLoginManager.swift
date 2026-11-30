import Foundation
import QuickRouteCore

/// `LaunchAtLoginManaging` 内存隔离测试替身，严禁触发真实 `SMAppService.mainApp` 或修改本机系统登录项。
final class MockLaunchAtLoginManager: LaunchAtLoginManaging, @unchecked Sendable {
    private let lock = NSLock()

    private var _isBundleEnvironmentSupported: Bool
    private var _status: LaunchAtLoginStatus
    private var _registerHandler: (@Sendable (inout LaunchAtLoginStatus) throws -> Void)?
    private var _unregisterHandler: (@Sendable (inout LaunchAtLoginStatus) throws -> Void)?
    private var _openSettingsResult: Bool

    private var _registerCallCount = 0
    private var _unregisterCallCount = 0
    private var _openSystemSettingsCallCount = 0
    private var _statusQueryCallCount = 0

    init(
        isBundleEnvironmentSupported: Bool = true,
        initialStatus: LaunchAtLoginStatus = .notRegistered,
        openSettingsResult: Bool = true
    ) {
        self._isBundleEnvironmentSupported = isBundleEnvironmentSupported
        self._status = initialStatus
        self._openSettingsResult = openSettingsResult
    }

    var isBundleEnvironmentSupported: Bool {
        lock.withLock { _isBundleEnvironmentSupported }
    }

    var registerCallCount: Int {
        lock.withLock { _registerCallCount }
    }

    var unregisterCallCount: Int {
        lock.withLock { _unregisterCallCount }
    }

    var openSystemSettingsCallCount: Int {
        lock.withLock { _openSystemSettingsCallCount }
    }

    var statusQueryCallCount: Int {
        lock.withLock { _statusQueryCallCount }
    }

    func setStatus(_ newStatus: LaunchAtLoginStatus) {
        lock.withLock {
            _status = newStatus
        }
    }

    func setBundleEnvironmentSupported(_ supported: Bool) {
        lock.withLock {
            _isBundleEnvironmentSupported = supported
        }
    }

    func setOpenSettingsResult(_ result: Bool) {
        lock.withLock {
            _openSettingsResult = result
        }
    }

    func setRegisterHandler(_ handler: (@Sendable (inout LaunchAtLoginStatus) throws -> Void)?) {
        lock.withLock {
            _registerHandler = handler
        }
    }

    func setUnregisterHandler(_ handler: (@Sendable (inout LaunchAtLoginStatus) throws -> Void)?) {
        lock.withLock {
            _unregisterHandler = handler
        }
    }

    func currentStatus() -> LaunchAtLoginStatus {
        lock.withLock {
            _statusQueryCallCount += 1
            return _status
        }
    }

    func register() throws {
        try lock.withLock {
            _registerCallCount += 1
            if let handler = _registerHandler {
                try handler(&_status)
                return
            }
            if _status == .enabled {
                throw LaunchAtLoginError.alreadyRegistered
            }
            _status = .enabled
        }
    }

    func unregister() throws {
        try lock.withLock {
            _unregisterCallCount += 1
            if let handler = _unregisterHandler {
                try handler(&_status)
                return
            }
            if _status == .notRegistered {
                throw LaunchAtLoginError.jobNotFound
            }
            _status = .notRegistered
        }
    }

    @discardableResult
    func openSystemSettingsLoginItems() -> Bool {
        lock.withLock {
            _openSystemSettingsCallCount += 1
            return _openSettingsResult
        }
    }
}
