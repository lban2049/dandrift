import Foundation

/// Keychain 凭据存储抽象协议，用于隔离系统钥匙串并支持单测注入内存实现。
public protocol KeychainStoring: Sendable {
    /// 写入或更新指定键对应的敏感字符串值。
    func set(_ value: String, forKey key: String) throws

    /// 读取指定键对应的敏感字符串值；不存在时返回 `nil`。
    func get(forKey key: String) throws -> String?

    /// 删除指定键对应的凭据记录。
    func delete(forKey key: String) throws
}
