import Foundation

/// 系统登录项（开机自启动）当前注册状态，纯 Swift 镜像 `SMAppService.Status`。
public enum LaunchAtLoginStatus: String, Codable, Equatable, Sendable {
    /// 尚未注册为登录项，或已被取消注册。
    case notRegistered
    /// 已成功注册且允许随系统登录自动启动。
    case enabled
    /// 已注册但需用户在「系统设置 → 通用 → 登录项」中手动批准（或用户曾在系统设置关闭授权）。
    case requiresApproval
    /// 未找到对应服务（例如非 `.app` Bundle 环境或 Bundle/签名状态不可用）。
    case notFound

    /// 用于设置页状态胶囊展示的简明中文标签。
    public var displayLabel: String {
        switch self {
        case .notRegistered:
            return "未开启"
        case .enabled:
            return "已开启"
        case .requiresApproval:
            return "需系统批准"
        case .notFound:
            return "不可用"
        }
    }
}

/// 开机自启动注册与同步过程中可能发生的标准化错误。
public enum LaunchAtLoginError: Error, LocalizedError, Equatable, Sendable {
    /// 当前进程未运行在受支持的 `.app` Bundle 环境中（例如直接通过 `swift run` 启动）。
    case unsupportedEnvironment(reason: String)
    /// 系统登录项已处于注册状态（幂等场景）。
    case alreadyRegistered
    /// 用户在系统设置中拒绝或尚未批准该登录项。
    case launchDeniedByUser
    /// 系统未找到待取消的登录项任务（幂等场景）。
    case jobNotFound
    /// 向系统注册登录项失败。
    case registrationFailed(reason: String)
    /// 从系统取消注册登录项失败。
    case unregistrationFailed(reason: String)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedEnvironment(reason):
            return reason
        case .alreadyRegistered:
            return "应用已注册为开机自启动。"
        case .launchDeniedByUser:
            return "需要在「系统设置 → 通用 → 登录项」中批准后才能生效。"
        case .jobNotFound:
            return "当前未在系统登录项中注册。"
        case let .registrationFailed(reason):
            return reason
        case let .unregistrationFailed(reason):
            return reason
        }
    }
}

/// 开机自启动 `.app` Bundle 运行环境检测工具。
public enum LaunchAtLoginBundleSupport: Sendable {
    /// 判断指定 Bundle 路径与 Bundle Identifier 是否满足系统登录项注册前提。
    ///
    /// - Parameters:
    ///   - bundleURL: 当前进程的主 Bundle URL（通常为 `Bundle.main.bundleURL`）。
    ///   - bundleIdentifier: 当前进程的主 Bundle Identifier。
    /// - Returns: 仅当运行于 `.app` 应用包且具备非空 Bundle Identifier 时返回 `true`。
    public static func isSupportedAppBundle(bundleURL: URL, bundleIdentifier: String?) -> Bool {
        let hasAppExtension = bundleURL.pathExtension.lowercased() == "app"
        let hasValidBundleID = !(bundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty ?? true)
        return hasAppExtension && hasValidBundleID
    }

    /// 检查当前运行进程是否处于合法 `.app` Bundle 中。
    public static var isCurrentProcessSupportedAppBundle: Bool {
        isSupportedAppBundle(
            bundleURL: Bundle.main.bundleURL,
            bundleIdentifier: Bundle.main.bundleIdentifier
        )
    }
}

/// 开机自启动管理抽象协议，用于在测试中彻底隔离 `ServiceManagement` (`SMAppService.mainApp`)。
public protocol LaunchAtLoginManaging: Sendable {
    /// 当前运行环境是否支持注册系统登录项（如 `.app` Bundle 校验）。
    var isBundleEnvironmentSupported: Bool { get }

    /// 查询系统当前登录项注册状态。
    func currentStatus() -> LaunchAtLoginStatus

    /// 将当前应用注册为登录时自动启动。
    func register() throws

    /// 从系统登录项中移除当前应用。
    func unregister() throws

    /// 打开 macOS「系统设置 → 通用 → 登录项」界面以供用户批准或核对状态。
    @discardableResult
    func openSystemSettingsLoginItems() -> Bool
}
