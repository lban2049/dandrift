import AppKit
@preconcurrency import KeyboardShortcuts
import QuickRouteCore
import SwiftUI

/// `P5` M2 轻量设置与权限窗口：支持快捷键录制、防误发记忆策略、屏幕录制权限检测与零云存储声明。
struct SettingsView: View {
    @Bindable var controller: AppController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                shortcutsSection
                selectionPolicySection
                permissionsSection
                privacyAndStorageSection
            }
            .padding(20)
        }
        .frame(width: 560, height: 480)
        .onAppear {
            controller.permissionManager.refresh()
        }
    }

    private var shortcutsSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                KeyboardShortcuts.Recorder("文字捕捉快捷键", name: .textCapture)
                KeyboardShortcuts.Recorder("截图捕捉快捷键", name: .screenshotCapture)

                HStack {
                    Text("默认建议：Option+Space（文字）与 Option+Shift+S（截图），避免与系统 Spotlight 冲突。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复默认") {
                        KeyboardShortcuts.reset(.textCapture, .screenshotCapture)
                    }
                    .controlSize(.small)
                }
            }
            .padding(6)
        } label: {
            Label("全局快捷键", systemImage: "command")
                .font(.system(size: 13, weight: .semibold))
        }
    }

    private var selectionPolicySection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(
                    "私域出口记住上次勾选（Markdown / flomo）",
                    isOn: Binding(
                        get: { controller.appSettings.rememberPrivateSelection },
                        set: { newValue in
                            controller.updateSettings { $0.rememberPrivateSelection = newValue }
                        }
                    )
                )

                Toggle(
                    "公域社交出口每次重置为未选（X / 即刻，防误发）",
                    isOn: Binding(
                        get: { controller.appSettings.resetPublicSelectionOnOpen },
                        set: { newValue in
                            controller.updateSettings { $0.resetPublicSelectionOnOpen = newValue }
                        }
                    )
                )

                Toggle(
                    "发送成功后自动清理临时截图文件",
                    isOn: Binding(
                        get: { controller.appSettings.cleanupTempMediaOnSuccess },
                        set: { newValue in
                            controller.updateSettings { $0.cleanupTempMediaOnSuccess = newValue }
                        }
                    )
                )
            }
            .padding(6)
        } label: {
            Label("防误发与媒体策略", systemImage: "shield.lefthalf.filled")
                .font(.system(size: 13, weight: .semibold))
        }
    }

    private var permissionsSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(controller.permissionManager.hasScreenRecordingAccess ? Color.green : Color.orange)
                        .frame(width: 9, height: 9)

                    Text("屏幕录制权限")
                        .font(.system(size: 13, weight: .medium))

                    Text(controller.permissionManager.hasScreenRecordingAccess ? "已授权" : "未授权")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(
                            (controller.permissionManager.hasScreenRecordingAccess ? Color.green : Color.orange)
                                .opacity(0.16)
                        )
                        .foregroundStyle(controller.permissionManager.hasScreenRecordingAccess ? .green : .orange)
                        .clipShape(Capsule())

                    Spacer()

                    Button("重新检测") {
                        controller.refreshPermissionAndClearNoticeIfGranted()
                    }
                    .controlSize(.small)

                    Button("打开系统设置") {
                        controller.permissionManager.openScreenRecordingSettings()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }

                Text("仅在主动触发截图捕捉时使用系统屏幕录制权限；未授权时纯文本捕捉与 Cmd+V 贴图仍完全可用。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(6)
        } label: {
            Label("系统权限状态", systemImage: "lock.shield")
                .font(.system(size: 13, weight: .semibold))
        }
    }

    private var privacyAndStorageSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Text("零自有云存储 · 零遥测 · 零后台数据上报")
                        .font(.system(size: 12, weight: .semibold))
                }

                Text("所有 API Key、Webhook URL 与 Token 均通过系统 Keychain 加密隔离保存；本地草稿与配置文件仅存于本机目录。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                HStack {
                    Text(controller.configDirectoryPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer()

                    Button("在 Finder 中打开") {
                        controller.revealConfigDirectoryInFinder()
                    }
                    .controlSize(.small)
                }
            }
            .padding(6)
        } label: {
            Label("隐私原则与本地数据", systemImage: "externaldrive.badge.checkmark")
                .font(.system(size: 13, weight: .semibold))
        }
    }
}
