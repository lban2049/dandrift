import Foundation
import QuickRouteCore
import ServiceManagement

/// 基于 macOS 原生 `ServiceManagement` (`SMAppService.mainApp`) 的系统登录项生产实现。
///
/// 开发版（`com.quickroute.app.dev`）与正式版（`com.quickroute.app`）会由系统按各自 Bundle ID 与路径独立管理，
/// 且在非 `.app` Bundle 环境（如直接 `swift run`）下安全降级，不触发崩溃。
struct SystemLaunchAtLoginManager: LaunchAtLoginManaging {
    private let bundleURL: URL
    private let bundleIdentifier: String?

    init(
        bundleURL: URL = Bundle.main.bundleURL,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        self.bundleURL = bundleURL
        self.bundleIdentifier = bundleIdentifier
    }

    var isBundleEnvironmentSupported: Bool {
        LaunchAtLoginBundleSupport.isSupportedAppBundle(
            bundleURL: bundleURL,
            bundleIdentifier: bundleIdentifier
        )
    }

    func currentStatus() -> LaunchAtLoginStatus {
        guard isBundleEnvironmentSupported else {
            return .notFound
        }
        return Self.mapStatus(SMAppService.mainApp.status)
    }

    func register() throws {
        guard isBundleEnvironmentSupported else {
            throw LaunchAtLoginError.unsupportedEnvironment(
                reason: "当前为非 .app 应用包运行环境，无法注册系统登录项。"
            )
        }

        do {
            try SMAppService.mainApp.register()
        } catch {
            throw Self.mapRegisterError(error)
        }
    }

    func unregister() throws {
        guard isBundleEnvironmentSupported else {
            throw LaunchAtLoginError.unsupportedEnvironment(
                reason: "当前为非 .app 应用包运行环境，无法取消系统登录项。"
            )
        }

        do {
            try SMAppService.mainApp.unregister()
        } catch {
            throw Self.mapUnregisterError(error)
        }
    }

    @discardableResult
    func openSystemSettingsLoginItems() -> Bool {
        SMAppService.openSystemSettingsLoginItems()
        return true
    }

    private static func mapStatus(_ status: SMAppService.Status) -> LaunchAtLoginStatus {
        switch status {
        case .notRegistered:
            return .notRegistered
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notFound:
            return .notFound
        @unknown default:
            return .notFound
        }
    }

    private static func mapRegisterError(_ error: Error) -> LaunchAtLoginError {
        let nsError = error as NSError
        switch nsError.code {
        case Int(kSMErrorAlreadyRegistered):
            return .alreadyRegistered
        case Int(kSMErrorLaunchDeniedByUser):
            return .launchDeniedByUser
        case Int(kSMErrorInvalidSignature):
            return .registrationFailed(reason: "应用代码签名不满足系统登录项要求，请重新打包签名后重试。")
        case Int(kSMErrorJobNotFound):
            return .registrationFailed(reason: "系统未找到当前应用包，请确认应用位置有效。")
        default:
            return .registrationFailed(reason: nsError.localizedDescription)
        }
    }

    private static func mapUnregisterError(_ error: Error) -> LaunchAtLoginError {
        let nsError = error as NSError
        switch nsError.code {
        case Int(kSMErrorJobNotFound):
            return .jobNotFound
        default:
            return .unregistrationFailed(reason: nsError.localizedDescription)
        }
    }
}
