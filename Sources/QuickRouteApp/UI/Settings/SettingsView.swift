import AppKit
@preconcurrency import KeyboardShortcuts
import QuickRouteCore
import SwiftUI

/// `P5` 设置与权限窗口（`780×560`，现代单层左侧导航栏 + 右侧分组卡片内容区）。
struct SettingsView: View {
    @Bindable var controller: AppController
    @State private var selection: SettingsSelection = .general
    @State private var hoveredNavItem: SettingsSelection?

    private var sortedDestinations: [DestinationConfig] {
        controller.destinations.sorted {
            if $0.sortOrder == $1.sortOrder {
                return $0.id.uuidString < $1.id.uuidString
            }
            return $0.sortOrder < $1.sortOrder
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 204)

            Divider()
                .opacity(0.5)

            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 780, height: 560)
        .onAppear {
            controller.permissionManager.refresh()
            applyPendingSelectionIfNeeded()
        }
        .onChange(of: controller.requestedSettingsSelection) { _, _ in
            applyPendingSelectionIfNeeded()
        }
    }

    // MARK: - Left Sidebar (204px)

    private var sidebar: some View {
        let destinations = sortedDestinations
        let enabledIDs = destinations.filter(\.isEnabled).map(\.id)
        let selectedDestination = selectedDestinationConfig(in: destinations)
        let selectedIndex = selectedDestination.flatMap { sel in
            destinations.firstIndex(where: { $0.id == sel.id })
        }

        return VStack(spacing: 0) {
            sidebarBrandHeader

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    sidebarGroup(title: "偏好设置") {
                        sidebarNavButton(
                            item: .general,
                            title: "通用与快捷键",
                            systemImage: "gearshape"
                        )
                        sidebarNavButton(
                            item: .permissionsAndAbout,
                            title: "权限与关于",
                            systemImage: "lock.shield"
                        )
                    }

                    sidebarGroup(title: "分发出口") {
                        ForEach(destinations) { destination in
                            let shortcutIndex = destination.isEnabled
                                ? enabledIDs.firstIndex(of: destination.id).map { $0 + 1 }
                                : nil
                            destinationSidebarRow(
                                destination: destination,
                                shortcutIndex: shortcutIndex
                            )
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }

            Divider()
                .opacity(0.45)

            sidebarToolbar(
                selectedDestination: selectedDestination,
                selectedIndex: selectedIndex,
                totalCount: destinations.count
            )
        }
        .background(
            VisualEffectView(material: .sidebar, blendingMode: .withinWindow, state: .active)
        )
    }

    private var sidebarBrandHeader: some View {
        HStack(spacing: 8) {
            DandriftLogoBadgeView(size: 20)

            Text("Dandrift")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            if controller.environment.isDevelopment {
                DevEnvironmentBadge(compact: true)
            }

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private func sidebarGroup<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.35)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)

            VStack(spacing: 2) {
                content()
            }
        }
    }

    private func sidebarNavButton(
        item: SettingsSelection,
        title: String,
        systemImage: String
    ) -> some View {
        let isSelected = selection == item
        let isHovered = hoveredNavItem == item

        return Button {
            selection = item
        } label: {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.primary.opacity(0.095)
                            : (isHovered ? Color.primary.opacity(0.045) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredNavItem = hovering ? item : (hoveredNavItem == item ? nil : hoveredNavItem)
        }
    }

    private func destinationSidebarRow(
        destination: DestinationConfig,
        shortcutIndex: Int?
    ) -> some View {
        let item = SettingsSelection.destination(destination.id)
        let isSelected = selection == item
        let isHovered = hoveredNavItem == item
        let isSupported = controller.isDestinationSupported(destination.kind)
        let isActive = destination.isEnabled && isSupported

        return Button {
            selection = item
        } label: {
            HStack(spacing: 8) {
                Image(systemName: DestinationVisuals.iconName(for: destination.kind))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? .primary : (isActive ? .secondary : .tertiary))
                    .frame(width: 16)

                Text(destination.name)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isActive || isSelected ? .primary : .secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let shortcutIndex, shortcutIndex <= 9 {
                    Text("⌘\(shortcutIndex)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Circle()
                    .fill(isActive ? Color.green : Color.secondary.opacity(0.35))
                    .frame(width: 6.5, height: 6.5)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.primary.opacity(0.095)
                            : (isHovered ? Color.primary.opacity(0.045) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredNavItem = hovering ? item : (hoveredNavItem == item ? nil : hoveredNavItem)
        }
    }

    private func sidebarToolbar(
        selectedDestination: DestinationConfig?,
        selectedIndex: Int?,
        totalCount: Int
    ) -> some View {
        VStack(spacing: 8) {
            Button {
                Task {
                    let created = await controller.addCustomWebhookDestination()
                    selection = .destination(created.id)
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("添加自定义接口")
                        .font(.system(size: 12, weight: .medium))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("新增自定义 HTTP / Webhook")

            HStack(spacing: 6) {
                Text("顺序 ⌘1~9")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                Spacer()

                HStack(spacing: 4) {
                    Button {
                        guard let selectedDestination else { return }
                        Task {
                            await controller.moveDestination(id: selectedDestination.id, offset: -1)
                        }
                    } label: {
                        Image(systemName: "chevron.up")
                            .frame(width: 16, height: 14)
                    }
                    .disabled(selectedIndex == nil || selectedIndex == 0)
                    .help("上移（调整 ⌘1~9 顺序）")

                    Button {
                        guard let selectedDestination else { return }
                        Task {
                            await controller.moveDestination(id: selectedDestination.id, offset: 1)
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .frame(width: 16, height: 14)
                    }
                    .disabled(selectedIndex == nil || selectedIndex == totalCount - 1)
                    .help("下移（调整 ⌘1~9 顺序）")

                    Button {
                        guard let selectedDestination, selectedDestination.kind == .customWebhook else { return }
                        let deletedID = selectedDestination.id
                        Task {
                            await controller.deleteDestination(id: deletedID)
                            let fallbackID = sortedDestinations.first(where: { $0.id != deletedID })?.id
                            selection = fallbackID.map { .destination($0) } ?? .general
                        }
                    } label: {
                        Image(systemName: "trash")
                            .frame(width: 16, height: 14)
                    }
                    .disabled(selectedDestination?.kind != .customWebhook)
                    .help("删除选中的自定义 HTTP 出口")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(10)
    }

    // MARK: - Right Detail Pane (~576px)

    @ViewBuilder
    private var detailPane: some View {
        switch selection {
        case .general:
            generalPane
        case .permissionsAndAbout:
            permissionsAndAboutPane
        case let .destination(id):
            if let destination = sortedDestinations.first(where: { $0.id == id }) ?? sortedDestinations.first {
                destinationDetailPane(for: destination)
            } else {
                ContentUnavailableView(
                    "暂无出口配置",
                    systemImage: "tray",
                    description: Text("点击左下角「添加自定义接口」新增 HTTP 出口")
                )
            }
        }
    }

    // MARK: - Pane 1: General & Hotkeys

    private var generalPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsPageHeader(
                    systemImage: "gearshape",
                    title: "通用与快捷键",
                    subtitle: "配置全局呼出热键、出口防误发记忆策略与临时媒体清理行为"
                )

                SettingsSection("全局快捷键", systemImage: "command") {
                    Button("恢复默认") {
                        KeyboardShortcuts.reset(.textCapture, .screenshotCapture)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } content: {
                    SettingsRow(
                        title: "文字捕捉快捷键",
                        subtitle: "随时呼出或隐藏快速捕捉浮窗，默认 Option + Space"
                    ) {
                        KeyboardShortcuts.Recorder(for: .textCapture)
                    }

                    SettingsCardDivider()

                    SettingsRow(
                        title: "截图捕捉快捷键",
                        subtitle: "框选区域截图并直接附加到浮窗，默认 Option + Shift + S"
                    ) {
                        KeyboardShortcuts.Recorder(for: .screenshotCapture)
                    }
                }

                SettingsSection("防误发与媒体策略", systemImage: "shield.lefthalf.filled") {
                    SettingsRow(
                        title: "私域出口记住上次勾选",
                        subtitle: "Markdown、flomo 及私有自定义接口保留上次选择"
                    ) {
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { controller.appSettings.rememberPrivateSelection },
                                set: { newValue in
                                    controller.updateSettings { $0.rememberPrivateSelection = newValue }
                                }
                            )
                        )
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }

                    SettingsCardDivider()

                    SettingsRow(
                        title: "公域社交出口每次重置为未选",
                        subtitle: "X、即刻及公开自定义接口每次开启新捕捉时默认不勾选，防止误发"
                    ) {
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { controller.appSettings.resetPublicSelectionOnOpen },
                                set: { newValue in
                                    controller.updateSettings { $0.resetPublicSelectionOnOpen = newValue }
                                }
                            )
                        )
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }

                    SettingsCardDivider()

                    SettingsRow(
                        title: "发送成功后自动清理临时截图文件",
                        subtitle: "已存入待重试队列的图片附件会持续保留，直到重试成功或手动移除"
                    ) {
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { controller.appSettings.cleanupTempMediaOnSuccess },
                                set: { newValue in
                                    controller.updateSettings { $0.cleanupTempMediaOnSuccess = newValue }
                                }
                            )
                        )
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }
                }
            }
            .padding(24)
        }
    }

    // MARK: - Pane 2: Permissions & About

    private var permissionsAndAboutPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsPageHeader(
                    systemImage: "lock.shield",
                    title: "权限与关于",
                    subtitle: "查看系统屏幕录制权限状态、本地隐私隔离路径与版本信息"
                )

                SettingsSection("系统权限状态", systemImage: "camera.viewfinder") {
                    SettingsRow(
                        title: "屏幕录制权限",
                        subtitle: "仅在主动触发框选截图时使用；未授权时纯文本捕捉与 Cmd+V 贴图仍完全可用。"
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

                SettingsSection("零云存储与本地数据", systemImage: "externaldrive.badge.checkmark") {
                    SettingsRow(
                        title: "隐私架构承诺",
                        subtitle: "所有 API Key、flomo Webhook 与敏感请求头均经 macOS Keychain 加密隔离保存。"
                    ) {
                        StatusPill(text: "零云存储 · 零遥测", color: .green)
                    }

                    SettingsCardDivider()

                    SettingsRow(title: "运行环境") {
                        HStack(spacing: 6) {
                            if controller.environment.isDevelopment {
                                DevEnvironmentBadge()
                            }
                            Text(controller.environment.displayName)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                        }
                    }

                    SettingsCardDivider()

                    SettingsRow(title: "Keychain Service") {
                        Text(controller.environment.keychainService)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    SettingsCardDivider()

                    SettingsRow(title: "Bundle ID") {
                        Text(controller.runtimeBundleIdentifier)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    SettingsCardDivider()

                    HStack(alignment: .center, spacing: 16) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("本地数据目录")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.primary)

                            Text(controller.configDirectoryPath)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button("在 Finder 中打开") {
                            controller.revealConfigDirectoryInFinder()
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                SettingsSection("关于", systemImage: "info.circle") {
                    HStack(spacing: 14) {
                        DandriftLogoBadgeView(size: 44)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(controller.environment.isDevelopment ? "Dandrift Dev · 蒲絮" : "Dandrift · 蒲絮")
                                    .font(.system(size: 14, weight: .semibold))
                                if controller.environment.isDevelopment {
                                    DevEnvironmentBadge()
                                }
                            }

                            Text("版本 v\(QuickRouteCoreInfo.version) · MIT 开源协议")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)

                            Text("macOS 原生快捷捕捉与多出口分发工具")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button("打开首次引导") {
                            controller.openOnboardingWindow()
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                    .padding(14)
                }
            }
            .padding(24)
        }
    }

    // MARK: - Pane 3: Destination Detail

    @ViewBuilder
    private func destinationDetailPane(for destination: DestinationConfig) -> some View {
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
    }

    // MARK: - Helpers

    private func selectedDestinationConfig(in sorted: [DestinationConfig]) -> DestinationConfig? {
        if case let .destination(id) = selection {
            return sorted.first(where: { $0.id == id })
        }
        return nil
    }

    private func applyPendingSelectionIfNeeded() {
        guard let pending = controller.requestedSettingsSelection else { return }
        selection = pending
        controller.requestedSettingsSelection = nil
    }
}

// MARK: - Shared Settings Page Header

/// 设置右侧详情页顶部统一 Header（大图标 + 标题 + 副说明 + 可选右侧控件）。
struct SettingsPageHeader<Trailing: View>: View {
    let systemImage: String
    let title: String
    let subtitle: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
                    .frame(width: 38, height: 38)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    )

                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.primary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            trailing()
        }
    }
}

extension SettingsPageHeader where Trailing == EmptyView {
    init(systemImage: String, title: String, subtitle: String) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.trailing = { EmptyView() }
    }
}
