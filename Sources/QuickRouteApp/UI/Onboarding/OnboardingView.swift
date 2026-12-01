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
                .opacity(0.45)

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
                .opacity(0.45)
            footerSection
        }
        .frame(width: 580, height: 450)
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
            DandriftLogoBadgeView(size: 38)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("欢迎使用 Dandrift · 蒲絮")
                        .font(.system(size: 16, weight: .semibold))
                    if controller.environment.isDevelopment {
                        DevEnvironmentBadge(compact: true)
                    }
                }
                Text("macOS 原生快捷捕捉与多出口分发工具")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                ForEach(0..<totalSteps, id: \.self) { index in
                    Capsule()
                        .fill(index == currentStep ? Color.primary : Color.primary.opacity(0.14))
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

            DandriftCard(cornerRadius: 12, padding: 13, fillOpacity: 0.055, borderOpacity: 0.11) {
                HStack(spacing: 10) {
                    StatusPill(text: "零云存储", color: .green)
                    Text("只做入口与路由器，不建云数据库；无账号、无遥测、无云端存储。")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            DandriftCard(cornerRadius: 12, padding: 0) {
                VStack(spacing: 0) {
                    principleRow(
                        icon: "externaldrive.badge.checkmark",
                        title: "数据全部留在本地",
                        detail: "草稿防抖与待重试队列仅存于你的 Mac 本地目录，你的内容只去你指定的地方。"
                    )

                    SettingsCardDivider()

                    principleRow(
                        icon: "key.fill",
                        title: "凭据由系统钥匙串加密隔离",
                        detail: "API Key、flomo Webhook 与 OAuth Token 均存入 macOS Keychain，绝不明文落盘。"
                    )

                    SettingsCardDivider()

                    principleRow(
                        icon: "arrow.triangle.branch",
                        title: "多出口并发与防误发保护",
                        detail: "私域笔记记住勾选、公域社交每次自动重置；局部失败时只重试失败项，不重复发送。"
                    )
                }
            }
        }
    }

    private func principleRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 22)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    // MARK: - Step 2: Permissions & Hotkeys

    private var permissionsAndHotkeysStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("第 2 步 · 屏幕录制权限与全局快捷键", systemImage: "camera.viewfinder")
                .font(.system(size: 15, weight: .semibold))

            SettingsSection("屏幕录制权限（仅截图捕捉需要）") {
                SettingsRow(
                    title: "屏幕录制权限",
                    subtitle: "未授权时纯文本捕捉与 Cmd+V 贴图仍完全可用；仅主动触发框选截图时需要授权。"
                ) {
                    HStack(spacing: 8) {
                        StatusPill(
                            text: controller.permissionManager.hasScreenRecordingAccess ? "已授权" : "未授权",
                            color: controller.permissionManager.hasScreenRecordingAccess ? .green : .orange
                        )

                        Button("重新检测") {
                            controller.refreshPermissionAndClearNoticeIfGranted()
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)

                        Button("打开系统设置") {
                            controller.permissionManager.openScreenRecordingSettings()
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            SettingsSection("全局快捷键（随时可修改）") {
                Button("恢复默认") {
                    KeyboardShortcuts.reset(.textCapture, .screenshotCapture)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } content: {
                SettingsRow(
                    title: "文字捕捉快捷键",
                    subtitle: "默认 Option + Space"
                ) {
                    KeyboardShortcuts.Recorder(for: .textCapture)
                }

                SettingsCardDivider()

                SettingsRow(
                    title: "截图捕捉快捷键",
                    subtitle: "默认 Option + Shift + S"
                ) {
                    KeyboardShortcuts.Recorder(for: .screenshotCapture)
                }
            }
        }
    }

    // MARK: - Step 3: First Destination

    private var firstDestinationStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("第 3 步 · 连接第一个出口", systemImage: "folder.badge.plus")
                .font(.system(size: 15, weight: .semibold))

            Text("先选择一个本地 Markdown / Obsidian 根目录，30 秒即可开始捕捉并写入日记或笔记。")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)

            SettingsSection("本地 Markdown / Obsidian 根目录") {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: selectedMarkdownPath.isEmpty ? "folder.badge.questionmark" : "folder.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(selectedMarkdownPath.isEmpty ? .orange : Color.accentColor)

                    Text(selectedMarkdownPath.isEmpty ? "尚未选择根目录（可先跳过，稍后在设置中配置）" : selectedMarkdownPath)
                        .font(.system(size: 11.5, design: .monospaced))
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
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                if let markdownNotice {
                    SettingsCardDivider()

                    HStack(spacing: 8) {
                        StatusPill(text: "已就绪", color: .green)
                        Text(markdownNotice)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.green)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }

            DandriftCard(cornerRadius: 12, padding: 12) {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .padding(.top, 1)
                    Text("后续可按 Cmd+, 打开设置，继续配置 flomo、X（Typefully / Buffer / OAuth 2.0 / Intent）、即刻（扫码直发 / 剪贴板）、Cloudflare R2 图床或自定义 HTTP 接口。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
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
