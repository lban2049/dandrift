import AppKit
@preconcurrency import KeyboardShortcuts
import QuickRouteCore
import SwiftUI

/// `P5` 设置与权限窗口（`680×520`，3 Tab：通用与快捷键、出口配置、权限与关于）。
struct SettingsView: View {
    enum SettingsTab: Hashable {
        case general
        case destinations
        case permissionsAndAbout
    }

    @Bindable var controller: AppController
    @State private var selectedTab: SettingsTab = .general
    @State private var selectedDestinationID: UUID?

    var body: some View {
        TabView(selection: $selectedTab) {
            generalTab
                .tabItem {
                    Label("通用与快捷键", systemImage: "gearshape")
                }
                .tag(SettingsTab.general)

            destinationsTab
                .tabItem {
                    Label("出口配置", systemImage: "arrow.triangle.branch")
                }
                .tag(SettingsTab.destinations)

            permissionsAndAboutTab
                .tabItem {
                    Label("权限与关于", systemImage: "lock.shield")
                }
                .tag(SettingsTab.permissionsAndAbout)
        }
        .frame(width: 680, height: 520)
        .onAppear {
            controller.permissionManager.refresh()
            if selectedDestinationID == nil {
                selectedDestinationID = controller.destinations.first?.id
            }
        }
    }

    // MARK: - Tab 1: General & Hotkeys

    private var generalTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                shortcutsSection
                selectionPolicySection
            }
            .padding(20)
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
                    "公域社交出口每次重置为未选（X / 即刻 / 公开渠道，防误发）",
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

    // MARK: - Tab 2: Destinations

    private var destinationsTab: some View {
        HStack(spacing: 0) {
            destinationSidebar
                .frame(width: 228)

            Divider()

            destinationDetailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var destinationSidebar: some View {
        let sortedDestinations = controller.destinations.sorted {
            if $0.sortOrder == $1.sortOrder {
                return $0.id.uuidString < $1.id.uuidString
            }
            return $0.sortOrder < $1.sortOrder
        }
        let enabledIDs = sortedDestinations.filter(\.isEnabled).map(\.id)
        let selected = resolvedSelectedDestination(in: sortedDestinations)
        let selectedIndex = selected.flatMap { sel in sortedDestinations.firstIndex(where: { $0.id == sel.id }) }

        return VStack(spacing: 0) {
            List(sortedDestinations, selection: $selectedDestinationID) { destination in
                destinationSidebarRow(
                    destination: destination,
                    shortcutIndex: enabledIDs.firstIndex(of: destination.id).map { $0 + 1 },
                    isSelected: selected?.id == destination.id
                )
                .tag(destination.id)
                .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
            }
            .listStyle(.sidebar)

            Divider()

            HStack(spacing: 6) {
                Button {
                    Task {
                        let created = await controller.addCustomWebhookDestination()
                        selectedDestinationID = created.id
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .help("新增自定义 HTTP / Webhook")

                Button {
                    guard let selected, selected.kind == .customWebhook else { return }
                    Task {
                        await controller.deleteDestination(id: selected.id)
                        selectedDestinationID = controller.destinations.first?.id
                    }
                } label: {
                    Image(systemName: "minus")
                }
                .disabled(selected?.kind != .customWebhook)
                .help("删除选中的自定义 HTTP 出口")

                Spacer()

                Button {
                    guard let selected else { return }
                    Task {
                        await controller.moveDestination(id: selected.id, offset: -1)
                    }
                } label: {
                    Image(systemName: "arrow.up")
                }
                .disabled(selectedIndex == nil || selectedIndex == 0)
                .help("上移（调整 ⌘1~9 顺序）")

                Button {
                    guard let selected else { return }
                    Task {
                        await controller.moveDestination(id: selected.id, offset: 1)
                    }
                } label: {
                    Image(systemName: "arrow.down")
                }
                .disabled(selectedIndex == nil || selectedIndex == sortedDestinations.count - 1)
                .help("下移（调整 ⌘1~9 顺序）")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(8)
        }
    }

    private func destinationSidebarRow(
        destination: DestinationConfig,
        shortcutIndex: Int?,
        isSelected: Bool
    ) -> some View {
        let isSupported = controller.isDestinationSupported(destination.kind)

        return HStack(spacing: 6) {
            Image(systemName: iconName(for: destination.kind))
                .font(.system(size: 12))
                .foregroundStyle(isSupported ? Color.accentColor : .secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(destination.name)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)

                    if !isSupported {
                        Text("M4")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.18))
                            .foregroundStyle(.secondary)
                            .clipShape(Capsule())
                    } else if destination.isPublicChannel {
                        Text("公开")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.18))
                            .foregroundStyle(.orange)
                            .clipShape(Capsule())
                    }
                }

                if let shortcutIndex, shortcutIndex <= 9 {
                    Text("快捷键 ⌘\(shortcutIndex)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else if !isSupported {
                    Text("将于 M4 接入")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    Text("已停用")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            Toggle("", isOn: Binding(
                get: { destination.isEnabled },
                set: { newValue in
                    var updated = destination
                    updated.isEnabled = newValue
                    Task {
                        await controller.saveDestination(updated)
                    }
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .disabled(!isSupported)
            .help(isSupported ? "启用或停用该出口" : "M4 阶段接入")
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var destinationDetailPane: some View {
        let sortedDestinations = controller.destinations.sorted {
            if $0.sortOrder == $1.sortOrder {
                return $0.id.uuidString < $1.id.uuidString
            }
            return $0.sortOrder < $1.sortOrder
        }

        if let destination = resolvedSelectedDestination(in: sortedDestinations) {
            switch destination.settings {
            case let .markdown(mdSettings):
                MarkdownDestinationEditor(
                    destination: destination,
                    initialSettings: mdSettings,
                    controller: controller
                )
                .id(destination.id)

            case let .flomo(flomoSettings):
                FlomoDestinationEditor(
                    destination: destination,
                    initialSettings: flomoSettings,
                    controller: controller
                )
                .id(destination.id)

            case let .customWebhook(webhookSettings):
                CustomWebhookDestinationEditor(
                    destination: destination,
                    initialSettings: webhookSettings,
                    controller: controller
                )
                .id(destination.id)

            case let .x(xSettings):
                XDestinationEditor(
                    destination: destination,
                    initialSettings: xSettings,
                    controller: controller
                )
                .id(destination.id)

            case let .jike(jikeSettings):
                JikeDestinationEditor(
                    destination: destination,
                    initialSettings: jikeSettings,
                    controller: controller
                )
                .id(destination.id)
            }
        } else {
            ContentUnavailableView(
                "暂无出口配置",
                systemImage: "tray",
                description: Text("点击左下角 + 新增自定义 HTTP 出口")
            )
        }
    }

    // MARK: - Tab 3: Permissions & About

    private var permissionsAndAboutTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                permissionsSection
                privacyAndStorageSection
                aboutSection
            }
            .padding(20)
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

                Text("所有 API Key、flomo Webhook URL 与敏感请求头均通过 macOS Keychain 加密隔离保存；本地配置文件与待重试队列仅存于本机目录。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Divider()
                    .opacity(0.45)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("运行环境:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(controller.environment.displayName)
                            .font(.system(size: 11, weight: .semibold))
                        if controller.environment.isDevelopment {
                            devEnvironmentBadge
                        }
                        Spacer()
                        Text("Keychain: \(controller.environment.keychainService)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 6) {
                        Text("Bundle ID:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(controller.runtimeBundleIdentifier)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    HStack(spacing: 6) {
                        Text("数据目录:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(controller.configDirectoryPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)

                        Spacer()

                        Button("在 Finder 中打开") {
                            controller.revealConfigDirectoryInFinder()
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(6)
        } label: {
            Label("隐私原则与本地数据", systemImage: "externaldrive.badge.checkmark")
                .font(.system(size: 13, weight: .semibold))
        }
    }

    private var aboutSection: some View {
        GroupBox {
            HStack(spacing: 12) {
                DandriftLogoBadgeView(size: 40)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(controller.environment.isDevelopment ? "Dandrift Dev · 蒲絮" : "Dandrift · 蒲絮")
                            .font(.system(size: 13, weight: .semibold))
                        if controller.environment.isDevelopment {
                            devEnvironmentBadge
                        }
                    }
                    Text("版本 v\(QuickRouteCoreInfo.version) · \(controller.runtimeBundleIdentifier) · MIT 开源协议")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text("macOS 原生快捷捕捉与多出口分发工具")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()

                Button("打开首次引导...") {
                    controller.openOnboardingWindow()
                }
                .controlSize(.small)
            }
            .padding(6)
        } label: {
            Label("关于", systemImage: "info.circle")
                .font(.system(size: 13, weight: .semibold))
        }
    }

    private var devEnvironmentBadge: some View {
        Text("DEV")
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.orange.opacity(0.18))
            .foregroundStyle(.orange)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.orange.opacity(0.45), lineWidth: 0.75)
            )
    }

    // MARK: - Helpers

    private func resolvedSelectedDestination(in sorted: [DestinationConfig]) -> DestinationConfig? {
        if let selectedDestinationID,
           let match = sorted.first(where: { $0.id == selectedDestinationID }) {
            return match
        }
        return sorted.first
    }

    private func iconName(for kind: DestinationKind) -> String {
        switch kind {
        case .markdown:
            return "doc.text"
        case .flomo:
            return "note.text"
        case .x:
            return "at"
        case .jike:
            return "bubble.left.and.bubble.right"
        case .customWebhook:
            return "network"
        }
    }
}
