import AppKit
@preconcurrency import KeyboardShortcuts
import QuickRouteCore
import SwiftUI

/// `P6` 首次启动 3 步引导页：原则说明、权限与快捷键、连接第一个出口。
struct OnboardingView: View {
    @Bindable var controller: AppController
    let onDismiss: () -> Void

    @State private var currentStep = 0
    @State private var selectedMarkdownPath: String = ""
    @State private var markdownNotice: String?

    private let totalSteps = 3

    var body: some View {
        VStack(spacing: 0) {
            headerSection
            Divider()

            Group {
                switch currentStep {
                case 0:
                    principlesStep
                case 1:
                    permissionsAndHotkeysStep
                default:
                    firstDestinationStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(24)

            Divider()
            footerSection
        }
        .frame(width: 560, height: 420)
        .onAppear {
            controller.permissionManager.refresh()
            if let md = controller.destinations.first(where: { $0.kind == .markdown }),
               case let .markdown(mdSettings) = md.settings {
                selectedMarkdownPath = mdSettings.rootDirectoryPath
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 12) {
            Image(systemName: "paperplane.circle.fill")
                .font(.system(size: 26))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text("欢迎使用 QuickRoute")
                    .font(.system(size: 16, weight: .semibold))
                Text("macOS 原生快捷捕捉与多出口分发工具")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                ForEach(0..<totalSteps, id: \.self) { index in
                    Capsule()
                        .fill(index == currentStep ? Color.accentColor : Color.primary.opacity(0.15))
                        .frame(width: index == currentStep ? 22 : 8, height: 6)
                        .animation(.easeInOut(duration: 0.2), value: currentStep)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    // MARK: - Step 1: Principles

    private var principlesStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("第 1 步 · 隐私与架构原则", systemImage: "lock.shield")
                .font(.system(size: 15, weight: .semibold))

            Text("只做入口与路由器，不建云数据库；无账号、无遥测、无云端存储。")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 12) {
                principleRow(
                    icon: "externaldrive.badge.checkmark",
                    title: "数据全部留在本地",
                    detail: "草稿防抖与待重试队列仅存于你的 Mac 本地目录，你的内容只去你指定的地方。"
                )
                principleRow(
                    icon: "key.fill",
                    title: "凭据由系统钥匙串加密隔离",
                    detail: "API Key、flomo Webhook 与 OAuth Token 均存入 macOS Keychain，绝不明文落盘。"
                )
                principleRow(
                    icon: "arrow.triangle.branch",
                    title: "多出口并发与防误发保护",
                    detail: "私域笔记记住勾选、公域社交每次自动重置；局部失败时只重试失败项，不重复发送。"
                )
            }
        }
    }

    private func principleRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(Color.accentColor)
                .frame(width: 20)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Step 2: Permissions & Hotkeys

    private var permissionsAndHotkeysStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("第 2 步 · 屏幕录制权限与全局快捷键", systemImage: "camera.viewfinder")
                .font(.system(size: 15, weight: .semibold))

            GroupBox("屏幕录制权限（仅截图捕捉需要）") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(controller.permissionManager.hasScreenRecordingAccess ? Color.green : Color.orange)
                            .frame(width: 9, height: 9)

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

                    Text("说明：未授予屏幕录制权限时，纯文本捕捉与 Cmd+V 贴图仍完全可用、不受任何阻断；仅主动触发区域截图时需要授权。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(6)
            }

            GroupBox("全局快捷键（随时可修改）") {
                VStack(alignment: .leading, spacing: 10) {
                    KeyboardShortcuts.Recorder("文字捕捉快捷键", name: .textCapture)
                    KeyboardShortcuts.Recorder("截图捕捉快捷键", name: .screenshotCapture)

                    HStack {
                        Text("默认建议：Option+Space（文字）与 Option+Shift+S（截图）。")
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
            }
        }
    }

    // MARK: - Step 3: First Destination

    private var firstDestinationStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("第 3 步 · 连接第一个出口", systemImage: "folder.badge.plus")
                .font(.system(size: 15, weight: .semibold))

            Text("先选择一个本地 Markdown / Obsidian 根目录，30 秒即可开始捕捉并写入日记或笔记。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            GroupBox("本地 Markdown / Obsidian 根目录") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: selectedMarkdownPath.isEmpty ? "folder.badge.questionmark" : "folder.fill")
                            .foregroundStyle(selectedMarkdownPath.isEmpty ? .orange : Color.accentColor)

                        Text(selectedMarkdownPath.isEmpty ? "尚未选择根目录（可先跳过，稍后在设置中配置）" : selectedMarkdownPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(selectedMarkdownPath.isEmpty ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer()

                        Button("选择根目录...") {
                            pickMarkdownDirectory()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    if let markdownNotice {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.system(size: 11))
                            Text(markdownNotice)
                                .font(.system(size: 11))
                                .foregroundStyle(.green)
                        }
                    }
                }
                .padding(6)
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 2)
                Text("后续可在菜单栏或捕捉面板按 Cmd+, 打开「设置与权限 → 出口配置」，继续追加 flomo Webhook、X（OAuth 2.0 BYOK 或网页 Intent）、即刻半自动或自定义 HTTP 接口。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack {
            Button("跳过") {
                controller.completeOnboarding()
                onDismiss()
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Spacer()

            Text("步骤 \(currentStep + 1) / \(totalSteps)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)

            Spacer()

            HStack(spacing: 8) {
                if currentStep > 0 {
                    Button("上一步") {
                        currentStep -= 1
                    }
                    .buttonStyle(.bordered)
                }

                if currentStep < totalSteps - 1 {
                    Button("下一步") {
                        currentStep += 1
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("完成") {
                        controller.completeOnboarding()
                        onDismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    // MARK: - Actions

    private func pickMarkdownDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择 Markdown / Obsidian 根目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let url = panel.url {
            selectedMarkdownPath = url.path
            let bookmarkData = try? url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            Task {
                await controller.configureOnboardingMarkdownRoot(
                    path: url.path,
                    bookmarkData: bookmarkData
                )
                markdownNotice = "已连接并启用本地 Markdown 出口"
            }
        }
    }
}
