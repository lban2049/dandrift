import Foundation

/// 纯 Swift 的设置页单凭据基线对比追踪器（严禁依赖 AppKit / SwiftUI）。
///
/// 通过记录已写入 Keychain 的归一化基线值，替代在 SwiftUI `.onChange` 中盲目置 `true` 的布尔标志，
/// 从根本上避免 `.onAppear` 从 Keychain 回填已存凭据时误触发「有未保存凭据修改」提示，
/// 并在用户把输入框改回与原已保存基线一致时自动消去脏状态。
public struct SecretFieldDirtyTracker: Equatable, Sendable {
    /// 已持久化到 Keychain 的归一化基线值。
    public private(set) var savedBaseline: String

    /// 创建单凭据脏状态追踪器。
    public init(savedValue: String = "") {
        self.savedBaseline = Self.normalize(savedValue)
    }

    /// 对输入凭据执行与持久化一致的首尾空白归一化。
    public static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 将当前已持久化值设为新的基线（初始化、从 Keychain 同步或保存成功后调用）。
    public mutating func markSaved(_ value: String) {
        savedBaseline = Self.normalize(value)
    }

    /// 判断当前输入值相对已保存基线是否存在未保存修改。
    public func isDirty(currentValue: String) -> Bool {
        Self.normalize(currentValue) != savedBaseline
    }
}

/// X 出口设置页多模式 API Key 脏状态追踪器。
public struct XCredentialDirtyState: Equatable, Sendable {
    public private(set) var typefullyTracker: SecretFieldDirtyTracker
    public private(set) var bufferTracker: SecretFieldDirtyTracker

    /// 创建 X 出口凭据脏状态追踪器。
    public init(savedTypefullyKey: String = "", savedBufferKey: String = "") {
        self.typefullyTracker = SecretFieldDirtyTracker(savedValue: savedTypefullyKey)
        self.bufferTracker = SecretFieldDirtyTracker(savedValue: savedBufferKey)
    }

    /// 从 Keychain 同步 Typefully 与 Buffer 的已保存基线。
    public mutating func syncFromKeychain(typefullyKey: String, bufferKey: String) {
        typefullyTracker.markSaved(typefullyKey)
        bufferTracker.markSaved(bufferKey)
    }

    /// 标记 Typefully API Key 已成功写入 Keychain。
    public mutating func markTypefullySaved(_ value: String) {
        typefullyTracker.markSaved(value)
    }

    /// 标记 Buffer API Key 已成功写入 Keychain。
    public mutating func markBufferSaved(_ value: String) {
        bufferTracker.markSaved(value)
    }

    /// 判断 Typefully API Key 是否相对基线有未保存修改。
    public func isTypefullyDirty(currentValue: String) -> Bool {
        typefullyTracker.isDirty(currentValue: currentValue)
    }

    /// 判断 Buffer API Key 是否相对基线有未保存修改。
    public func isBufferDirty(currentValue: String) -> Bool {
        bufferTracker.isDirty(currentValue: currentValue)
    }

    /// 仅当当前激活发送模式存在未保存 API Key 变更时返回 `true`。
    public func hasUnsavedSecretEdits(
        mode: XDestinationSettings.Mode,
        typefullyKey: String,
        bufferKey: String
    ) -> Bool {
        switch mode {
        case .typefullyAPI:
            return isTypefullyDirty(currentValue: typefullyKey)
        case .bufferAPI:
            return isBufferDirty(currentValue: bufferKey)
        case .webIntent, .oauth2PKCE:
            return false
        }
    }
}

/// Cloudflare R2 图床设置页双凭据（Access Key ID 与 Secret Access Key）脏状态追踪器。
public struct MediaHostingSecretDirtyState: Equatable, Sendable {
    public private(set) var accessKeyIDTracker: SecretFieldDirtyTracker
    public private(set) var secretAccessKeyTracker: SecretFieldDirtyTracker

    /// 创建 R2 图床凭据脏状态追踪器。
    public init(savedAccessKeyID: String = "", savedSecretAccessKey: String = "") {
        self.accessKeyIDTracker = SecretFieldDirtyTracker(savedValue: savedAccessKeyID)
        self.secretAccessKeyTracker = SecretFieldDirtyTracker(savedValue: savedSecretAccessKey)
    }

    /// 标记 R2 双凭据已成功写入 Keychain 或与 Keychain 完成同步。
    public mutating func markSaved(accessKeyID: String, secretAccessKey: String) {
        accessKeyIDTracker.markSaved(accessKeyID)
        secretAccessKeyTracker.markSaved(secretAccessKey)
    }

    /// 任一凭据与已保存基线不同即返回 `true`。
    public func hasUnsavedSecretEdits(accessKeyID: String, secretAccessKey: String) -> Bool {
        accessKeyIDTracker.isDirty(currentValue: accessKeyID)
            || secretAccessKeyTracker.isDirty(currentValue: secretAccessKey)
    }
}
