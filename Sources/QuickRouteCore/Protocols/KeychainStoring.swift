import Foundation

/// Keychain 凭据读取结果：严格区分“存在值”、“键不存在”与“读取/授权失败”。
public enum KeychainReadResult: Equatable, Sendable {
    /// 读取成功且存在凭据值。
    case found(String)
    /// 键不存在（未配置）。
    case notFound
    /// 读取或系统钥匙串授权失败（绝不可视作未配置）。
    case failed(KeychainStoreError)

    /// 成功读取到的凭据值；不存在或失败时返回 `nil`。
    public var value: String? {
        if case let .found(secret) = self {
            return secret
        }
        return nil
    }

    /// 读取失败时返回对应的 `KeychainStoreError`。
    public var error: KeychainStoreError? {
        if case let .failed(error) = self {
            return error
        }
        return nil
    }
}

/// Keychain 进程内缓存查询结果（纯内存查询，绝不触发底层钥匙串系统读取或授权弹窗）。
public enum KeychainCacheLookup: Equatable, Sendable {
    /// 内存缓存命中有效值。
    case hit(String)
    /// 内存缓存已确认该键在 Vault 与旧记录中均不存在。
    case knownMissing
    /// Vault 尚未加载或该键尚未核查旧记录，需按需读取。
    case notCached
}

/// Keychain 凭据存储抽象协议，用于隔离系统钥匙串并支持单测注入内存实现。
public protocol KeychainStoring: Sendable {
    /// 写入或更新指定键对应的敏感字符串值。
    func set(_ value: String, forKey key: String) throws

    /// 读取指定键对应的敏感字符串值；不存在时返回 `nil`，读取或授权失败时抛出错误。
    func get(forKey key: String) throws -> String?

    /// 删除指定键对应的凭据记录。
    func delete(forKey key: String) throws
}

public extension KeychainStoring {
    /// 读取指定键的详细状态，严格区分“未配置（`notFound`）”与“读取/授权异常（`failed`）”。
    func readResult(forKey key: String) -> KeychainReadResult {
        do {
            if let value = try get(forKey: key) {
                return .found(value)
            }
            return .notFound
        } catch let error as KeychainStoreError {
            return .failed(error)
        } catch {
            return .failed(.operationFailed(error.localizedDescription))
        }
    }
}
