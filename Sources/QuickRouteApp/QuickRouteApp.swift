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

            Text("QuickRoute v\(QuickRouteCoreInfo.version) · 零云存储")
                .font(.caption)

            Button("退出 QuickRoute") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        } label: {
            if controller.displayPendingRetryCount > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "paperplane.fill")
                    Text("\(controller.displayPendingRetryCount)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                }
            } else {
                Label("QuickRoute", systemImage: "paperplane.fill")
            }
        }
    }
}
