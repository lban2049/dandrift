import AppKit
import CoreGraphics
import Foundation
import Observation

/// 系统权限状态管理器，负责检测并引导授予「屏幕录制」权限。
///
/// 根据隐私与最小权限原则：未授予屏幕录制权限时绝不阻断文字捕捉与 `Cmd+V` 贴图流程，
/// 仅在用户主动触发区域截图时提示并引导前往系统设置授权。
@MainActor
@Observable
final class PermissionManager {
    /// 当前系统「屏幕录制」权限是否已授权。
    private(set) var hasScreenRecordingAccess: Bool

    /// 创建权限管理器并立即执行一次实时状态检测。
    init() {
        self.hasScreenRecordingAccess = CGPreflightScreenCaptureAccess()
    }

    /// 重新实时检测「屏幕录制」权限状态。
    @discardableResult
    func refresh() -> Bool {
        let granted = CGPreflightScreenCaptureAccess()
        hasScreenRecordingAccess = granted
        return granted
    }

    /// 触发系统屏幕录制权限请求弹窗，并刷新当前权限状态。
    @discardableResult
    func requestScreenRecordingAccess() -> Bool {
        _ = CGRequestScreenCaptureAccess()
        return refresh()
    }

    /// 打开 macOS 系统设置的「隐私与安全性 -> 屏幕录制」页面。
    @discardableResult
    func openScreenRecordingSettings() -> Bool {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        ) else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }
}
