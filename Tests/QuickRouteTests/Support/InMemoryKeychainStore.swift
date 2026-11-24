import Foundation
import QuickRouteCore

/// 线程安全的内存 Keychain 测试替身，用于替代系统钥匙串完成无副作用单测。
final class InMemoryKeychainStore: KeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    init(initialValues: [String: String] = [:]) {
        self.storage = initialValues
    }

    func set(_ value: String, forKey key: String) throws {
        lock.withLock {
            storage[key] = value
        }
    }

    func get(forKey key: String) throws -> String? {
        lock.withLock {
            storage[key]
        }
    }

    func delete(forKey key: String) throws {
        lock.withLock {
            _ = storage.removeValue(forKey: key)
        }
    }

    var allStoredValues: [String: String] {
        lock.withLock {
            storage
        }
    }
}
