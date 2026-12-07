import QuickRouteCore
import SwiftUI

/// `P5` 设置页「本地 Agent 接入（CLI & MCP）」配置面板。
struct AgentAccessSettingsView: View {
    @Bindable var controller: AppController
    @State private var actionFeedbackMessage: String?
    @State private var actionFeedbackIsError = false

    private var accessSettings: AgentAccessSettings {
        controller.appSettings.agentAccess
    }

    private var statusBadge: (text: String, color: Color) {
        if let error = controller.agentSocketErrorMessage, !error.isEmpty {
            return ("启动异常", .red)
        }
        if accessSettings.isEnabled && controller.isAgentSocketRunning {
            return ("监听中", .green)
        }
        if accessSettings.isEnabled {
            return ("准备中", .orange)
        }
        return ("未开启", .secondary)
    }

    private var cliSymlinkBadge: (text: String, color: Color) {
        switch controller.cliSymlinkInstallState {
        case .installedCurrent:
            if controller.legacyCLISymlinkInstallState == .conflictRegularFile {
                return ("主命令已安装（别名冲突）", .orange)
            }
            return ("已安装", .green)
        case .installedOtherTarget:
            return ("指向其他路径", .orange)
        case .notInstalled:
            return ("未安装", .secondary)
        case .conflictRegularFile:
            return ("存在同名文件", .red)
        }
    }

    private var mcpConfigPreview: String {
        AgentSkillTemplate.mcpClientConfigJSON(cliExecutablePath: controller.bundledCLIExecutablePath)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsPageHeader(
                    systemImage: "terminal",
                    title: "本地 Agent 接入",
                    subtitle: "通过同用户 Unix Socket 桥接 CLI (dft / dandrift) 与 stdio MCP Server，零独立 Keychain 弹窗"
                ) {
                    HStack(spacing: 10) {
                        StatusPill(text: statusBadge.text, color: statusBadge.color)

                        HStack(spacing: 6) {
                            Text("启用接入")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)

                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { accessSettings.isEnabled },
                                    set: { newValue in
                                        controller.updateAgentAccessSettings { $0.isEnabled = newValue }
                                    }
                                )
                            )
                            .toggleStyle(.switch)
                            .labelsHidden()
                        }
                    }
                }

                if let socketError = controller.agentSocketErrorMessage, !socketError.isEmpty {
                    DiagnosticBanner(message: socketError, isError: true)
                }

                SettingsSection("桥接服务与发布策略", systemImage: "lock.shield") {
                    HStack(alignment: .center, spacing: 16) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("Unix Domain Socket（仅本机当前用户 0600）")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)

                                if controller.environment.isDevelopment {
                                    DevEnvironmentBadge(compact: true)
                                }
                            }

                            Text(controller.agentSocketPath)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button("复制路径") {
                            controller.copyTextToClipboard(controller.agentSocketPath, toast: "已复制 Socket 路径")
                            showFeedback("已复制 Socket 路径到剪贴板。", isError: false)
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    SettingsCardDivider()

                    SettingsRow(
                        title: "Agent 发布权限策略",
                        subtitle: policySubtitle(for: accessSettings.publishPolicy)
                    ) {
                        Picker(
                            "",
                            selection: Binding(
                                get: { accessSettings.publishPolicy },
                                set: { newPolicy in
                                    controller.updateAgentAccessSettings { $0.publishPolicy = newPolicy }
                                }
                            )
                        ) {
                            Text("私域直发 · 公域进浮窗确认（推荐）")
                                .tag(AgentPublishPolicy.directPrivateStagePublic)
                            Text("仅预填浮窗（全部人工确认）")
                                .tag(AgentPublishPolicy.stageInPanelOnly)
                            Text("允许全部出口直发")
                                .tag(AgentPublishPolicy.allowDirectAll)
                        }
                        .labelsHidden()
                        .frame(width: 246)
                    }
                }

                SettingsSection("CLI 工具 (dft)", systemImage: "apple.terminal") {
                    StatusPill(text: cliSymlinkBadge.text, color: cliSymlinkBadge.color)
                } content: {
                    HStack(alignment: .center, spacing: 16) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("内置 CLI 可执行文件")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.primary)

                            Text(controller.bundledCLIExecutablePath)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button(
                            controller.cliSymlinkInstallState == .installedCurrent &&
                            controller.legacyCLISymlinkInstallState == .installedCurrent
                                ? "更新软链"
                                : "安装到 ~/.local/bin"
                        ) {
                            installSymlink()
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .disabled(!controller.isBundledCLIExecutableAvailable)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    SettingsCardDivider()

                    VStack(alignment: .leading, spacing: 4) {
                        Text("主命令软链：\(controller.installedCLISymlinkPath)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        Text("兼容别名软链：\(controller.legacyAliasCLISymlinkPath) → dft")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        if controller.legacyCLISymlinkInstallState == .conflictRegularFile {
                            Text("提示：\(controller.legacyAliasCLISymlinkPath) 已存在非软链普通文件，已保留原文件未覆盖；主命令 dft 可正常使用。")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Text("若终端提示 command not found，请确保 PATH 包含 ~/.local/bin（例如 export PATH=\"$HOME/.local/bin:$PATH\"）。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                SettingsSection("MCP Server 配置与 Agent Skill", systemImage: "puzzlepiece.extension") {
                    HStack(spacing: 8) {
                        Button("复制 MCP 配置") {
                            controller.copyMCPConfigToClipboard()
                            showFeedback("已复制 MCP 配置 JSON，可粘贴到 Claude Desktop / Cursor / Antigravity。", isError: false)
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)

                        Button("复制 SKILL.md") {
                            controller.copyAgentSkillToClipboard()
                            showFeedback("已复制 SKILL.md 模板到剪贴板。", isError: false)
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)

                        Button("打开 SKILL.md") {
                            controller.openAgentSkillFile()
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                } content: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("适用于 Claude Desktop、Cursor、Antigravity、T3 Code 等 stdio MCP 客户端：")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)

                        Text(mcpConfigPreview)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.035))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                            )

                        Text("终端型 Agent（Claude Code / Codex 等）推荐使用 dft CLI（保留 dandrift 兼容别名）+ SKILL.md，按需调用零常驻上下文开销。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                }

                if let actionFeedbackMessage {
                    DiagnosticBanner(message: actionFeedbackMessage, isError: actionFeedbackIsError)
                }
            }
            .padding(24)
        }
        .onAppear {
            controller.refreshCLISymlinkState()
        }
    }

    private func installSymlink() {
        do {
            let result = try controller.installCLISymlink()
            switch result.legacyAliasOutcome {
            case .installed:
                showFeedback("已安装主命令软链 \(result.primaryPath) 与兼容别名 \(result.legacyAliasPath)。", isError: false)
            case .skippedConflictRegularFile:
                showFeedback(
                    "已安装主命令软链 \(result.primaryPath)；但兼容别名路径 \(result.legacyAliasPath) 存在非软链文件，已保留未覆盖。",
                    isError: true
                )
            }
        } catch {
            showFeedback(error.localizedDescription, isError: true)
        }
    }

    private func showFeedback(_ message: String, isError: Bool) {
        actionFeedbackMessage = message
        actionFeedbackIsError = isError
    }

    private func policySubtitle(for policy: AgentPublishPolicy) -> String {
        switch policy {
        case .directPrivateStagePublic:
            return "私域出口（Markdown / flomo）直接发送；包含任一公域出口时自动转为预填悬浮窗由您确认。"
        case .stageInPanelOnly:
            return "无论私域或公域，Agent 发起的所有发布请求一律先预填到捕捉悬浮窗等待手动确认。"
        case .allowDirectAll:
            return "私域与公域出口均允许 Agent 直接发送，请仅在完全信任当前自动化工作流时开启。"
        }
    }
}
