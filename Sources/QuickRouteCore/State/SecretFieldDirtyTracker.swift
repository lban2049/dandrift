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

/// 凭据字段在设置页中的按需加载状态。
public enum SecretLoadState: Equatable, Sendable {
    /// 尚未触发 Keychain 读取（UI 展示安全占位，不主动弹框，也不在失焦时误覆盖原凭据）。
    case unloaded
    /// 已完成 Keychain 读取或保存同步（`baseline` 为已持久化归一化值，空字符串表示尚未配置）。
    case loaded(baseline: String)
    /// 读取 Keychain 遭遇异常（如 `errSecUserCanceled` / `errSecAuthFailed`），严禁将空值覆盖写回。
    case loadFailed(KeychainStoreError)

    /// 是否已完成加载。
    public var isLoaded: Bool {
        if case .loaded = self {
            return true
        }
        return false
    }

    /// 是否已加载且确认尚未配置（基线为空）。
    public var isLoadedEmpty: Bool {
        if case let .loaded(baseline) = self {
            return baseline.isEmpty
        }
        return false
    }

    /// 是否处于读取失败状态。
    public var isLoadFailed: Bool {
        if case .loadFailed = self {
            return true
        }
        return false
    }

    /// 若处于读取失败状态则返回对应错误。
    public var loadError: KeychainStoreError? {
        if case let .loadFailed(error) = self {
            return error
        }
        return nil
    }
}

/// 结合按需加载状态与基线对比的纯 Swift 单凭据状态机（用于保护未加载及授权失败凭据不被 `onDisappear` 误清空）。
public struct OnDemandSecretFieldState: Equatable, Sendable {
    /// 当前按需加载状态。
    public private(set) var loadState: SecretLoadState

    /// 归一化基线对比追踪器。
    public private(set) var tracker: SecretFieldDirtyTracker

    /// 创建未加载态的单凭据状态机。
    public init(loadState: SecretLoadState = .unloaded) {
        self.loadState = loadState
        if case let .loaded(baseline) = loadState {
            self.tracker = SecretFieldDirtyTracker(savedValue: baseline)
        } else {
            self.tracker = SecretFieldDirtyTracker(savedValue: "")
        }
    }

    /// 创建已加载基线的单凭据状态机。
    public init(savedValue: String) {
        let normalized = SecretFieldDirtyTracker.normalize(savedValue)
        self.loadState = .loaded(baseline: normalized)
        self.tracker = SecretFieldDirtyTracker(savedValue: normalized)
    }

    /// 使用纯内存缓存查询结果同步状态；命中时返回应回填的明文值，未缓存时保持当前状态不变并返回 `nil`。
    @discardableResult
    public mutating func applyCacheLookup(_ lookup: KeychainCacheLookup) -> String? {
        switch lookup {
        case let .hit(value):
            let normalized = SecretFieldDirtyTracker.normalize(value)
            loadState = .loaded(baseline: normalized)
            tracker.markSaved(normalized)
            return value
        case .knownMissing:
            loadState = .loaded(baseline: "")
            tracker.markSaved("")
            return ""
        case .notCached:
            return nil
        }
    }

    /// 应用按需读取 Keychain 的结果；成功时返回明文值（`.notFound` 返回 `""`），失败时转入 `.loadFailed` 并返回 `nil`。
    @discardableResult
    public mutating func applyLoadResult(_ result: KeychainReadResult) -> String? {
        switch result {
        case let .found(value):
            let normalized = SecretFieldDirtyTracker.normalize(value)
            loadState = .loaded(baseline: normalized)
            tracker.markSaved(normalized)
            return value
        case .notFound:
            loadState = .loaded(baseline: "")
            tracker.markSaved("")
            return ""
        case let .failed(error):
            loadState = .loadFailed(error)
            return nil
        }
    }

    /// 标记已成功将指定值写入 Keychain，推进基线并置为 `.loaded`。
    public mutating func markSaved(_ value: String) {
        let normalized = SecretFieldDirtyTracker.normalize(value)
        loadState = .loaded(baseline: normalized)
        tracker.markSaved(normalized)
    }

    /// 判断当前输入是否相对已保存基线存在未保存变更。
    ///
    /// - 未加载或加载失败时，仅当用户输入了非空新值才视为有未保存修改；清空回空字符串会自动消脏。
    /// - 已加载后，严格比对归一化输入与已保存基线（支持显式清空已保存凭据）。
    public func isDirty(currentValue: String) -> Bool {
        switch loadState {
        case .loaded:
            return tracker.isDirty(currentValue: currentValue)
        case .unloaded, .loadFailed:
            return !SecretFieldDirtyTracker.normalize(currentValue).isEmpty
        }
    }

    /// 判断是否允许向 Keychain 写回当前输入值（防止未加载占位或授权失败时用空字符串覆盖原凭据）。
    public func shouldPersist(currentValue: String) -> Bool {
        isDirty(currentValue: currentValue)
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

/// X 出口设置页按需加载与模式隔离凭据状态机。
public struct OnDemandXCredentialState: Equatable, Sendable {
    public var typefully: OnDemandSecretFieldState
    public var buffer: OnDemandSecretFieldState
    /// OAuth 授权状态（`.loaded(baseline: "authorized")` 表示已授权，`.loaded(baseline: "")` 表示未授权）。
    public private(set) var oauthStatus: SecretLoadState

    /// 创建默认全部未加载的 X 凭据状态机。
    public init(
        typefully: OnDemandSecretFieldState = OnDemandSecretFieldState(),
        buffer: OnDemandSecretFieldState = OnDemandSecretFieldState(),
        oauthStatus: SecretLoadState = .unloaded
    ) {
        self.typefully = typefully
        self.buffer = buffer
        self.oauthStatus = oauthStatus
    }

    /// 当前 OAuth 授权已知状态（未检查或读取失败时返回 `nil`）。
    public var hasOAuthCredentials: Bool? {
        switch oauthStatus {
        case let .loaded(baseline):
            return !baseline.isEmpty
        case .unloaded, .loadFailed:
            return nil
        }
    }

    /// 使用纯内存缓存更新 OAuth 状态，绝不触发系统读取。
    public mutating func applyOAuthCacheLookup(_ lookup: KeychainCacheLookup) {
        switch lookup {
        case let .hit(token):
            let trimmed = SecretFieldDirtyTracker.normalize(token)
            oauthStatus = .loaded(baseline: trimmed.isEmpty ? "" : "authorized")
        case .knownMissing:
            oauthStatus = .loaded(baseline: "")
        case .notCached:
            break
        }
    }

    /// 应用按需读取 OAuth Token 的结果。
    public mutating func applyOAuthStatusResult(_ result: KeychainReadResult) {
        switch result {
        case let .found(token):
            let trimmed = SecretFieldDirtyTracker.normalize(token)
            oauthStatus = .loaded(baseline: trimmed.isEmpty ? "" : "authorized")
        case .notFound:
            oauthStatus = .loaded(baseline: "")
        case let .failed(error):
            oauthStatus = .loadFailed(error)
        }
    }

    /// 标记 OAuth 登录授权成功。
    public mutating func markOAuthAuthorized() {
        oauthStatus = .loaded(baseline: "authorized")
    }

    /// 标记 OAuth 凭据已清除。
    public mutating func markOAuthCleared() {
        oauthStatus = .loaded(baseline: "")
    }

    /// 判断当前激活模式下是否存在未保存 API Key 修改。
    public func hasUnsavedSecretEdits(
        mode: XDestinationSettings.Mode,
        typefullyKey: String,
        bufferKey: String
    ) -> Bool {
        switch mode {
        case .typefullyAPI:
            return typefully.isDirty(currentValue: typefullyKey)
        case .bufferAPI:
            return buffer.isDirty(currentValue: bufferKey)
        case .webIntent, .oauth2PKCE:
            return false
        }
    }

    /// 判断 Typefully API Key 是否允许写回 Keychain。
    public func shouldPersistTypefully(currentValue: String) -> Bool {
        typefully.shouldPersist(currentValue: currentValue)
    }

    /// 判断 Buffer API Key 是否允许写回 Keychain。
    public func shouldPersistBuffer(currentValue: String) -> Bool {
        buffer.shouldPersist(currentValue: currentValue)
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

/// Cloudflare R2 图床设置页按需加载双凭据状态机。
public struct OnDemandMediaHostingCredentialState: Equatable, Sendable {
    public var accessKeyID: OnDemandSecretFieldState
    public var secretAccessKey: OnDemandSecretFieldState

    /// 创建默认未加载的 R2 双凭据状态机。
    public init(
        accessKeyID: OnDemandSecretFieldState = OnDemandSecretFieldState(),
        secretAccessKey: OnDemandSecretFieldState = OnDemandSecretFieldState()
    ) {
        self.accessKeyID = accessKeyID
        self.secretAccessKey = secretAccessKey
    }

    /// 任一凭据存在未保存修改时返回 `true`。
    public func hasUnsavedSecretEdits(accessKeyID currentAK: String, secretAccessKey currentSK: String) -> Bool {
        accessKeyID.isDirty(currentValue: currentAK)
            || secretAccessKey.isDirty(currentValue: currentSK)
    }

    /// 判断是否允许写回 Access Key ID。
    public func shouldPersistAccessKeyID(currentValue: String) -> Bool {
        accessKeyID.shouldPersist(currentValue: currentValue)
    }

    /// 判断是否允许写回 Secret Access Key。
    public func shouldPersistSecretAccessKey(currentValue: String) -> Bool {
        secretAccessKey.shouldPersist(currentValue: currentValue)
    }

    /// 按需更新已成功写回的凭据基线（传 `nil` 表示该字段本次未写回，保持原状态不变）。
    public mutating func markSaved(accessKeyID savedAK: String?, secretAccessKey savedSK: String?) {
        if let savedAK {
            accessKeyID.markSaved(savedAK)
        }
        if let savedSK {
            secretAccessKey.markSaved(savedSK)
        }
    }
}

/// 即刻设置页按需加载会话凭据（Access Token / Refresh Token）状态机。
public struct OnDemandJikeCredentialState: Equatable, Sendable {
    public var accessToken: OnDemandSecretFieldState
    public var refreshToken: OnDemandSecretFieldState

    /// 创建默认未加载的即刻凭据状态机。
    public init(
        accessToken: OnDemandSecretFieldState = OnDemandSecretFieldState(),
        refreshToken: OnDemandSecretFieldState = OnDemandSecretFieldState()
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
    }

    /// 当前会话登录已知状态（未检查或读取失败时返回 `nil`）。
    public var hasSessionCredentials: Bool? {
        switch accessToken.loadState {
        case let .loaded(baseline):
            return !baseline.isEmpty
        case .unloaded, .loadFailed:
            return nil
        }
    }

    /// 使用纯内存缓存更新 Access Token 状态，绝不触发系统读取。
    @discardableResult
    public mutating func applyAccessTokenCacheLookup(_ lookup: KeychainCacheLookup) -> String? {
        accessToken.applyCacheLookup(lookup)
    }

    /// 使用纯内存缓存更新 Refresh Token 状态，绝不触发系统读取。
    @discardableResult
    public mutating func applyRefreshTokenCacheLookup(_ lookup: KeychainCacheLookup) -> String? {
        refreshToken.applyCacheLookup(lookup)
    }

    /// 应用按需读取 Access Token 的结果。
    @discardableResult
    public mutating func applyAccessTokenLoadResult(_ result: KeychainReadResult) -> String? {
        accessToken.applyLoadResult(result)
    }

    /// 应用按需读取 Refresh Token 的结果。
    @discardableResult
    public mutating func applyRefreshTokenLoadResult(_ result: KeychainReadResult) -> String? {
        refreshToken.applyLoadResult(result)
    }

    /// 标记扫码登录或手动保存成功，同步推进双 Token 基线。
    public mutating func markSessionAuthorized(accessToken: String, refreshToken: String? = nil) {
        self.accessToken.markSaved(accessToken)
        if let refreshToken {
            self.refreshToken.markSaved(refreshToken)
        }
    }

    /// 标记已清除即刻登录态，双 Token 基线重置为空。
    public mutating func markSessionCleared() {
        accessToken.markSaved("")
        refreshToken.markSaved("")
    }

    /// 手动输入区是否存在未保存凭据修改。
    public func hasUnsavedManualTokenEdits(accessToken currentAccess: String, refreshToken currentRefresh: String) -> Bool {
        accessToken.isDirty(currentValue: currentAccess)
            || refreshToken.isDirty(currentValue: currentRefresh)
    }

    /// 判断是否允许向 Keychain 写回 Access Token。
    public func shouldPersistAccessToken(currentValue: String) -> Bool {
        accessToken.shouldPersist(currentValue: currentValue)
    }

    /// 判断是否允许向 Keychain 写回 Refresh Token。
    public func shouldPersistRefreshToken(currentValue: String) -> Bool {
        refreshToken.shouldPersist(currentValue: currentValue)
    }
}
