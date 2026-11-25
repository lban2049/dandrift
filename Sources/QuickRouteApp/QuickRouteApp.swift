import AppKit
import QuickRouteCore
import SwiftUI

/// `P1` 纯菜单栏常驻入口（`LSUIElement = true`，无 Dock 图标）。
@main
struct QuickRouteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var controller = AppController.shared

    var body: some Scene {
        MenuBarExtra {
            if controller.environment.isDevelopment {
                Text("开发环境 · 数据独立存于 \(controller.environment.applicationSupportDirectoryName)")
                    .font(.caption)

                Divider()
            }

            Button {
                controller.openTextCapture()
            } label: {
                Text("文字捕捉 (\(HotkeyFormatter.displayText(for: .textCapture)))")
            }

            Button {
                controller.triggerScreenshotCapture()
            } label: {
                Text("截图捕捉 (\(HotkeyFormatter.displayText(for: .screenshotCapture)))")
            }

            Divider()

            Button {
                controller.openQueueWindow()
            } label: {
                if controller.displayPendingRetryCount > 0 {
                    Text("待重试与最近回执 (\(controller.displayPendingRetryCount))...")
                } else {
                    Text("待重试与最近回执...")
                }
            }

            Divider()

            Button {
                controller.openSettingsWindow()
            } label: {
                let status = controller.permissionManager.hasScreenRecordingAccess ? "已授权" : "未授权"
                Text("屏幕录制权限：\(status)")
            }

            Button("设置与权限...") {
                controller.openSettingsWindow()
            }
            .keyboardShortcut(",", modifiers: .command)

            Button("打开首次引导...") {
                controller.openOnboardingWindow()
            }

            Divider()

            Text("\(controller.environment.displayName) v\(QuickRouteCoreInfo.version) · 零云存储")
                .font(.caption)

            Button("退出 \(controller.environment.displayName)") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        } label: {
            if controller.environment.isDevelopment || controller.displayPendingRetryCount > 0 {
                HStack(spacing: 3) {
                    Image(nsImage: DandriftBrandIcon.menuBarImage())
                    if controller.environment.isDevelopment {
                        Text("DEV")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                    }
                    if controller.displayPendingRetryCount > 0 {
                        Text("\(controller.displayPendingRetryCount)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                }
                .accessibilityLabel(controller.environment.displayName)
            } else {
                Image(nsImage: DandriftBrandIcon.menuBarImage())
                    .accessibilityLabel(controller.environment.displayName)
            }
        }
    }
}
