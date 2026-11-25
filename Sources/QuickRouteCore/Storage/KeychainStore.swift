import Foundation
import Security

/// Keychain 操作错误。
public enum KeychainStoreError: Error, Equatable, Sendable, LocalizedError {
    /// 字符串无法编码或解码为 UTF-8 数据。
    case encodingFailed
    /// 系统 Security 框架返回非预期状态码。
    case unexpectedStatus(OSStatus)
    /// 钥匙串返回了非预期数据类型。
    case unexpectedItemData

    /// 面向用户的错误描述。
    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "钥匙串凭据 UTF-8 编码或解码失败。"
        case let .unexpectedStatus(status):
            return "钥匙串操作失败（OSStatus: \(status)）。"
        case .unexpectedItemData:
            return "钥匙串返回了无效的数据格式。"
        }
    }
}

/// 基于 macOS `Security.framework` 的系统 Keychain 存储实现。
///
/// 生产环境通过此类型安全保存 API Key、Webhook URL 与 OAuth Token；
/// 自动化测试通过 `KeychainStoring` 协议注入内存替身以隔离系统钥匙串。
public final class KeychainStore: KeychainStoring, Sendable {
    /// 写入系统钥匙串时使用的 `kSecAttrService` 服务标识。
    public let service: String

    /// 创建系统 Keychain 存储实例。
    /// - Parameter service: 钥匙串服务标识，默认按当前 `QuickRouteEnvironment` 自动隔离。
    public init(service: String = QuickRouteEnvironment.current.keychainService) {
        self.service = service
    }

    /// 写入或更新指定键对应的敏感字符串。
    public func set(_ value: String, forKey key: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainStoreError.encodingFailed
        }

        let query = baseQuery(forKey: key)
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus != errSecItemNotFound {
            throw KeychainStoreError.unexpectedStatus(updateStatus)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(addStatus)
        }
    }

    /// 读取指定键对应的敏感字符串；若不存在返回 `nil`。
    public func get(forKey key: String) throws -> String? {
        var query = baseQuery(forKey: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }

        guard status == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(status)
        }

        guard let data = result as? Data else {
            throw KeychainStoreError.unexpectedItemData
        }

        guard let string = String(data: data, encoding: .utf8) else {
            throw KeychainStoreError.encodingFailed
        }

        return string
    }

    /// 删除指定键对应的钥匙串记录（不存在时幂等返回）。
    public func delete(forKey key: String) throws {
        let query = baseQuery(forKey: key)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }

    private func baseQuery(forKey key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
    }
}
