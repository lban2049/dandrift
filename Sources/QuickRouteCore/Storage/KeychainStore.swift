import Foundation
import Security

/// Keychain 操作错误。
public enum KeychainStoreError: Error, Equatable, Sendable, LocalizedError {
    /// 字符串无法编码或解码为 UTF-8 数据。
    case encodingFailed
    /// 系统 Security 框架返回非预期状态码。
    case unexpectedStatus(OSStatus)
    /// 钥匙串返回了非预期数据类型或损坏的 Vault 数据。
    case unexpectedItemData
    /// 其他底层操作失败描述。
    case operationFailed(String)

    /// 是否属于系统钥匙串授权取消或访问被拒（如 `errSecUserCanceled` / `errSecAuthFailed`）。
    public var isAuthorizationDenied: Bool {
        switch self {
        case let .unexpectedStatus(status):
            return status == errSecUserCanceled
                || status == errSecAuthFailed
                || status == errSecInteractionNotAllowed
        default:
            return false
        }
    }

    /// 面向用户的安全错误描述（绝不包含敏感凭据原文）。
    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "钥匙串凭据 UTF-8 编码或解码失败。"
        case let .unexpectedStatus(status):
            if status == errSecUserCanceled {
                return "钥匙串授权已取消（OSStatus: \(status)），原凭据未做改动。"
            }
            if status == errSecAuthFailed || status == errSecInteractionNotAllowed {
                return "钥匙串访问未获授权（OSStatus: \(status)），请允许访问或解锁钥匙串后重试。"
            }
            return "钥匙串操作失败（OSStatus: \(status)）。"
        case .unexpectedItemData:
            return "钥匙串返回了无效的数据格式。"
        case let .operationFailed(reason):
            return "钥匙串操作失败：\(reason)"
        }
    }
}

/// 底层 Keychain 项读写后端协议，用于将 `Security.framework` 与单测内存替身解耦。
public protocol KeychainBackend: Sendable {
    /// 读取指定 `service` 与 `account` 对应的原始二进制数据；不存在时返回 `nil`。
    func loadData(service: String, account: String) throws -> Data?

    /// 写入或更新指定 `service` 与 `account` 对应的原始二进制数据。
    func saveData(_ data: Data, service: String, account: String) throws

    /// 删除指定 `service` 与 `account` 对应的钥匙串记录（不存在时幂等返回）。
    func deleteData(service: String, account: String) throws
}

/// 基于 macOS `Security.framework`（`kSecClassGenericPassword`）的系统钥匙串后端实现。
public struct SecurityKeychainBackend: KeychainBackend, Sendable {
    public init() {}

    public func loadData(service: String, account: String) throws -> Data? {
        var query = baseQuery(service: service, account: account)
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

        return data
    }

    public func saveData(_ data: Data, service: String, account: String) throws {
        let query = baseQuery(service: service, account: account)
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

    public func deleteData(service: String, account: String) throws {
        let query = baseQuery(service: service, account: account)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }

    private func baseQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}

/// 基于单条 Vault 聚合与进程内内存缓存的系统 Keychain 存储实现。
///
/// 设计要点：
/// 1. 同一 `service`（按 `QuickRouteEnvironment` 隔离）下将所有密钥序列化为单个 JSON 字典存入主 Vault 记录，
///    将传统多键多 ACL 弹窗收敛为单条主记录访问；
/// 2. 首次读取 Vault 后缓存在 `NSLock` 保护的内存字典中，同生命周期内后续访问直接命中内存；
/// 3. 读取尚未入库的键时，按需惰性查询旧版单键记录并自动合入 Vault 后清理旧条目，避免启动全量枚举弹窗；
/// 4. 授权取消/拒绝（如 `errSecUserCanceled` / `errSecAuthFailed`）直接透传错误且不污染缓存或覆盖 Vault。
public final class KeychainStore: KeychainStoring, @unchecked Sendable {
    /// 主 Vault 记录使用的默认 `kSecAttrAccount` 标识。
    public static let defaultVaultAccount = "quickroute.vault.secrets.v1"

    /// 写入系统钥匙串时使用的 `kSecAttrService` 服务标识。
    public let service: String

    /// 单条主 Vault 记录使用的 `kSecAttrAccount` 键名。
    public let vaultAccount: String

    private let backend: any KeychainBackend
    private let lock = NSLock()
    private var cachedSecrets: [String: String]?
    private var vaultExistsInBackend = false
    private var checkedLegacyKeys: Set<String> = []

    /// 创建 Keychain 存储实例。
    /// - Parameters:
    ///   - service: 钥匙串服务标识，默认按当前 `QuickRouteEnvironment` 自动隔离。
    ///   - vaultAccount: 聚合主 Vault 记录的账户键名，默认 `quickroute.vault.secrets.v1`。
    ///   - backend: 底层后端实现（生产默认 `SecurityKeychainBackend`，单测注入内存后端替身）。
    public init(
        service: String = QuickRouteEnvironment.current.keychainService,
        vaultAccount: String = KeychainStore.defaultVaultAccount,
        backend: any KeychainBackend = SecurityKeychainBackend()
    ) {
        self.service = service
        self.vaultAccount = vaultAccount
        self.backend = backend
    }

    /// 仅查询当前进程内已加载的内存缓存，绝不触发底层钥匙串系统读取或授权弹窗。
    public func cacheLookup(forKey key: String) -> KeychainCacheLookup {
        guard key != vaultAccount else {
            return .knownMissing
        }
        return lock.withLock {
            guard let cachedSecrets else {
                return .notCached
            }
            if let value = cachedSecrets[key] {
                return .hit(value)
            }
            if checkedLegacyKeys.contains(key) {
                return .knownMissing
            }
            return .notCached
        }
    }

    /// 写入或更新指定键对应的敏感字符串，并同步刷新内存缓存与主 Vault 记录。
    public func set(_ value: String, forKey key: String) throws {
        guard key != vaultAccount else {
            throw KeychainStoreError.unexpectedItemData
        }

        try lock.withLock {
            var vault = try loadVaultLocked()
            if vaultExistsInBackend && vault[key] == value {
                checkedLegacyKeys.insert(key)
                return
            }

            vault[key] = value
            try persistVaultLocked(vault)
            checkedLegacyKeys.insert(key)
            // 若存在同名旧版独立条目则一并清理，防止后续删键后复活旧值。
            try? backend.deleteData(service: service, account: key)
        }
    }

    /// 读取指定键对应的敏感字符串；若 Vault 尚未包含该键，按需惰性迁移同名旧版独立条目。
    public func get(forKey key: String) throws -> String? {
        guard key != vaultAccount else {
            throw KeychainStoreError.unexpectedItemData
        }

        return try lock.withLock {
            var vault = try loadVaultLocked()
            if let cachedValue = vault[key] {
                return cachedValue
            }
            if checkedLegacyKeys.contains(key) {
                return nil
            }

            guard let legacyData = try backend.loadData(service: service, account: key) else {
                checkedLegacyKeys.insert(key)
                return nil
            }

            guard let legacyString = String(data: legacyData, encoding: .utf8) else {
                throw KeychainStoreError.encodingFailed
            }

            vault[key] = legacyString
            try persistVaultLocked(vault)
            checkedLegacyKeys.insert(key)
            try? backend.deleteData(service: service, account: key)
            return legacyString
        }
    }

    /// 删除指定键对应的钥匙串记录（同步清理内存缓存、主 Vault 与未迁移旧条目）。
    public func delete(forKey key: String) throws {
        guard key != vaultAccount else {
            throw KeychainStoreError.unexpectedItemData
        }

        try lock.withLock {
            var vault = try loadVaultLocked()
            if vault.removeValue(forKey: key) != nil {
                try persistVaultLocked(vault)
            }

            if !checkedLegacyKeys.contains(key) {
                try backend.deleteData(service: service, account: key)
                checkedLegacyKeys.insert(key)
            }
        }
    }

    // MARK: - Locked Vault Helpers

    private func loadVaultLocked() throws -> [String: String] {
        if let cachedSecrets {
            return cachedSecrets
        }

        guard let data = try backend.loadData(service: service, account: vaultAccount) else {
            cachedSecrets = [:]
            vaultExistsInBackend = false
            return [:]
        }

        let decoded: [String: String]
        do {
            decoded = try JSONDecoder().decode([String: String].self, from: data)
        } catch {
            throw KeychainStoreError.unexpectedItemData
        }

        cachedSecrets = decoded
        vaultExistsInBackend = true
        return decoded
    }

    private func persistVaultLocked(_ secrets: [String: String]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        let data: Data
        do {
            data = try encoder.encode(secrets)
        } catch {
            throw KeychainStoreError.encodingFailed
        }

        try backend.saveData(data, service: service, account: vaultAccount)
        cachedSecrets = secrets
        vaultExistsInBackend = true
    }
}
