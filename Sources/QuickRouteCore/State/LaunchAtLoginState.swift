import Foundation
import Observation

/// 纯 Swift 的开机自启动协调状态机（严禁依赖 AppKit、SwiftUI 或 ServiceManagement）。
///
/// 设计职责：
/// - 以注入的 `LaunchAtLoginManaging` 返回的系统状态作为运行时权威真相源；
/// - 管理开关展示态（`isToggleOn`）、配置文件同步标记（`persistedLaunchAtLoginFlag`）与用户批准引导；
/// - 在注册/取消注册抛错或遇到非 `.app` Bundle 环境时自动回滚至系统真实状态并暴露清晰错误提示。
@MainActor
@Observable
public final class LaunchAtLoginState {
    /// 当前系统登录项状态。
    public private(set) var status: LaunchAtLoginStatus

    /// 当前进程是否处于受支持的 `.app` Bundle 环境中。
    public private(set) var isBundleEnvironmentSupported: Bool

    /// 最近一次操作失败或打开系统设置失败时的可读错误提示。
    public private(set) var errorMessage: String?

    private let manager: any LaunchAtLoginManaging

    /// 设置页开关应展示的勾选状态：已开启或已登记待批准均视为开启意图（允许用户在待批准态主动关闭以取消注册）。
    public var isToggleOn: Bool {
        status == .enabled || status == .requiresApproval
    }

    /// 应同步写入 `AppSettings.launchAtLogin` 的布尔状态（仅当系统真实生效为 `.enabled` 时为 `true`）。
    public var persistedLaunchAtLoginFlag: Bool {
        status == .enabled
    }

    /// 当前是否需要用户在「系统设置 → 通用 → 登录项」中手动批准。
    public var requiresUserApproval: Bool {
        status == .requiresApproval
    }

    /// 供设置页状态胶囊展示的简明状态文本。
    public var statusBadgeText: String {
        if !isBundleEnvironmentSupported {
            return "非应用包环境"
        }
        return status.displayLabel
    }

    /// 根据当前状态与环境给出的上下文指引文案；常规 `.enabled`/`.notRegistered` 时为 `nil`。
    public var guidanceMessage: String? {
        if !isBundleEnvironmentSupported {
            return "当前为非 .app 应用包运行环境（如直接通过 swift run 启动），无法注册系统登录项；请构建并运行 Dandrift.app 或 Dandrift-Dev.app。"
        }
        switch status {
        case .requiresApproval:
            return "已在系统登记登录项，但需要在「系统设置 → 通用 → 登录项」中批准后才能开机自启动。"
        case .notFound:
            return "系统未找到当前应用的登录项服务（notFound），请确认应用位于常规目录且签名完整后重试。"
        case .enabled, .notRegistered:
            return nil
        }
    }

    /// 创建开机自启动状态机并立即同步一次系统登录项状态。
    public init(manager: any LaunchAtLoginManaging) {
        self.manager = manager
        self.isBundleEnvironmentSupported = manager.isBundleEnvironmentSupported
        self.status = manager.currentStatus()
        self.errorMessage = nil
    }

    /// 主动从系统刷新最新登录项状态并清除已过期的错误提示。
    @discardableResult
    public func refresh() -> LaunchAtLoginStatus {
        isBundleEnvironmentSupported = manager.isBundleEnvironmentSupported
        let latest = manager.currentStatus()
        status = latest
        errorMessage = nil
        return latest
    }

    /// 切换开机自启动状态；失败时回滚至系统真实状态并设置可读错误提示。
    /// - Returns: 操作是否按预期达成目标状态。
    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Bool {
        isBundleEnvironmentSupported = manager.isBundleEnvironmentSupported

        guard isBundleEnvironmentSupported else {
            status = manager.currentStatus()
            errorMessage = enabled
                ? "当前为非 .app 应用包运行环境（如 swift run），无法注册开机自启动；请运行打包后的 .app 应用。"
                : "当前为非 .app 应用包运行环境（如 swift run），无法修改系统登录项。"
            return false
        }

        if enabled {
            return enableLaunchAtLogin()
        } else {
            return disableLaunchAtLogin()
        }
    }

    /// 打开 macOS「系统设置 → 通用 → 登录项」页面。
    @discardableResult
    public func openSystemSettingsLoginItems() -> Bool {
        let opened = manager.openSystemSettingsLoginItems()
        if !opened {
            errorMessage = "无法打开系统设置「登录项」页面，请手动前往「系统设置 → 通用 → 登录项」。"
        }
        return opened
    }

    /// 清除当前展示的错误提示。
    public func clearError() {
        errorMessage = nil
    }

    /// 将当前系统真实状态同步到 `AppSettings.launchAtLogin`，仅在发生变更时返回 `true`。
    @discardableResult
    public func syncSettingsIfNeeded(_ settings: inout AppSettings) -> Bool {
        let targetFlag = persistedLaunchAtLoginFlag
        guard settings.launchAtLogin != targetFlag else {
            return false
        }
        settings.launchAtLogin = targetFlag
        return true
    }

    // MARK: - Private

    private func enableLaunchAtLogin() -> Bool {
        let current = manager.currentStatus()
        if current == .enabled {
            status = .enabled
            errorMessage = nil
            return true
        }

        do {
            try manager.register()
            let updated = manager.currentStatus()
            status = updated
            switch updated {
            case .enabled, .requiresApproval:
                errorMessage = nil
                return true
            case .notFound:
                errorMessage = "系统未找到应用登录项服务（notFound），无法开启开机自启动。"
                return false
            case .notRegistered:
                errorMessage = "登录项注册未生效，请检查系统登录项设置后重试。"
                return false
            }
        } catch {
            let updated = manager.currentStatus()
            status = updated

            if updated == .enabled {
                errorMessage = nil
                return true
            }
            if updated == .requiresApproval {
                errorMessage = nil
                return false
            }

            errorMessage = "开启开机自启动失败：\(Self.describeError(error))"
            return false
        }
    }

    private func disableLaunchAtLogin() -> Bool {
        let current = manager.currentStatus()
        if current == .notRegistered {
            status = .notRegistered
            errorMessage = nil
            return true
        }

        do {
            try manager.unregister()
            let updated = manager.currentStatus()
            status = updated
            if updated == .notRegistered {
                errorMessage = nil
                return true
            }
            errorMessage = "关闭开机自启动后系统状态仍为「\(updated.displayLabel)」，请前往系统设置确认。"
            return false
        } catch {
            let updated = manager.currentStatus()
            status = updated

            if updated == .notRegistered {
                errorMessage = nil
                return true
            }

            errorMessage = "关闭开机自启动失败：\(Self.describeError(error))"
            return false
        }
    }

    private static func describeError(_ error: Error) -> String {
        if let launchError = error as? LaunchAtLoginError,
           let description = launchError.errorDescription,
           !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return description
        }
        let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? "系统服务调用失败" : message
    }
}
