import AppKit
import QuickRouteAdapters
import QuickRouteCore
import SwiftUI

// MARK: - Shared Destination Detail Header

/// 所有出口编辑器顶部统一 Header：大图标 + 标题 + 一句话描述 + 右侧渠道属性胶囊 + 「启用此出口」大号开关。
private struct DestinationEditorHeader: View {
    let destination: DestinationConfig
    @Bindable var controller: AppController
    let subtitle: String
    var overrideName: String? = nil
    var overrideIsPublicChannel: Bool? = nil

    private var isSupported: Bool {
        controller.isDestinationSupported(destination.kind)
    }

    private var displayName: String {
        let candidate = (overrideName ?? destination.name).trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.isEmpty ? destination.name : candidate
    }

    private var isPublicChannel: Bool {
        overrideIsPublicChannel ?? destination.isPublicChannel
    }

    var body: some View {
        SettingsPageHeader(
            systemImage: DestinationVisuals.iconName(for: destination.kind),
            title: displayName,
            subtitle: subtitle
        ) {
            HStack(spacing: 10) {
                StatusPill(
                    text: isPublicChannel ? "公域" : "私域",
                    color: isPublicChannel ? .orange : .green
                )

                HStack(spacing: 6) {
                    Text("启用此出口")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { destination.isEnabled },
                            set: { newValue in
                                var updated = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
                                updated.isEnabled = newValue
                                Task {
                                    await controller.saveDestination(updated)
                                }
                            }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!isSupported)
                }
            }
        }
    }
}

// MARK: - Local Markdown Editor

struct MarkdownDestinationEditor: View {
    let destination: DestinationConfig
    @Bindable var controller: AppController

    @State private var settings: MarkdownDestinationSettings
    @State private var enableFrontmatter: Bool
    @State private var frontmatterText: String
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var isTesting = false

    init(
        destination: DestinationConfig,
        initialSettings: MarkdownDestinationSettings,
        controller: AppController
    ) {
        self.destination = destination
        self.controller = controller
        _settings = State(initialValue: initialSettings)
        let existingFrontmatter = initialSettings.frontmatterTemplate ?? ""
        _enableFrontmatter = State(initialValue: !existingFrontmatter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        _frontmatterText = State(initialValue: existingFrontmatter.isEmpty ? "created: {{iso8601}}\ntags: {{tags}}" : existingFrontmatter)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DestinationEditorHeader(
                    destination: destination,
                    controller: controller,
                    subtitle: "写入本地 Markdown 文件或 Obsidian Vault"
                )

                SettingsSection("根目录", systemImage: "folder") {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: settings.rootDirectoryPath.isEmpty ? "folder.badge.questionmark" : "folder.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(settings.rootDirectoryPath.isEmpty ? .orange : Color.accentColor)
                            .frame(width: 18)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(settings.rootDirectoryPath.isEmpty ? "尚未选择根目录" : settings.rootDirectoryPath)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(settings.rootDirectoryPath.isEmpty ? .orange : .primary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Text("支持 Obsidian Vault 或任意本地笔记文件夹")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button("选择根目录...") {
                            pickRootDirectory()
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }

                SettingsSection("写入模式与路径", systemImage: "doc.plaintext") {
                    SettingsRow(title: "写入模式") {
                        Picker("写入模式", selection: $settings.writeMode) {
                            Text("按日追加").tag(MarkdownDestinationSettings.WriteMode.appendDailyNote)
                            Text("独立文件").tag(MarkdownDestinationSettings.WriteMode.newFilePerCapture)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 210)
                    }

                    SettingsCardDivider()

                    if settings.writeMode == .appendDailyNote {
                        SettingsInputRow(
                            "Daily 文件命名",
                            placeholder: "yyyy-MM-dd'.md'",
                            text: $settings.dailyFilePattern
                        )
                    } else {
                        SettingsInputRow(
                            "独立文件命名",
                            placeholder: "yyyy-MM-dd-HHmmss'.md'",
                            text: $settings.newFilePattern
                        )
                    }

                    SettingsCardDivider()

                    SettingsInputRow(
                        "附件目录",
                        placeholder: "attachments",
                        text: $settings.attachmentsSubdir
                    )

                    SettingsCardDivider()

                    SettingsRow(title: "图片引用语法") {
                        Picker("图片引用语法", selection: $settings.imageLinkStyle) {
                            Text("标准 Markdown (![](...))").tag(MarkdownDestinationSettings.ImageLinkStyle.standardMarkdown)
                            Text("Obsidian Wikilink (![[...]])").tag(MarkdownDestinationSettings.ImageLinkStyle.obsidianWikilink)
                        }
                        .labelsHidden()
                        .frame(width: 230)
                    }
                }

                SettingsSection("条目模板与 Frontmatter", systemImage: "curlybraces") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("模板变量：{{HH:mm}}、{{text}}、{{images}}、{{tags}}、{{date}}")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)

                        SettingsCodeEditor(
                            text: $settings.entryTemplate,
                            minHeight: 72,
                            maxHeight: 96
                        )
                    }
                    .padding(14)

                    SettingsCardDivider()

                    SettingsRow(
                        title: "写入 YAML Frontmatter",
                        subtitle: "仅在新建文件顶部插入"
                    ) {
                        Toggle("", isOn: $enableFrontmatter)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    if enableFrontmatter {
                        SettingsCodeEditor(
                            text: $frontmatterText,
                            minHeight: 62,
                            maxHeight: 88
                        )
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                    }

                    SettingsCardDivider()

                    SettingsRow(
                        title: "条目末尾自动追加 #标签 行",
                        subtitle: "自动汇总正文中的标签"
                    ) {
                        Toggle("", isOn: $settings.appendTagsLine)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }

                if let statusMessage {
                    DiagnosticBanner(message: statusMessage, isError: statusIsError)
                }

                HStack(spacing: 10) {
                    Spacer()

                    Button("保存配置") {
                        Task {
                            await persistConfig()
                            statusMessage = "Markdown 配置已保存"
                            statusIsError = false
                        }
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task { await runConnectionTest() }
                    } label: {
                        HStack(spacing: 5) {
                            if isTesting {
                                ProgressView().controlSize(.mini)
                            }
                            Text(isTesting ? "测试中..." : "测试连接")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isTesting)
                }
            }
            .padding(24)
        }
        .onChange(of: settings.writeMode) { _, _ in
            Task { await persistConfig() }
        }
        .onChange(of: settings.imageLinkStyle) { _, _ in
            Task { await persistConfig() }
        }
        .onChange(of: settings.appendTagsLine) { _, _ in
            Task { await persistConfig() }
        }
        .onChange(of: enableFrontmatter) { _, _ in
            Task { await persistConfig() }
        }
        .onDisappear {
            guard controller.destinations.contains(where: { $0.id == destination.id }) else { return }
            Task { await persistConfig() }
        }
    }

    private func pickRootDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择 Markdown 根目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let url = panel.url {
            settings.rootDirectoryPath = url.path
            settings.bookmarkData = try? url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            Task {
                await persistConfig()
                statusMessage = "已授权根目录：\(url.path)"
                statusIsError = false
            }
        }
    }

    private func currentDestinationConfig() -> DestinationConfig {
        var resolvedSettings = settings
        resolvedSettings.frontmatterTemplate = enableFrontmatter ? frontmatterText : nil

        var updated = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
        updated.settings = .markdown(resolvedSettings)
        return updated
    }

    private func persistConfig() async {
        await controller.saveDestination(currentDestinationConfig())
    }

    private func runConnectionTest() async {
        isTesting = true
        defer { isTesting = false }

        let config = currentDestinationConfig()
        await controller.saveDestination(config)

        do {
            let summary = try await controller.testDestinationConnection(config)
            statusMessage = summary
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }
}

// MARK: - flomo Editor

struct FlomoDestinationEditor: View {
    let destination: DestinationConfig
    @Bindable var controller: AppController

    @State private var settings: FlomoDestinationSettings
    @State private var webhookURL: String
    @State private var webhookState: OnDemandSecretFieldState
    @State private var showSecret = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var isTesting = false

    init(
        destination: DestinationConfig,
        initialSettings: FlomoDestinationSettings,
        controller: AppController
    ) {
        self.destination = destination
        self.controller = controller
        _settings = State(initialValue: initialSettings)

        var initialState = OnDemandSecretFieldState()
        let cached = initialState.applyCacheLookup(
            controller.cachedKeychainSecretIfLoaded(forKey: initialSettings.webhookKeychainKey)
        ) ?? ""
        _webhookURL = State(initialValue: cached)
        _webhookState = State(initialValue: initialState)
    }

    private var hasUnsavedEdits: Bool {
        webhookState.isDirty(currentValue: webhookURL)
    }

    private var webhookPlaceholder: String {
        switch webhookState.loadState {
        case .loaded:
            return "https://flomoapp.com/iwh/..."
        case .unloaded:
            return "已存钥匙串或未配置（点击读取或输入新值）"
        case .loadFailed:
            return "钥匙串读取失败（点击重试或输入新值）"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DestinationEditorHeader(
                    destination: destination,
                    controller: controller,
                    subtitle: "通过专属 Webhook 写入 flomo 笔记"
                )

                SettingsSection("Webhook", systemImage: "key.fill") {
                    SettingsInputRow(
                        "Webhook URL",
                        placeholder: webhookPlaceholder,
                        text: $webhookURL,
                        isMonospaced: true,
                        isSecure: !showSecret
                    ) {
                        HStack(spacing: 6) {
                            if !webhookState.loadState.isLoaded {
                                Button(webhookState.loadState.isLoadFailed ? "重试" : "读取") {
                                    _ = loadWebhookOnDemand()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("按需从系统钥匙串读取 Webhook URL")
                            }

                            Button {
                                toggleShowSecret()
                            } label: {
                                Image(systemName: showSecret ? "eye.slash" : "eye")
                                    .font(.system(size: 12))
                                    .frame(width: 24, height: 20)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(showSecret ? "隐藏 Webhook URL" : "显示 Webhook URL")
                        }
                    }
                    .onSubmit {
                        Task { await saveSecretOnly() }
                    }
                }

                Text(
                    controller.isMediaHostConfigured
                        ? "已配置全局 Cloudflare R2 图床，带图发送时将自动上传并附带 Markdown 图片链接"
                        : "未配置图床，带图发送时将降级仅发送文字（可在「图床与媒体」配置 R2）"
                )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                if let statusMessage {
                    DiagnosticBanner(message: statusMessage, isError: statusIsError)
                }

                HStack(spacing: 10) {
                    if hasUnsavedEdits {
                        StatusPill(text: "有未保存凭据修改", color: .orange)
                    }

                    Spacer()

                    Button("保存配置") {
                        Task { await saveSecretOnly() }
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task { await runConnectionTest() }
                    } label: {
                        HStack(spacing: 5) {
                            if isTesting {
                                ProgressView().controlSize(.mini)
                            }
                            Text(isTesting ? "检查中..." : "测试连接")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isTesting)
                }
            }
            .padding(24)
        }
        .onAppear {
            syncFromCacheIfLoaded()
        }
        .onDisappear {
            guard controller.destinations.contains(where: { $0.id == destination.id }) else { return }
            if webhookState.shouldPersist(currentValue: webhookURL) {
                let value = SecretFieldDirtyTracker.normalize(webhookURL)
                if (try? controller.saveKeychainSecret(value, forKey: settings.webhookKeychainKey)) != nil {
                    webhookState.markSaved(value)
                }
            }
        }
    }

    private func syncFromCacheIfLoaded() {
        guard !webhookState.shouldPersist(currentValue: webhookURL) else { return }
        if let cached = webhookState.applyCacheLookup(
            controller.cachedKeychainSecretIfLoaded(forKey: settings.webhookKeychainKey)
        ), webhookURL != cached {
            webhookURL = cached
        }
    }

    @discardableResult
    private func loadWebhookOnDemand() -> Bool {
        let result = controller.loadKeychainSecretResult(forKey: settings.webhookKeychainKey)
        if let loaded = webhookState.applyLoadResult(result) {
            if !webhookState.shouldPersist(currentValue: webhookURL) || webhookURL.isEmpty {
                webhookURL = loaded
            }
            if statusIsError {
                statusMessage = nil
                statusIsError = false
            }
            return true
        }
        if let error = result.error {
            statusMessage = error.errorDescription ?? error.localizedDescription
            statusIsError = true
        }
        return false
    }

    private func toggleShowSecret() {
        if showSecret {
            showSecret = false
            return
        }
        if !webhookState.loadState.isLoaded,
           !webhookState.shouldPersist(currentValue: webhookURL) {
            if loadWebhookOnDemand() {
                showSecret = true
            }
            return
        }
        showSecret = true
    }

    private func saveSecretOnly() async {
        do {
            let savedMessage: String
            if webhookState.shouldPersist(currentValue: webhookURL) {
                let trimmed = SecretFieldDirtyTracker.normalize(webhookURL)
                try controller.saveKeychainSecret(trimmed, forKey: settings.webhookKeychainKey)
                webhookState.markSaved(trimmed)
                savedMessage = trimmed.isEmpty ? "已清除 flomo Webhook" : "Webhook 已保存"
            } else if !webhookState.loadState.isLoaded {
                guard loadWebhookOnDemand() else { return }
                savedMessage = SecretFieldDirtyTracker.normalize(webhookURL).isEmpty
                    ? "尚未配置 flomo Webhook"
                    : "Webhook 配置已读取（未变更）"
            } else {
                savedMessage = SecretFieldDirtyTracker.normalize(webhookURL).isEmpty
                    ? "flomo 配置已保存（未设置 Webhook）"
                    : "Webhook 已保存"
            }

            var updated = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
            updated.settings = .flomo(settings)
            await controller.saveDestination(updated)
            statusMessage = savedMessage
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func runConnectionTest() async {
        isTesting = true
        defer { isTesting = false }

        do {
            if webhookState.shouldPersist(currentValue: webhookURL) {
                let trimmed = SecretFieldDirtyTracker.normalize(webhookURL)
                try controller.saveKeychainSecret(trimmed, forKey: settings.webhookKeychainKey)
                webhookState.markSaved(trimmed)
            }

            var config = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
            config.settings = .flomo(settings)
            await controller.saveDestination(config)

            let summary = try await controller.testDestinationConnection(config)
            syncFromCacheIfLoaded()
            statusMessage = summary
            statusIsError = false
        } catch {
            syncFromCacheIfLoaded()
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }
}

// MARK: - Custom Webhook Editor

struct CustomWebhookDestinationEditor: View {
    let destination: DestinationConfig
    @Bindable var controller: AppController

    @State private var name: String
    @State private var isPublicChannel: Bool
    @State private var settings: CustomWebhookSettings
    @State private var secretHeaderValues: [UUID: String]
    @State private var secretHeaderStates: [UUID: OnDemandSecretFieldState]
    @State private var extraFormRows: [ExtraFormFieldRow]
    @State private var isDiagnosticsExpanded = false
    @State private var diagnosticMessage: String?
    @State private var diagnosticIsError = false
    @State private var isTesting = false

    private struct ExtraFormFieldRow: Identifiable {
        let id: UUID
        var key: String
        var value: String
    }

    private static let bodyVariables: [String] = [
        "{{text_json}}",
        "{{text_raw}}",
        "{{title_or_first_line_json}}",
        "{{tags_json_array}}",
        "{{image_urls_json_array}}",
        "{{first_image_url_json}}",
        "{{created_at_iso}}"
    ]

    init(
        destination: DestinationConfig,
        initialSettings: CustomWebhookSettings,
        controller: AppController
    ) {
        self.destination = destination
        self.controller = controller
        _name = State(initialValue: destination.name)
        _isPublicChannel = State(initialValue: destination.isPublicChannel)
        _settings = State(initialValue: initialSettings)

        var initialValues: [UUID: String] = [:]
        var initialStates: [UUID: OnDemandSecretFieldState] = [:]
        for entry in initialSettings.headers where entry.isSecret {
            var state = OnDemandSecretFieldState()
            if let key = entry.keychainKey,
               let cached = state.applyCacheLookup(controller.cachedKeychainSecretIfLoaded(forKey: key)) {
                initialValues[entry.id] = cached
            }
            initialStates[entry.id] = state
        }
        _secretHeaderValues = State(initialValue: initialValues)
        _secretHeaderStates = State(initialValue: initialStates)

        let rows = initialSettings.mediaUploadStep.extraFormFields
            .keys
            .sorted()
            .map { ExtraFormFieldRow(id: UUID(), key: $0, value: initialSettings.mediaUploadStep.extraFormFields[$0] ?? "") }
        _extraFormRows = State(initialValue: rows)
    }

    private var hasUnsavedSecretEdits: Bool {
        settings.headers.contains { entry in
            guard entry.isSecret else { return false }
            let state = secretHeaderStates[entry.id] ?? OnDemandSecretFieldState()
            return state.isDirty(currentValue: secretHeaderValues[entry.id] ?? "")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DestinationEditorHeader(
                    destination: destination,
                    controller: controller,
                    subtitle: "连接个人站点或任意 REST HTTP 接口",
                    overrideName: name,
                    overrideIsPublicChannel: isPublicChannel
                )

                basicSection
                endpointSection
                headersSection
                mediaUploadSection
                bodyTemplateSection
                testAndDiagnosticsSection
            }
            .padding(24)
        }
        .onAppear {
            syncSecretsFromCacheIfLoaded()
        }
        .onChange(of: isPublicChannel) { _, _ in
            Task { _ = await persistAll() }
        }
        .onChange(of: settings.method) { _, _ in
            Task { _ = await persistAll() }
        }
        .onChange(of: settings.mediaUploadStep.isEnabled) { _, _ in
            Task { _ = await persistAll() }
        }
        .onDisappear {
            guard controller.destinations.contains(where: { $0.id == destination.id }) else { return }
            Task { _ = await persistAll() }
        }
    }

    private var basicSection: some View {
        SettingsSection("基本信息", systemImage: "tag") {
            SettingsInputRow(
                "出口名称",
                placeholder: "例如：个人站点草稿 / Memos",
                text: $name,
                isMonospaced: false
            )

            SettingsCardDivider()

            SettingsRow(
                title: "公开渠道保护",
                subtitle: "开启后每次打开浮窗默认不勾选"
            ) {
                Toggle("", isOn: $isPublicChannel)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }
    }

    private var endpointSection: some View {
        SettingsSection("主请求配置", systemImage: "arrow.up.right.circle") {
            HStack(alignment: .center, spacing: 10) {
                Picker("Method", selection: $settings.method) {
                    ForEach(CustomWebhookSettings.HTTPMethod.allCases, id: \.self) { method in
                        Text(method.rawValue).tag(method)
                    }
                }
                .labelsHidden()
                .frame(width: 86)

                TextField("https://api.example.com/v1/contents", text: $settings.endpointURL)
                    .dandriftTextField(monospaced: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var headersSection: some View {
        SettingsSection("请求头 (Headers)", systemImage: "list.bullet.rectangle") {
            HStack(spacing: 6) {
                Button("+ 浏览器 User-Agent") {
                    insertBrowserUserAgentHeader()
                }
                .controlSize(.small)
                .buttonStyle(.bordered)

                Button("+ 添加 Header") {
                    settings.headers.append(
                        CustomWebhookSettings.HeaderEntry(key: "", value: "", isSecret: false)
                    )
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }
        } content: {
            if settings.headers.isEmpty {
                SettingsRow(
                    title: "暂无自定义请求头"
                ) {
                    EmptyView()
                }
            } else {
                HStack(spacing: 8) {
                    Text("Header Name")
                        .frame(width: 140, alignment: .leading)
                    Text("Header Value")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("敏感")
                        .frame(width: 34, alignment: .center)
                    Spacer()
                        .frame(width: 24)
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 9)
                .padding(.bottom, 6)

                SettingsCardDivider()

                ForEach(Array($settings.headers.enumerated()), id: \.element.id) { index, $entry in
                    if index > 0 {
                        SettingsCardDivider()
                    }
                    headerRow(entry: $entry)
                }
            }
        }
    }

    private func headerRow(entry: Binding<CustomWebhookSettings.HeaderEntry>) -> some View {
        let entryID = entry.wrappedValue.id
        let isSecret = entry.wrappedValue.isSecret
        let fieldState = secretHeaderStates[entryID] ?? OnDemandSecretFieldState()
        let currentSecretValue = secretHeaderValues[entryID] ?? ""
        let secretPlaceholder: String = switch fieldState.loadState {
        case .loaded:
            "Header Value"
        case .unloaded:
            "已存钥匙串或未配置（点击读取或输入新值）"
        case .loadFailed:
            "钥匙串读取失败（点击重试或输入新值）"
        }

        return HStack(alignment: .center, spacing: 8) {
            TextField("Header Name", text: entry.key)
                .dandriftTextField(monospaced: true)
                .frame(width: 140)

            Group {
                if isSecret {
                    SecureField(
                        secretPlaceholder,
                        text: Binding(
                            get: { secretHeaderValues[entryID] ?? "" },
                            set: { secretHeaderValues[entryID] = $0 }
                        )
                    )
                } else {
                    TextField("Header Value", text: entry.value)
                }
            }
            .dandriftTextField(monospaced: true)
            .frame(maxWidth: .infinity)

            if isSecret,
               !fieldState.loadState.isLoaded,
               !fieldState.shouldPersist(currentValue: currentSecretValue),
               let key = entry.wrappedValue.keychainKey,
               !key.isEmpty {
                Button(fieldState.loadState.isLoadFailed ? "重试" : "读取") {
                    _ = loadSecretHeaderOnDemand(entryID: entryID, keychainKey: key)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help("按需从系统钥匙串读取此请求头凭据")
            }

            Toggle(isOn: Binding(
                get: { entry.wrappedValue.isSecret },
                set: { newValue in
                    toggleHeaderSecret(entry: entry, isSecret: newValue)
                }
            )) {
                Image(systemName: isSecret ? "lock.fill" : "lock.open")
                    .font(.system(size: 11))
                    .foregroundStyle(isSecret ? .orange : .secondary)
                    .frame(width: 18, height: 18)
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .frame(width: 34)
            .help("标记为敏感字段")

            Button {
                removeHeader(id: entryID)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("删除此请求头")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var mediaUploadSection: some View {
        SettingsSection("两步媒体上传（可选）", systemImage: "photo.on.rectangle") {
            SettingsRow(
                title: "启用两步图片上传",
                subtitle: "先上传图片获取 URL，再发送主请求"
            ) {
                Toggle("", isOn: $settings.mediaUploadStep.isEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            if settings.mediaUploadStep.isEnabled {
                SettingsCardDivider()

                SettingsInputRow(
                    "上传 URL",
                    placeholder: "https://api.example.com/v1/media/upload",
                    text: $settings.mediaUploadStep.endpointURL
                )

                SettingsCardDivider()

                SettingsInputRow(
                    "文件字段名",
                    placeholder: "file",
                    text: $settings.mediaUploadStep.fileFieldName
                )

                SettingsCardDivider()

                SettingsInputRow(
                    "响应提取路径",
                    placeholder: "data.url",
                    text: $settings.mediaUploadStep.responseURLPath
                )

                SettingsCardDivider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("附加表单字段（可选）")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("+ 添加字段") {
                            extraFormRows.append(ExtraFormFieldRow(id: UUID(), key: "", value: ""))
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }

                    ForEach($extraFormRows) { $row in
                        HStack(spacing: 8) {
                            TextField("字段名", text: $row.key)
                                .dandriftTextField(monospaced: true)
                                .frame(width: 140)
                            TextField("字段值", text: $row.value)
                                .dandriftTextField(monospaced: true)
                            Button {
                                extraFormRows.removeAll { $0.id == row.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    private var bodyTemplateSection: some View {
        SettingsSection("Body 模板编辑器", systemImage: "curlybraces") {
            VStack(alignment: .leading, spacing: 10) {
                Text("点击插入模板变量")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(Self.bodyVariables, id: \.self) { variable in
                        Button {
                            insertTemplateVariable(variable)
                        } label: {
                            Text(variable)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(Color.primary.opacity(0.055))
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                SettingsCodeEditor(
                    text: $settings.bodyTemplate,
                    minHeight: 120
                )
            }
            .padding(14)
        }
    }

    private var testAndDiagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if hasUnsavedSecretEdits {
                    StatusPill(text: "有未保存凭据修改", color: .orange)
                }

                Spacer()

                Button("保存配置") {
                    Task {
                        if await persistAll() != nil {
                            diagnosticMessage = "配置已保存"
                            diagnosticIsError = false
                            isDiagnosticsExpanded = true
                        }
                    }
                }
                .buttonStyle(.bordered)

                Button {
                    Task { await runTestRequest() }
                } label: {
                    HStack(spacing: 5) {
                        if isTesting {
                            ProgressView().controlSize(.mini)
                        }
                        Text(isTesting ? "请求发送中..." : "发送测试请求")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isTesting)
            }

            DandriftCard(cornerRadius: 12, padding: 14) {
                DisclosureGroup("响应诊断预览", isExpanded: $isDiagnosticsExpanded) {
                    Group {
                        if let diagnosticMessage {
                            DiagnosticBanner(
                                message: diagnosticMessage,
                                isError: diagnosticIsError,
                                selectable: true
                            )
                            .padding(.top, 8)
                        } else {
                            Text("发送测试请求后将在此显示响应状态与摘要")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .padding(.top, 6)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 12.5, weight: .medium))
            }
        }
    }

    // MARK: - Helpers

    private func syncSecretsFromCacheIfLoaded() {
        for entry in settings.headers where entry.isSecret {
            var state = secretHeaderStates[entry.id] ?? OnDemandSecretFieldState()
            let currentValue = secretHeaderValues[entry.id] ?? ""
            guard !state.shouldPersist(currentValue: currentValue),
                  let key = entry.keychainKey,
                  !key.isEmpty else {
                secretHeaderStates[entry.id] = state
                continue
            }
            if let cached = state.applyCacheLookup(controller.cachedKeychainSecretIfLoaded(forKey: key)) {
                secretHeaderValues[entry.id] = cached
            }
            secretHeaderStates[entry.id] = state
        }
    }

    @discardableResult
    private func loadSecretHeaderOnDemand(entryID: UUID, keychainKey: String) -> Bool {
        var state = secretHeaderStates[entryID] ?? OnDemandSecretFieldState()
        let result = controller.loadKeychainSecretResult(forKey: keychainKey)
        if let loaded = state.applyLoadResult(result) {
            let currentValue = secretHeaderValues[entryID] ?? ""
            if !state.shouldPersist(currentValue: currentValue) || currentValue.isEmpty {
                secretHeaderValues[entryID] = loaded
            }
            secretHeaderStates[entryID] = state
            if diagnosticIsError {
                diagnosticMessage = nil
                diagnosticIsError = false
            }
            return true
        }
        secretHeaderStates[entryID] = state
        if let error = result.error {
            diagnosticMessage = error.errorDescription ?? error.localizedDescription
            diagnosticIsError = true
            isDiagnosticsExpanded = true
        }
        return false
    }

    private func insertBrowserUserAgentHeader() {
        if let index = settings.headers.firstIndex(where: { $0.key.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
            settings.headers[index].isSecret = false
            settings.headers[index].keychainKey = nil
            settings.headers[index].value = CustomWebhookAdapter.browserUserAgent
            secretHeaderValues.removeValue(forKey: settings.headers[index].id)
            secretHeaderStates.removeValue(forKey: settings.headers[index].id)
        } else {
            settings.headers.append(
                CustomWebhookSettings.HeaderEntry(
                    key: "User-Agent",
                    value: CustomWebhookAdapter.browserUserAgent,
                    isSecret: false
                )
            )
        }
    }

    private func toggleHeaderSecret(entry: Binding<CustomWebhookSettings.HeaderEntry>, isSecret: Bool) {
        var current = entry.wrappedValue
        if isSecret {
            let key = (current.keychainKey?.isEmpty == false)
                ? current.keychainKey!
                : "quickroute.webhook.\(destination.id.uuidString).header.\(current.id.uuidString)"
            if !current.value.isEmpty && (secretHeaderValues[current.id]?.isEmpty ?? true) {
                secretHeaderValues[current.id] = current.value
            }
            if secretHeaderStates[current.id] == nil {
                secretHeaderStates[current.id] = OnDemandSecretFieldState(savedValue: "")
            }
            current.isSecret = true
            current.keychainKey = key
            current.value = ""
        } else {
            let existingState = secretHeaderStates[current.id] ?? OnDemandSecretFieldState()
            let currentValue = secretHeaderValues[current.id] ?? ""
            if !existingState.loadState.isLoaded,
               !existingState.shouldPersist(currentValue: currentValue),
               let key = current.keychainKey,
               !key.isEmpty {
                guard loadSecretHeaderOnDemand(entryID: current.id, keychainKey: key) else {
                    return
                }
            }
            if let secret = secretHeaderValues[current.id], !secret.isEmpty {
                current.value = secret
            }
            if let key = current.keychainKey {
                try? controller.saveKeychainSecret("", forKey: key)
            }
            secretHeaderValues.removeValue(forKey: current.id)
            secretHeaderStates.removeValue(forKey: current.id)
            current.isSecret = false
            current.keychainKey = nil
        }
        entry.wrappedValue = current
    }

    private func removeHeader(id: UUID) {
        if let removed = settings.headers.first(where: { $0.id == id }),
           removed.isSecret,
           let key = removed.keychainKey {
            try? controller.saveKeychainSecret("", forKey: key)
        }
        secretHeaderValues.removeValue(forKey: id)
        secretHeaderStates.removeValue(forKey: id)
        settings.headers.removeAll { $0.id == id }
    }

    private func insertTemplateVariable(_ variable: String) {
        if settings.bodyTemplate.isEmpty {
            settings.bodyTemplate = variable
        } else if settings.bodyTemplate.hasSuffix("\n") || settings.bodyTemplate.hasSuffix(" ") {
            settings.bodyTemplate += variable
        } else {
            settings.bodyTemplate += " " + variable
        }
    }

    private func persistAll() async -> DestinationConfig? {
        var updatedSettings = settings

        var formDict: [String: String] = [:]
        for row in extraFormRows {
            let trimmedKey = row.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                formDict[trimmedKey] = row.value
            }
        }
        updatedSettings.mediaUploadStep.extraFormFields = formDict

        do {
            updatedSettings.headers = try updatedSettings.headers.map { entry in
                guard entry.isSecret else {
                    return entry
                }
                var copy = entry
                let key = (entry.keychainKey?.isEmpty == false)
                    ? entry.keychainKey!
                    : "quickroute.webhook.\(destination.id.uuidString).header.\(entry.id.uuidString)"
                var state = secretHeaderStates[entry.id] ?? OnDemandSecretFieldState()
                let secretValue = secretHeaderValues[entry.id] ?? ""
                if state.shouldPersist(currentValue: secretValue) {
                    try controller.saveKeychainSecret(secretValue, forKey: key)
                    state.markSaved(secretValue)
                    secretHeaderStates[entry.id] = state
                }
                copy.keychainKey = key
                copy.value = ""
                return copy
            }
        } catch {
            diagnosticMessage = error.localizedDescription
            diagnosticIsError = true
            isDiagnosticsExpanded = true
            return nil
        }

        var updatedConfig = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updatedConfig.name = trimmedName.isEmpty ? "自定义 HTTP" : trimmedName
        updatedConfig.isPublicChannel = isPublicChannel
        updatedConfig.settings = .customWebhook(updatedSettings)

        await controller.saveDestination(updatedConfig)
        return updatedConfig
    }

    private func runTestRequest() async {
        isTesting = true
        defer { isTesting = false }

        guard let config = await persistAll() else {
            return
        }

        do {
            let result = try await controller.testDestinationConnection(config)
            syncSecretsFromCacheIfLoaded()
            diagnosticMessage = result
            diagnosticIsError = false
        } catch {
            syncSecretsFromCacheIfLoaded()
            diagnosticMessage = error.localizedDescription
            diagnosticIsError = true
        }
        isDiagnosticsExpanded = true
    }
}

// MARK: - X Editor

struct XDestinationEditor: View {
    let destination: DestinationConfig
    @Bindable var controller: AppController

    @State private var settings: XDestinationSettings
    @State private var typefullyAPIKey: String
    @State private var showTypefullyAPIKey = false
    @State private var typefullySocialSets: [TypefullySocialSetOption] = []
    @State private var isLoadingTypefullySets = false
    @State private var typefullyFetchError: String?
    @State private var typefullyAccountNotice: String?
    @State private var isTypefullyManualIDExpanded = false
    @State private var typefullyFetchGeneration = 0
    @State private var bufferAPIKey: String
    @State private var showBufferAPIKey = false
    @State private var credentialState: OnDemandXCredentialState
    @State private var bufferChannels: [BufferChannelOption] = []
    @State private var isLoadingBufferChannels = false
    @State private var bufferFetchError: String?
    @State private var bufferAccountNotice: String?
    @State private var isBufferManualIDExpanded = false
    @State private var bufferFetchGeneration = 0
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var isAuthorizing = false
    @State private var isTesting = false

    init(
        destination: DestinationConfig,
        initialSettings: XDestinationSettings,
        controller: AppController
    ) {
        self.destination = destination
        self.controller = controller
        _settings = State(initialValue: initialSettings)

        var initialState = OnDemandXCredentialState()
        var initialTypefully = ""
        var initialBuffer = ""

        switch initialSettings.mode {
        case .typefullyAPI:
            let key = Self.resolvedKeychainKey(
                initialSettings.typefullyAPIKeyKeychainKey,
                fallback: XDestinationSettings.defaultTypefullyAPIKeyKeychainKey
            )
            initialTypefully = initialState.typefully.applyCacheLookup(
                controller.cachedKeychainSecretIfLoaded(forKey: key)
            ) ?? ""
        case .bufferAPI:
            let key = Self.resolvedKeychainKey(
                initialSettings.bufferAPIKeyKeychainKey,
                fallback: XDestinationSettings.defaultBufferAPIKeyKeychainKey
            )
            initialBuffer = initialState.buffer.applyCacheLookup(
                controller.cachedKeychainSecretIfLoaded(forKey: key)
            ) ?? ""
        case .oauth2PKCE:
            initialState.applyOAuthCacheLookup(controller.cachedXCredentialsLookup(for: destination))
        case .webIntent:
            break
        }

        _typefullyAPIKey = State(initialValue: initialTypefully)
        _bufferAPIKey = State(initialValue: initialBuffer)
        _credentialState = State(initialValue: initialState)
    }

    private var hasUnsavedTypefullyKey: Bool {
        credentialState.shouldPersistTypefully(currentValue: typefullyAPIKey)
    }

    private var hasUnsavedBufferKey: Bool {
        credentialState.shouldPersistBuffer(currentValue: bufferAPIKey)
    }

    private var hasUnsavedSecretEdits: Bool {
        credentialState.hasUnsavedSecretEdits(
            mode: settings.mode,
            typefullyKey: typefullyAPIKey,
            bufferKey: bufferAPIKey
        )
    }

    private var typefullyKeyPlaceholder: String {
        switch credentialState.typefully.loadState {
        case .loaded:
            return "typ_..."
        case .unloaded:
            return "已存钥匙串或未配置（点击读取或输入新值）"
        case .loadFailed:
            return "钥匙串读取失败（点击重试或输入新值）"
        }
    }

    private var bufferKeyPlaceholder: String {
        switch credentialState.buffer.loadState {
        case .loaded:
            return "Buffer API Key"
        case .unloaded:
            return "已存钥匙串或未配置（点击读取或输入新值）"
        case .loadFailed:
            return "钥匙串读取失败（点击重试或输入新值）"
        }
    }

    private var modeDescription: String {
        switch settings.mode {
        case .webIntent:
            return "无需 API Key，打开网页预填正文；带图时自动复制首图（不支持自动拆分 Thread）"
        case .typefullyAPI:
            return "通过 Typefully API v2 发推或加入队列，支持多图直传与可配置长文发布策略"
        case .bufferAPI:
            return "通过 Buffer GraphQL API 发布或排期；支持可配置长文策略，需搭配图床直传图片（否则带图降级仅发文字）"
        case .oauth2PKCE:
            return "使用自己的 X App Client ID 授权直发，支持图文与可配置长文发布策略"
        }
    }

    private var longPostStrategyDescription: String {
        switch settings.longPostStrategy {
        case .autoSplitThread:
            return "超出 280 加权字符时自动按语义拆分为多条 Thread（适配普通 X 账号）"
        case .singlePostWithThreadFallback:
            return "优先作为单条长文发布（适配 X Premium）；若账号不支持长文并返回超限错误，自动降级拆分为 Thread 重试"
        case .singlePostOnly:
            return "始终作为单条长文发布（需 X Premium）；超限报错时直接失败并进入重试队列，不自动拆条"
        }
    }

    private var longPostStrategySection: some View {
        SettingsSection("长文发布策略", systemImage: "text.alignleft") {
            SettingsRow(
                title: "超 280 字长文",
                subtitle: longPostStrategyDescription
            ) {
                Picker("长文发布策略", selection: $settings.longPostStrategy) {
                    Text("自动拆分为 Thread").tag(XDestinationSettings.LongPostStrategy.autoSplitThread)
                    Text("单条优先（失败自动拆 Thread）").tag(XDestinationSettings.LongPostStrategy.singlePostWithThreadFallback)
                    Text("仅发单条长文（X Premium）").tag(XDestinationSettings.LongPostStrategy.singlePostOnly)
                }
                .labelsHidden()
                .frame(width: 230)
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DestinationEditorHeader(
                    destination: destination,
                    controller: controller,
                    subtitle: "支持网页 Intent、Typefully、Buffer 或 OAuth 2.0 发布"
                )

                SettingsSection("发送模式", systemImage: "paperplane") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("发送模式", selection: $settings.mode) {
                            Text("网页 Intent").tag(XDestinationSettings.Mode.webIntent)
                            Text("Typefully").tag(XDestinationSettings.Mode.typefullyAPI)
                            Text("Buffer").tag(XDestinationSettings.Mode.bufferAPI)
                            Text("OAuth 2.0").tag(XDestinationSettings.Mode.oauth2PKCE)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        Text(modeDescription)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                }

                if settings.mode != .webIntent {
                    longPostStrategySection
                }

                switch settings.mode {
                case .oauth2PKCE:
                    oauthConfigurationSection
                    oauthCredentialsSection
                case .typefullyAPI:
                    typefullyConfigurationSection
                case .bufferAPI:
                    bufferConfigurationSection
                case .webIntent:
                    EmptyView()
                }

                if let statusMessage {
                    DiagnosticBanner(message: statusMessage, isError: statusIsError)
                }

                HStack(spacing: 10) {
                    if hasUnsavedSecretEdits {
                        StatusPill(text: "有未保存凭据修改", color: .orange)
                    }

                    Spacer()

                    Button("保存配置") {
                        Task { await saveAllAndShowStatus() }
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task { await runConnectionTest() }
                    } label: {
                        HStack(spacing: 5) {
                            if isTesting {
                                ProgressView().controlSize(.mini)
                            }
                            Text(isTesting ? "测试中..." : "测试连接")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isTesting || isAuthorizing)
                }
            }
            .padding(24)
        }
        .onAppear {
            syncActiveModeFromCache(for: settings.mode)
            triggerAutoFetchForCurrentModeIfNeeded()
        }
        .onChange(of: settings.mode) { _, newMode in
            statusMessage = nil
            syncActiveModeFromCache(for: newMode)
            Task { await persistConfig() }
            if newMode == .typefullyAPI && typefullySocialSets.isEmpty && !trimmedTypefullyAPIKey.isEmpty {
                Task { await fetchTypefullySets(replaceUnmatched: false) }
            } else if newMode == .bufferAPI && bufferChannels.isEmpty && !trimmedBufferAPIKey.isEmpty {
                Task { await fetchBufferChannelsList(replaceUnmatched: false) }
            }
        }
        .onChange(of: settings.typefullySocialSetID) { _, _ in
            if typefullySocialSets.count > 1 {
                typefullyAccountNotice = nil
            }
            Task { await persistConfig() }
        }
        .onChange(of: settings.typefullyPublishMode) { _, _ in
            Task { await persistConfig() }
        }
        .onChange(of: settings.bufferChannelID) { _, _ in
            if bufferChannels.count > 1 {
                bufferAccountNotice = nil
            }
            Task { await persistConfig() }
        }
        .onChange(of: settings.bufferPublishMode) { _, _ in
            Task { await persistConfig() }
        }
        .onChange(of: settings.longPostStrategy) { _, _ in
            Task { await persistConfig() }
        }
        .onDisappear {
            guard controller.destinations.contains(where: { $0.id == destination.id }) else { return }
            persistSecretsBestEffort()
            Task { await persistConfig() }
        }
    }

    private var trimmedTypefullyAPIKey: String {
        typefullyAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedTypefullySocialSetID: String {
        settings.typefullySocialSetID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedBufferAPIKey: String {
        bufferAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedBufferChannelID: String {
        settings.bufferChannelID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var typefullyAccountRowSubtitle: String {
        if isLoadingTypefullySets {
            return "正在拉取 Social Set 列表..."
        }
        if !typefullySocialSets.isEmpty {
            return "共 \(typefullySocialSets.count) 个可用账号，选择后自动保存 ID"
        }
        if typefullyFetchError != nil {
            return "拉取失败，可重试刷新或展开下方手动输入 ID"
        }
        if trimmedTypefullyAPIKey.isEmpty {
            if credentialState.typefully.loadState.isLoaded {
                return "输入并保存 API Key 后自动获取账号列表"
            }
            return "点击「读取」或「获取账号」按需读取钥匙串密钥"
        }
        return "点击「获取账号」或「保存配置」拉取可用账号"
    }

    private var bufferAccountRowSubtitle: String {
        if isLoadingBufferChannels {
            return "正在查询组织与渠道列表..."
        }
        if !bufferChannels.isEmpty {
            let xCount = bufferChannels.filter(\.isXChannel).count
            if xCount > 0 {
                return "已置顶 \(xCount) 个 X 渠道（共 \(bufferChannels.count) 个），选择后自动保存 ID"
            }
            return "共 \(bufferChannels.count) 个可用渠道，选择后自动保存 ID"
        }
        if bufferFetchError != nil {
            return "拉取失败，可重试刷新或展开下方手动输入 ID"
        }
        if trimmedBufferAPIKey.isEmpty {
            if credentialState.buffer.loadState.isLoaded {
                return "输入并保存 API Key 后自动获取渠道列表"
            }
            return "点击「读取」或「获取渠道」按需读取钥匙串密钥"
        }
        return "点击「获取渠道」或「保存配置」拉取可用渠道"
    }

    private var typefullyConfigurationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsSection("Typefully API 配置", systemImage: "key.fill") {
                SettingsInputRow(
                    "API Key",
                    placeholder: typefullyKeyPlaceholder,
                    text: $typefullyAPIKey,
                    isMonospaced: true,
                    isSecure: !showTypefullyAPIKey
                ) {
                    HStack(spacing: 6) {
                        if !credentialState.typefully.loadState.isLoaded {
                            Button(credentialState.typefully.loadState.isLoadFailed ? "重试" : "读取") {
                                _ = loadTypefullyKeyOnDemand()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("按需从系统钥匙串读取 Typefully API Key")
                        }

                        Button {
                            toggleShowTypefullyKey()
                        } label: {
                            Image(systemName: showTypefullyAPIKey ? "eye.slash" : "eye")
                                .font(.system(size: 12))
                                .frame(width: 24, height: 20)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(showTypefullyAPIKey ? "隐藏 API Key" : "显示 API Key")
                    }
                }
                .onChange(of: typefullyAPIKey) { _, newValue in
                    if credentialState.typefully.isDirty(currentValue: newValue) {
                        typefullyFetchError = nil
                    }
                }
                .onSubmit {
                    Task { await saveTypefullyKeyAndFetch() }
                }

                SettingsCardDivider()

                SettingsRow(
                    title: "目标账号",
                    subtitle: typefullyAccountRowSubtitle
                ) {
                    HStack(spacing: 8) {
                        Picker("Social Set", selection: $settings.typefullySocialSetID) {
                            if trimmedTypefullySocialSetID.isEmpty {
                                Text(typefullySocialSets.isEmpty ? "暂无账号" : "请选择账号...")
                                    .tag("")
                            }
                            ForEach(typefullySocialSets) { option in
                                Text(option.pickerTitle).tag(option.id)
                            }
                            if !trimmedTypefullySocialSetID.isEmpty,
                               !typefullySocialSets.contains(where: { $0.id == trimmedTypefullySocialSetID }) {
                                Text("已填 ID：\(trimmedTypefullySocialSetID)")
                                    .tag(settings.typefullySocialSetID)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                        .disabled(
                            isLoadingTypefullySets
                                || (typefullySocialSets.isEmpty && trimmedTypefullySocialSetID.isEmpty)
                        )

                        Button {
                            Task { await saveTypefullyKeyAndFetch() }
                        } label: {
                            HStack(spacing: 4) {
                                if isLoadingTypefullySets {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11))
                                }
                                Text(isLoadingTypefullySets ? "获取中" : (typefullySocialSets.isEmpty ? "获取账号" : "刷新"))
                                    .font(.system(size: 11.5))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(
                            isLoadingTypefullySets
                                || (trimmedTypefullyAPIKey.isEmpty && credentialState.typefully.loadState.isLoadedEmpty)
                        )
                        .help("按需读取或保存 API Key 并拉取 Social Set 列表")
                    }
                }

                if let typefullyFetchError {
                    DiagnosticBanner(message: typefullyFetchError, isError: true)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                }

                SettingsCardDivider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("已选 Social Set ID")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)

                        if trimmedTypefullySocialSetID.isEmpty {
                            Text("未选择")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        } else {
                            Text(trimmedTypefullySocialSetID)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }

                        Spacer()

                        if let typefullyAccountNotice {
                            StatusPill(text: typefullyAccountNotice, color: .green)
                        }
                    }

                    DisclosureGroup("手动输入 ID（备用兜底）", isExpanded: $isTypefullyManualIDExpanded) {
                        TextField("例如：12345", text: $settings.typefullySocialSetID)
                            .dandriftTextField(monospaced: true)
                            .padding(.top, 6)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

                SettingsCardDivider()

                SettingsRow(
                    title: "发布方式",
                    subtitle: typefullyPublishModeSubtitle
                ) {
                    Picker("发布方式", selection: $settings.typefullyPublishMode) {
                        Text("立即发布").tag(XDestinationSettings.TypefullyPublishMode.now)
                        Text("加入队列").tag(XDestinationSettings.TypefullyPublishMode.nextFreeSlot)
                        Text("仅存草稿").tag(XDestinationSettings.TypefullyPublishMode.draft)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
            }

            Text("API Key 仅保存在 macOS Keychain；保存密钥后将自动拉取可用 Social Set，也可手动展开输入 ID。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }

    private var typefullyPublishModeSubtitle: String {
        switch settings.typefullyPublishMode {
        case .now:
            return "提交后立即发布到 X"
        case .nextFreeSlot:
            return "加入 Typefully 发布队列"
        case .draft:
            return "仅保存到 Typefully 草稿箱"
        }
    }

    private var bufferConfigurationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsSection("Buffer API 配置", systemImage: "key.fill") {
                SettingsInputRow(
                    "API Key",
                    placeholder: bufferKeyPlaceholder,
                    text: $bufferAPIKey,
                    isMonospaced: true,
                    isSecure: !showBufferAPIKey
                ) {
                    HStack(spacing: 6) {
                        if !credentialState.buffer.loadState.isLoaded {
                            Button(credentialState.buffer.loadState.isLoadFailed ? "重试" : "读取") {
                                _ = loadBufferKeyOnDemand()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("按需从系统钥匙串读取 Buffer API Key")
                        }

                        Button {
                            toggleShowBufferKey()
                        } label: {
                            Image(systemName: showBufferAPIKey ? "eye.slash" : "eye")
                                .font(.system(size: 12))
                                .frame(width: 24, height: 20)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(showBufferAPIKey ? "隐藏 API Key" : "显示 API Key")
                    }
                }
                .onChange(of: bufferAPIKey) { _, newValue in
                    if credentialState.buffer.isDirty(currentValue: newValue) {
                        bufferFetchError = nil
                    }
                }
                .onSubmit {
                    Task { await saveBufferKeyAndFetch() }
                }

                SettingsCardDivider()

                SettingsRow(
                    title: "目标渠道",
                    subtitle: bufferAccountRowSubtitle
                ) {
                    HStack(spacing: 8) {
                        let xChannels = bufferChannels.filter(\.isXChannel)
                        let otherChannels = bufferChannels.filter { !$0.isXChannel }

                        Picker("Channel", selection: $settings.bufferChannelID) {
                            if trimmedBufferChannelID.isEmpty {
                                Text(bufferChannels.isEmpty ? "暂无渠道" : "请选择渠道...")
                                    .tag("")
                            }
                            ForEach(xChannels) { option in
                                Text(option.pickerTitle).tag(option.id)
                            }
                            if !xChannels.isEmpty && !otherChannels.isEmpty {
                                Divider()
                            }
                            ForEach(otherChannels) { option in
                                Text(option.pickerTitle).tag(option.id)
                            }
                            if !trimmedBufferChannelID.isEmpty,
                               !bufferChannels.contains(where: { $0.id == trimmedBufferChannelID }) {
                                Text("已填 ID：\(trimmedBufferChannelID)")
                                    .tag(settings.bufferChannelID)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                        .disabled(
                            isLoadingBufferChannels
                                || (bufferChannels.isEmpty && trimmedBufferChannelID.isEmpty)
                        )

                        Button {
                            Task { await saveBufferKeyAndFetch() }
                        } label: {
                            HStack(spacing: 4) {
                                if isLoadingBufferChannels {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11))
                                }
                                Text(isLoadingBufferChannels ? "获取中" : (bufferChannels.isEmpty ? "获取渠道" : "刷新"))
                                    .font(.system(size: 11.5))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(
                            isLoadingBufferChannels
                                || (trimmedBufferAPIKey.isEmpty && credentialState.buffer.loadState.isLoadedEmpty)
                        )
                        .help("按需读取或保存 API Key 并拉取 Buffer 渠道列表")
                    }
                }

                if let bufferFetchError {
                    DiagnosticBanner(message: bufferFetchError, isError: true)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                }

                SettingsCardDivider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("已选 Channel ID")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)

                        if trimmedBufferChannelID.isEmpty {
                            Text("未选择")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        } else {
                            Text(trimmedBufferChannelID)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }

                        Spacer()

                        if let bufferAccountNotice {
                            StatusPill(text: bufferAccountNotice, color: .green)
                        }
                    }

                    DisclosureGroup("手动输入 ID（备用兜底）", isExpanded: $isBufferManualIDExpanded) {
                        TextField("X 通道 ID（如 65f1a2...）", text: $settings.bufferChannelID)
                            .dandriftTextField(monospaced: true)
                            .padding(.top, 6)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

                SettingsCardDivider()

                SettingsRow(
                    title: "发布方式",
                    subtitle: bufferPublishModeSubtitle
                ) {
                    Picker("发布方式", selection: $settings.bufferPublishMode) {
                        Text("立即发布").tag(XDestinationSettings.BufferPublishMode.shareNow)
                        Text("加入队列").tag(XDestinationSettings.BufferPublishMode.addToQueue)
                        Text("下一条发布").tag(XDestinationSettings.BufferPublishMode.shareNext)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
            }

            Text(
                controller.isMediaHostConfigured
                    ? "API Key 仅保存在 macOS Keychain；已接入全局 Cloudflare R2 图床，Buffer 带图将自动上传并附带公开 HTTPS 图片链接。"
                    : "API Key 仅保存在 macOS Keychain；Buffer 仅支持公开 HTTPS 图片 URL，未配置图床时带图正文将降级仅发文字并提示（可在「图床与媒体」配置 R2）。"
            )
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }

    private var bufferPublishModeSubtitle: String {
        switch settings.bufferPublishMode {
        case .shareNow:
            return "提交后立即发布"
        case .addToQueue:
            return "加入 Buffer 发布队列"
        case .shareNext:
            return "排到队列下一条优先发布"
        }
    }

    private var oauthConfigurationSection: some View {
        SettingsSection("应用配置", systemImage: "app.badge.checkmark") {
            SettingsInputRow(
                "Client ID",
                placeholder: "X Developer App Client ID",
                text: $settings.clientID
            )

            SettingsCardDivider()

            SettingsInputRow(
                "回调地址",
                placeholder: "quickroute://oauth/x",
                text: $settings.oauthRedirectURI
            ) {
                if settings.oauthRedirectURI != XDestinationSettings.defaultOAuthRedirectURI {
                    Button("恢复默认") {
                        settings.oauthRedirectURI = XDestinationSettings.defaultOAuthRedirectURI
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var oauthStatusPresentation: (title: String, pillText: String, color: Color) {
        switch credentialState.oauthStatus {
        case .loaded where credentialState.hasOAuthCredentials == true:
            return ("已授权", "已授权", .green)
        case .loaded:
            return ("未授权", "未授权", .orange)
        case .unloaded:
            return ("点击「检查状态」按需读取钥匙串授权记录", "未检查", .secondary)
        case .loadFailed:
            return ("钥匙串读取失败，原授权状态未变更", "读取失败", .red)
        }
    }

    private var oauthCredentialsSection: some View {
        let presentation = oauthStatusPresentation
        return SettingsSection("授权状态", systemImage: "lock.fill") {
            SettingsRow(
                title: presentation.title
            ) {
                StatusPill(
                    text: presentation.pillText,
                    color: presentation.color
                )
            }

            SettingsCardDivider()

            HStack(spacing: 10) {
                if credentialState.hasOAuthCredentials == nil {
                    Button(credentialState.oauthStatus.isLoadFailed ? "重试检查" : "检查状态") {
                        refreshOAuthStatusOnDemand()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isAuthorizing || isTesting)
                }

                Button {
                    Task { await runOAuthAuthorization() }
                } label: {
                    HStack(spacing: 5) {
                        if isAuthorizing {
                            ProgressView().controlSize(.mini)
                        }
                        Text(isAuthorizing ? "授权中..." : (credentialState.hasOAuthCredentials == true ? "重新授权" : "授权登录"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(
                    isAuthorizing
                        || isTesting
                        || settings.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )

                Button("清除授权", role: .destructive) {
                    clearAuthorization()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(credentialState.hasOAuthCredentials == false || isAuthorizing || isTesting)

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func refreshOAuthStatusOnDemand() {
        let result = controller.checkXCredentialsStatus(for: destination)
        credentialState.applyOAuthStatusResult(result)
        if let error = result.error {
            statusMessage = error.errorDescription ?? error.localizedDescription
            statusIsError = true
        } else if statusIsError {
            statusMessage = nil
            statusIsError = false
        }
    }

    private static func resolvedKeychainKey(_ key: String, fallback: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private func syncActiveModeFromCache(for mode: XDestinationSettings.Mode) {
        switch mode {
        case .typefullyAPI:
            guard !hasUnsavedTypefullyKey else { return }
            let typefullyKey = Self.resolvedKeychainKey(
                settings.typefullyAPIKeyKeychainKey,
                fallback: XDestinationSettings.defaultTypefullyAPIKeyKeychainKey
            )
            if let cached = credentialState.typefully.applyCacheLookup(
                controller.cachedKeychainSecretIfLoaded(forKey: typefullyKey)
            ), typefullyAPIKey != cached {
                typefullyAPIKey = cached
            }
        case .bufferAPI:
            guard !hasUnsavedBufferKey else { return }
            let bufferKey = Self.resolvedKeychainKey(
                settings.bufferAPIKeyKeychainKey,
                fallback: XDestinationSettings.defaultBufferAPIKeyKeychainKey
            )
            if let cached = credentialState.buffer.applyCacheLookup(
                controller.cachedKeychainSecretIfLoaded(forKey: bufferKey)
            ), bufferAPIKey != cached {
                bufferAPIKey = cached
            }
        case .oauth2PKCE:
            credentialState.applyOAuthCacheLookup(controller.cachedXCredentialsLookup(for: destination))
        case .webIntent:
            break
        }
    }

    @discardableResult
    private func loadTypefullyKeyOnDemand() -> Bool {
        let typefullyKey = Self.resolvedKeychainKey(
            settings.typefullyAPIKeyKeychainKey,
            fallback: XDestinationSettings.defaultTypefullyAPIKeyKeychainKey
        )
        let result = controller.loadKeychainSecretResult(forKey: typefullyKey)
        if let loaded = credentialState.typefully.applyLoadResult(result) {
            if !hasUnsavedTypefullyKey || typefullyAPIKey.isEmpty {
                typefullyAPIKey = loaded
            }
            typefullyFetchError = nil
            return true
        }
        if let error = result.error {
            typefullyFetchError = redactedMessage(error.errorDescription ?? error.localizedDescription, secret: trimmedTypefullyAPIKey)
        }
        return false
    }

    @discardableResult
    private func loadBufferKeyOnDemand() -> Bool {
        let bufferKey = Self.resolvedKeychainKey(
            settings.bufferAPIKeyKeychainKey,
            fallback: XDestinationSettings.defaultBufferAPIKeyKeychainKey
        )
        let result = controller.loadKeychainSecretResult(forKey: bufferKey)
        if let loaded = credentialState.buffer.applyLoadResult(result) {
            if !hasUnsavedBufferKey || bufferAPIKey.isEmpty {
                bufferAPIKey = loaded
            }
            bufferFetchError = nil
            return true
        }
        if let error = result.error {
            bufferFetchError = redactedMessage(error.errorDescription ?? error.localizedDescription, secret: trimmedBufferAPIKey)
        }
        return false
    }

    private func toggleShowTypefullyKey() {
        if showTypefullyAPIKey {
            showTypefullyAPIKey = false
            return
        }
        if !credentialState.typefully.loadState.isLoaded && !hasUnsavedTypefullyKey {
            if loadTypefullyKeyOnDemand() {
                showTypefullyAPIKey = true
            }
            return
        }
        showTypefullyAPIKey = true
    }

    private func toggleShowBufferKey() {
        if showBufferAPIKey {
            showBufferAPIKey = false
            return
        }
        if !credentialState.buffer.loadState.isLoaded && !hasUnsavedBufferKey {
            if loadBufferKeyOnDemand() {
                showBufferAPIKey = true
            }
            return
        }
        showBufferAPIKey = true
    }

    private func saveActiveSecrets() throws {
        let typefullyKey = Self.resolvedKeychainKey(
            settings.typefullyAPIKeyKeychainKey,
            fallback: XDestinationSettings.defaultTypefullyAPIKeyKeychainKey
        )
        let bufferKey = Self.resolvedKeychainKey(
            settings.bufferAPIKeyKeychainKey,
            fallback: XDestinationSettings.defaultBufferAPIKeyKeychainKey
        )
        if hasUnsavedTypefullyKey {
            let trimmedTypefully = SecretFieldDirtyTracker.normalize(typefullyAPIKey)
            try controller.saveKeychainSecret(trimmedTypefully, forKey: typefullyKey)
            credentialState.typefully.markSaved(trimmedTypefully)
        }
        if hasUnsavedBufferKey {
            let trimmedBuffer = SecretFieldDirtyTracker.normalize(bufferAPIKey)
            try controller.saveKeychainSecret(trimmedBuffer, forKey: bufferKey)
            credentialState.buffer.markSaved(trimmedBuffer)
        }
    }

    private func persistSecretsBestEffort() {
        if hasUnsavedTypefullyKey {
            let typefullyKey = Self.resolvedKeychainKey(
                settings.typefullyAPIKeyKeychainKey,
                fallback: XDestinationSettings.defaultTypefullyAPIKeyKeychainKey
            )
            let trimmed = SecretFieldDirtyTracker.normalize(typefullyAPIKey)
            if (try? controller.saveKeychainSecret(trimmed, forKey: typefullyKey)) != nil {
                credentialState.typefully.markSaved(trimmed)
            }
        }
        if hasUnsavedBufferKey {
            let bufferKey = Self.resolvedKeychainKey(
                settings.bufferAPIKeyKeychainKey,
                fallback: XDestinationSettings.defaultBufferAPIKeyKeychainKey
            )
            let trimmed = SecretFieldDirtyTracker.normalize(bufferAPIKey)
            if (try? controller.saveKeychainSecret(trimmed, forKey: bufferKey)) != nil {
                credentialState.buffer.markSaved(trimmed)
            }
        }
    }

    private func currentDestinationConfig() -> DestinationConfig {
        var resolved = settings
        resolved.typefullySocialSetID = resolved.typefullySocialSetID.trimmingCharacters(in: .whitespacesAndNewlines)
        resolved.bufferChannelID = resolved.bufferChannelID.trimmingCharacters(in: .whitespacesAndNewlines)
        if resolved.oauthRedirectURI.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolved.oauthRedirectURI = XDestinationSettings.defaultOAuthRedirectURI
        }
        if resolved.typefullyAPIKeyKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolved.typefullyAPIKeyKeychainKey = XDestinationSettings.defaultTypefullyAPIKeyKeychainKey
        }
        if resolved.bufferAPIKeyKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolved.bufferAPIKeyKeychainKey = XDestinationSettings.defaultBufferAPIKeyKeychainKey
        }
        var updated = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
        updated.settings = .x(resolved)
        return updated
    }

    private func persistConfig() async {
        await controller.saveDestination(currentDestinationConfig())
    }

    private func triggerAutoFetchForCurrentModeIfNeeded() {
        switch settings.mode {
        case .typefullyAPI where !trimmedTypefullyAPIKey.isEmpty:
            Task { await fetchTypefullySets(replaceUnmatched: false) }
        case .bufferAPI where !trimmedBufferAPIKey.isEmpty:
            Task { await fetchBufferChannelsList(replaceUnmatched: false) }
        default:
            break
        }
    }

    private func saveTypefullyKeyAndFetch() async {
        let hadUnsaved = hasUnsavedTypefullyKey
        if hadUnsaved {
            do {
                try saveActiveSecrets()
                await persistConfig()
            } catch {
                typefullyFetchError = redactedMessage(error.localizedDescription, secret: trimmedTypefullyAPIKey)
                return
            }
        } else if !credentialState.typefully.loadState.isLoaded {
            guard loadTypefullyKeyOnDemand() else { return }
        }

        guard !trimmedTypefullyAPIKey.isEmpty else {
            typefullySocialSets = []
            typefullyFetchError = credentialState.typefully.loadState.isLoaded ? "请先输入并保存 Typefully API Key" : nil
            typefullyAccountNotice = nil
            return
        }
        await fetchTypefullySets(replaceUnmatched: hadUnsaved)
    }

    private func saveBufferKeyAndFetch() async {
        let hadUnsaved = hasUnsavedBufferKey
        if hadUnsaved {
            do {
                try saveActiveSecrets()
                await persistConfig()
            } catch {
                bufferFetchError = redactedMessage(error.localizedDescription, secret: trimmedBufferAPIKey)
                return
            }
        } else if !credentialState.buffer.loadState.isLoaded {
            guard loadBufferKeyOnDemand() else { return }
        }

        guard !trimmedBufferAPIKey.isEmpty else {
            bufferChannels = []
            bufferFetchError = credentialState.buffer.loadState.isLoaded ? "请先输入并保存 Buffer API Key" : nil
            bufferAccountNotice = nil
            return
        }
        await fetchBufferChannelsList(replaceUnmatched: hadUnsaved)
    }

    private func fetchTypefullySets(replaceUnmatched: Bool) async {
        let secret = trimmedTypefullyAPIKey
        guard !secret.isEmpty else {
            typefullySocialSets = []
            typefullyFetchError = nil
            typefullyAccountNotice = nil
            return
        }

        typefullyFetchGeneration += 1
        let generation = typefullyFetchGeneration
        isLoadingTypefullySets = true
        typefullyFetchError = nil
        typefullyAccountNotice = nil

        defer {
            if generation == typefullyFetchGeneration {
                isLoadingTypefullySets = false
            }
        }

        do {
            let options = try await controller.fetchTypefullySocialSets(for: currentDestinationConfig())
            guard generation == typefullyFetchGeneration else { return }
            typefullySocialSets = options

            if let autoID = XAdapter.preferredAutoSelectedSocialSetID(
                from: options,
                currentID: settings.typefullySocialSetID,
                replaceUnmatched: replaceUnmatched
            ) {
                settings.typefullySocialSetID = autoID
                await persistConfig()
                typefullyAccountNotice = "已自动选中唯一账号"
            }
        } catch is CancellationError {
            return
        } catch {
            guard generation == typefullyFetchGeneration else { return }
            typefullyFetchError = redactedMessage(error.localizedDescription, secret: secret)
        }
    }

    private func fetchBufferChannelsList(replaceUnmatched: Bool) async {
        let secret = trimmedBufferAPIKey
        guard !secret.isEmpty else {
            bufferChannels = []
            bufferFetchError = nil
            bufferAccountNotice = nil
            return
        }

        bufferFetchGeneration += 1
        let generation = bufferFetchGeneration
        isLoadingBufferChannels = true
        bufferFetchError = nil
        bufferAccountNotice = nil

        defer {
            if generation == bufferFetchGeneration {
                isLoadingBufferChannels = false
            }
        }

        do {
            let options = try await controller.fetchBufferChannels(for: currentDestinationConfig())
            guard generation == bufferFetchGeneration else { return }
            bufferChannels = options

            if let autoID = XAdapter.preferredAutoSelectedBufferChannelID(
                from: options,
                currentID: settings.bufferChannelID,
                replaceUnmatched: replaceUnmatched
            ) {
                settings.bufferChannelID = autoID
                await persistConfig()
                bufferAccountNotice = options.count == 1 ? "已自动选中唯一渠道" : "已自动选中唯一 X 渠道"
            }
        } catch is CancellationError {
            return
        } catch {
            guard generation == bufferFetchGeneration else { return }
            bufferFetchError = redactedMessage(error.localizedDescription, secret: secret)
        }
    }

    private func redactedMessage(_ message: String, secret: String) -> String {
        guard !secret.isEmpty else {
            return message
        }
        return message
            .replacingOccurrences(of: "Bearer \(secret)", with: "[REDACTED]")
            .replacingOccurrences(of: secret, with: "[REDACTED]")
    }

    private func saveAllAndShowStatus() async {
        let hadUnsavedTypefully = hasUnsavedTypefullyKey
        let hadUnsavedBuffer = hasUnsavedBufferKey
        do {
            try saveActiveSecrets()
            await persistConfig()
            statusMessage = "X 出口配置已保存"
            statusIsError = false

            if settings.mode == .typefullyAPI {
                if trimmedTypefullyAPIKey.isEmpty {
                    if credentialState.typefully.loadState.isLoaded {
                        typefullySocialSets = []
                        typefullyFetchError = nil
                        typefullyAccountNotice = nil
                    }
                } else if hadUnsavedTypefully || typefullySocialSets.isEmpty {
                    await fetchTypefullySets(replaceUnmatched: hadUnsavedTypefully)
                }
            } else if settings.mode == .bufferAPI {
                if trimmedBufferAPIKey.isEmpty {
                    if credentialState.buffer.loadState.isLoaded {
                        bufferChannels = []
                        bufferFetchError = nil
                        bufferAccountNotice = nil
                    }
                } else if hadUnsavedBuffer || bufferChannels.isEmpty {
                    await fetchBufferChannelsList(replaceUnmatched: hadUnsavedBuffer)
                }
            }
        } catch {
            statusMessage = redactedMessage(error.localizedDescription, secret: settings.mode == .typefullyAPI ? trimmedTypefullyAPIKey : trimmedBufferAPIKey)
            statusIsError = true
        }
    }

    private func runOAuthAuthorization() async {
        isAuthorizing = true
        defer {
            isAuthorizing = false
            syncActiveModeFromCache(for: .oauth2PKCE)
        }

        let config = currentDestinationConfig()
        do {
            _ = try await controller.authorizeXDestination(config)
            credentialState.markOAuthAuthorized()
            statusMessage = "X 授权成功"
            statusIsError = false
        } catch {
            let activeSecret = settings.mode == .typefullyAPI ? trimmedTypefullyAPIKey : trimmedBufferAPIKey
            statusMessage = redactedMessage(error.localizedDescription, secret: activeSecret)
            statusIsError = true
        }
    }

    private func clearAuthorization() {
        do {
            try controller.clearXCredentials(for: destination)
            credentialState.markOAuthCleared()
            statusMessage = "已清除 X 授权"
            statusIsError = false
        } catch {
            let activeSecret = settings.mode == .typefullyAPI ? trimmedTypefullyAPIKey : trimmedBufferAPIKey
            statusMessage = redactedMessage(error.localizedDescription, secret: activeSecret)
            statusIsError = true
        }
    }

    private func runConnectionTest() async {
        isTesting = true
        let activeMode = settings.mode
        defer {
            isTesting = false
            syncActiveModeFromCache(for: activeMode)
        }

        do {
            try saveActiveSecrets()
            let config = currentDestinationConfig()
            await controller.saveDestination(config)

            let summary = try await controller.testDestinationConnection(config)
            statusMessage = summary
            statusIsError = false
        } catch {
            let activeSecret = settings.mode == .typefullyAPI ? trimmedTypefullyAPIKey : trimmedBufferAPIKey
            statusMessage = redactedMessage(error.localizedDescription, secret: activeSecret)
            statusIsError = true
        }
    }
}

// MARK: - Jike Editor

struct JikeDestinationEditor: View {
    let destination: DestinationConfig
    @Bindable var controller: AppController

    @State private var settings: JikeDestinationSettings
    @State private var credentialState = OnDemandJikeCredentialState()
    @State private var manualAccessToken: String = ""
    @State private var manualRefreshToken: String = ""
    @State private var showManualAccessToken = false
    @State private var showManualRefreshToken = false
    @State private var isManualTokenExpanded = false
    @State private var isDefaultTopicManualExpanded = false
    @State private var defaultTopicIDInput: String
    @State private var defaultTopicNameInput: String
    @State private var suggestedTopics: [JikeTopicOption] = []
    @State private var isLoadingTopics = false
    @State private var topicFetchError: String?
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var isAuthorizing = false
    @State private var isTesting = false

    init(
        destination: DestinationConfig,
        initialSettings: JikeDestinationSettings,
        controller: AppController
    ) {
        self.destination = destination
        self.controller = controller
        _settings = State(initialValue: initialSettings)
        _defaultTopicIDInput = State(initialValue: initialSettings.defaultTopicID ?? "")
        _defaultTopicNameInput = State(initialValue: initialSettings.defaultTopicName ?? "")
    }

    private var hasUnsavedManualTokenEdits: Bool {
        settings.mode == .webSessionDirect
            && credentialState.hasUnsavedManualTokenEdits(
                accessToken: manualAccessToken,
                refreshToken: manualRefreshToken
            )
    }

    private var sessionStatusPresentation: (title: String, pillText: String, color: Color) {
        switch credentialState.accessToken.loadState {
        case .loaded where credentialState.hasSessionCredentials == true:
            return ("已登录即刻网页会话（凭据已存入 Keychain）", "已登录", .green)
        case .loaded:
            return ("尚未登录，点击「扫码登录即刻」即可后台无打断直发", "未登录", .orange)
        case .unloaded:
            return ("点击「检查状态」或「扫码登录即刻」按需读取钥匙串凭据", "未检查", .secondary)
        case .loadFailed:
            return ("钥匙串读取失败，原登录状态未变更", "读取失败", .red)
        }
    }

    private var accessTokenPlaceholder: String {
        switch credentialState.accessToken.loadState {
        case .loaded where credentialState.hasSessionCredentials == true:
            return "已保存在钥匙串（点击右侧读取查看）"
        case .loaded:
            return "输入 x-jike-access-token"
        case .unloaded:
            return "未读取钥匙串（点击右侧「读取」或直接输入新值）"
        case .loadFailed:
            return "钥匙串读取失败，原凭据已保护"
        }
    }

    private var refreshTokenPlaceholder: String {
        switch credentialState.refreshToken.loadState {
        case .loaded(let baseline) where !baseline.isEmpty:
            return "已保存在钥匙串（点击右侧读取查看）"
        case .loaded:
            return "输入 x-jike-refresh-token（可选，用于 401 自动续期）"
        case .unloaded:
            return "未读取钥匙串（点击右侧「读取」或直接输入新值）"
        case .loadFailed:
            return "钥匙串读取失败，原凭据已保护"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DestinationEditorHeader(
                    destination: destination,
                    controller: controller,
                    subtitle: settings.mode == .webSessionDirect
                        ? "一次扫码登录，后台无打断直发动态与多图并支持选圈子"
                        : "复制内容并跳转即刻网页版粘贴发布（兜底模式）"
                )

                SettingsSection("发送模式", systemImage: "paperplane") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("发送模式", selection: $settings.mode) {
                            Text("网页会话直发").tag(JikeDestinationSettings.Mode.webSessionDirect)
                            Text("半自动剪贴板").tag(JikeDestinationSettings.Mode.clipboardHandoff)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        Text(
                            settings.mode == .webSessionDirect
                                ? "推荐模式：通过内置隔离网页扫码一次，将 Token 存入 macOS Keychain 后即可后台直发图文并选择圈子。"
                                : "零登录兜底模式：提交后写入剪贴板并按配置打开 web.okjike.com 手动粘贴发布。"
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                }

                switch settings.mode {
                case .webSessionDirect:
                    webSessionSection
                    defaultTopicSection
                    riskNoticeText
                case .clipboardHandoff:
                    clipboardHandoffSection
                }

                if let statusMessage {
                    DiagnosticBanner(message: statusMessage, isError: statusIsError)
                }

                HStack(spacing: 10) {
                    if hasUnsavedManualTokenEdits {
                        StatusPill(text: "有未保存凭据修改", color: .orange)
                    }

                    Spacer()

                    Button("保存配置") {
                        Task { await saveAllAndShowStatus() }
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task { await runConnectionTest() }
                    } label: {
                        HStack(spacing: 5) {
                            if isTesting {
                                ProgressView().controlSize(.mini)
                            }
                            Text(isTesting ? "检查中..." : "测试连接")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isTesting || isAuthorizing)
                }
            }
            .padding(24)
        }
        .onAppear {
            syncFromCacheIfNeeded()
        }
        .onChange(of: settings.mode) { _, _ in
            statusMessage = nil
            syncFromCacheIfNeeded()
            Task { await persistConfig() }
        }
        .onChange(of: settings.autoOpenBrowser) { _, _ in
            Task { await persistConfig() }
        }
        .onChange(of: settings.imageClipboardStrategy) { _, _ in
            Task { await persistConfig() }
        }
        .onDisappear {
            guard controller.destinations.contains(where: { $0.id == destination.id }) else { return }
            persistManualSecretsBestEffort()
            Task { await persistConfig() }
        }
    }

    // MARK: - Sections

    private var webSessionSection: some View {
        let presentation = sessionStatusPresentation
        return SettingsSection("网页会话登录", systemImage: "qrcode") {
            SettingsRow(title: presentation.title) {
                StatusPill(text: presentation.pillText, color: presentation.color)
            }

            SettingsCardDivider()

            HStack(spacing: 10) {
                if credentialState.hasSessionCredentials == nil {
                    Button(credentialState.accessToken.loadState.isLoadFailed ? "重试检查" : "检查状态") {
                        refreshSessionStatusOnDemand()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isAuthorizing || isTesting)
                }

                Button {
                    Task { await runWebSessionQRLogin() }
                } label: {
                    HStack(spacing: 5) {
                        if isAuthorizing {
                            ProgressView().controlSize(.mini)
                        }
                        Text(
                            isAuthorizing
                                ? "等待扫码登录..."
                                : (credentialState.hasSessionCredentials == true ? "重新扫码登录" : "扫码登录即刻")
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isAuthorizing || isTesting)

                Button("清除登录态", role: .destructive) {
                    clearSessionCredentials()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(credentialState.hasSessionCredentials == false || isAuthorizing || isTesting)

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            SettingsCardDivider()

            VStack(alignment: .leading, spacing: 8) {
                DisclosureGroup("手动填入 Token（高级）", isExpanded: $isManualTokenExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center, spacing: 10) {
                            Text("Access Token")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 92, alignment: .leading)

                            Group {
                                if showManualAccessToken {
                                    TextField(accessTokenPlaceholder, text: $manualAccessToken)
                                } else {
                                    SecureField(accessTokenPlaceholder, text: $manualAccessToken)
                                }
                            }
                            .dandriftTextField(monospaced: true)

                            HStack(spacing: 6) {
                                if !credentialState.accessToken.loadState.isLoaded {
                                    Button(credentialState.accessToken.loadState.isLoadFailed ? "重试" : "读取") {
                                        _ = loadAccessTokenOnDemand()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                Button {
                                    toggleShowAccessToken()
                                } label: {
                                    Image(systemName: showManualAccessToken ? "eye.slash" : "eye")
                                        .font(.system(size: 12))
                                        .frame(width: 24, height: 20)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        HStack(alignment: .center, spacing: 10) {
                            Text("Refresh Token")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 92, alignment: .leading)

                            Group {
                                if showManualRefreshToken {
                                    TextField(refreshTokenPlaceholder, text: $manualRefreshToken)
                                } else {
                                    SecureField(refreshTokenPlaceholder, text: $manualRefreshToken)
                                }
                            }
                            .dandriftTextField(monospaced: true)

                            HStack(spacing: 6) {
                                if !credentialState.refreshToken.loadState.isLoaded {
                                    Button(credentialState.refreshToken.loadState.isLoadFailed ? "重试" : "读取") {
                                        _ = loadRefreshTokenOnDemand()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                Button {
                                    toggleShowRefreshToken()
                                } label: {
                                    Image(systemName: showManualRefreshToken ? "eye.slash" : "eye")
                                        .font(.system(size: 12))
                                        .frame(width: 24, height: 20)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        HStack {
                            Text("Token 仅存 macOS Keychain，绝不明文写入配置文件。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("保存手动 Token") {
                                Task { await saveManualTokensAndShowStatus() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!hasUnsavedManualTokenEdits)
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var defaultTopicSection: some View {
        let trimmedTopicID = defaultTopicIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTopicName = defaultTopicNameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeDisplayName = trimmedTopicName.isEmpty ? trimmedTopicID : trimmedTopicName

        return SettingsSection("默认圈子（可选）", systemImage: "number.circle") {
            SettingsRow(
                title: trimmedTopicID.isEmpty ? "未设置默认圈子" : activeDisplayName,
                subtitle: trimmedTopicID.isEmpty
                    ? "新捕捉会话默认「不选圈子」（发到个人动态）"
                    : "圈子 ID：\(trimmedTopicID)"
            ) {
                HStack(spacing: 8) {
                    if !trimmedTopicID.isEmpty {
                        Button("清除", role: .destructive) {
                            defaultTopicIDInput = ""
                            defaultTopicNameInput = ""
                            Task { await persistConfig() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button {
                        Task { await loadSuggestedTopicsForSettings() }
                    } label: {
                        HStack(spacing: 4) {
                            if isLoadingTopics {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11))
                            }
                            Text(isLoadingTopics ? "拉取中" : "拉取推荐圈子")
                                .font(.system(size: 11.5))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isLoadingTopics || isAuthorizing)
                }
            }

            if !suggestedTopics.isEmpty {
                SettingsCardDivider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("点击设为默认圈子：")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    FlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(suggestedTopics) { topic in
                            let isSelected = trimmedTopicID == topic.id
                            Button {
                                defaultTopicIDInput = topic.id
                                defaultTopicNameInput = topic.content
                                Task { await persistConfig() }
                            } label: {
                                Text(topic.content)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule().fill(
                                            isSelected
                                                ? Color.accentColor.opacity(0.18)
                                                : Color.primary.opacity(0.06)
                                        )
                                    )
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            if let topicFetchError {
                DiagnosticBanner(message: topicFetchError, isError: true)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }

            SettingsCardDivider()

            DisclosureGroup("手动指定默认圈子 ID（可选）", isExpanded: $isDefaultTopicManualExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("圈子 ID（留空则不默认指定）", text: $defaultTopicIDInput)
                        .dandriftTextField(monospaced: true)
                    TextField("圈子展示名称（可选）", text: $defaultTopicNameInput)
                        .dandriftTextField()
                }
                .padding(.top, 8)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var riskNoticeText: some View {
        Text("非官方 Web 会话直发提示：本模式使用即刻网页版（web.okjike.com）会话凭据在本地直发动态，不依赖官方开放平台 API；若接口规则变动或会话失效，可随时切回「半自动剪贴板」兜底。")
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var clipboardHandoffSection: some View {
        SettingsSection("剪贴板与浏览器", systemImage: "doc.on.clipboard") {
            SettingsRow(
                title: "自动打开浏览器",
                subtitle: "提交后打开 web.okjike.com"
            ) {
                Toggle("", isOn: $settings.autoOpenBrowser)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            SettingsCardDivider()

            SettingsRow(
                title: "带图剪贴板策略",
                subtitle: settings.imageClipboardStrategy == .preferText
                    ? "图文并存时优先复制文字"
                    : "图文并存时优先复制首图"
            ) {
                Picker("带图剪贴板策略", selection: $settings.imageClipboardStrategy) {
                    Text("优先复制文字").tag(JikeDestinationSettings.ImageClipboardStrategy.preferText)
                    Text("优先复制首图").tag(JikeDestinationSettings.ImageClipboardStrategy.preferFirstImage)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)
            }
        }
    }

    // MARK: - State & Keychain Helpers

    private func syncFromCacheIfNeeded() {
        guard settings.mode == .webSessionDirect else {
            return
        }
        if !credentialState.accessToken.isDirty(currentValue: manualAccessToken),
           let cachedAccess = credentialState.applyAccessTokenCacheLookup(
               controller.cachedJikeAccessTokenLookup(for: currentDestinationConfig())
           ) {
            let cleaned = JikeWebSessionTokenParser.cleanToken(cachedAccess) ?? ""
            if manualAccessToken != cleaned {
                manualAccessToken = cleaned
            }
        }
        if !credentialState.refreshToken.isDirty(currentValue: manualRefreshToken),
           let cachedRefresh = credentialState.applyRefreshTokenCacheLookup(
               controller.cachedJikeRefreshTokenLookup(for: currentDestinationConfig())
           ) {
            let cleaned = JikeWebSessionTokenParser.cleanToken(cachedRefresh) ?? ""
            if manualRefreshToken != cleaned {
                manualRefreshToken = cleaned
            }
        }
    }

    private func refreshSessionStatusOnDemand() {
        let accessResult = controller.checkJikeAccessTokenStatus(for: currentDestinationConfig())
        if let loaded = credentialState.applyAccessTokenLoadResult(accessResult) {
            let cleaned = JikeWebSessionTokenParser.cleanToken(loaded) ?? ""
            if !credentialState.accessToken.isDirty(currentValue: manualAccessToken) || manualAccessToken.isEmpty {
                manualAccessToken = cleaned
            }
        }
        if let error = accessResult.error {
            statusMessage = redactedMessage(error.errorDescription ?? error.localizedDescription)
            statusIsError = true
        } else if statusIsError {
            statusMessage = nil
            statusIsError = false
        }
    }

    @discardableResult
    private func loadAccessTokenOnDemand() -> Bool {
        let key = resolvedAccessKeychainKey
        let result = controller.loadKeychainSecretResult(forKey: key)
        if let loaded = credentialState.applyAccessTokenLoadResult(result) {
            let cleaned = JikeWebSessionTokenParser.cleanToken(loaded) ?? ""
            if !credentialState.accessToken.isDirty(currentValue: manualAccessToken) || manualAccessToken.isEmpty {
                manualAccessToken = cleaned
            }
            return true
        }
        if let error = result.error {
            statusMessage = redactedMessage(error.errorDescription ?? error.localizedDescription)
            statusIsError = true
        }
        return false
    }

    @discardableResult
    private func loadRefreshTokenOnDemand() -> Bool {
        let key = resolvedRefreshKeychainKey
        let result = controller.loadKeychainSecretResult(forKey: key)
        if let loaded = credentialState.applyRefreshTokenLoadResult(result) {
            let cleaned = JikeWebSessionTokenParser.cleanToken(loaded) ?? ""
            if !credentialState.refreshToken.isDirty(currentValue: manualRefreshToken) || manualRefreshToken.isEmpty {
                manualRefreshToken = cleaned
            }
            return true
        }
        if let error = result.error {
            statusMessage = redactedMessage(error.errorDescription ?? error.localizedDescription)
            statusIsError = true
        }
        return false
    }

    private func toggleShowAccessToken() {
        if showManualAccessToken {
            showManualAccessToken = false
            return
        }
        if !credentialState.accessToken.loadState.isLoaded
            && !credentialState.accessToken.isDirty(currentValue: manualAccessToken) {
            if loadAccessTokenOnDemand() {
                showManualAccessToken = true
            }
            return
        }
        showManualAccessToken = true
    }

    private func toggleShowRefreshToken() {
        if showManualRefreshToken {
            showManualRefreshToken = false
            return
        }
        if !credentialState.refreshToken.loadState.isLoaded
            && !credentialState.refreshToken.isDirty(currentValue: manualRefreshToken) {
            if loadRefreshTokenOnDemand() {
                showManualRefreshToken = true
            }
            return
        }
        showManualRefreshToken = true
    }

    private var resolvedAccessKeychainKey: String {
        let trimmed = settings.accessTokenKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? JikeDestinationSettings.defaultAccessTokenKeychainKey : trimmed
    }

    private var resolvedRefreshKeychainKey: String {
        let trimmed = settings.refreshTokenKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? JikeDestinationSettings.defaultRefreshTokenKeychainKey : trimmed
    }

    private func saveManualSecretsIfNeeded() throws {
        guard settings.mode == .webSessionDirect else { return }

        if credentialState.shouldPersistAccessToken(currentValue: manualAccessToken) {
            let cleaned = JikeWebSessionTokenParser.cleanToken(manualAccessToken) ?? ""
            try controller.saveKeychainSecret(cleaned, forKey: resolvedAccessKeychainKey)
            credentialState.accessToken.markSaved(cleaned)
            manualAccessToken = cleaned
        }

        if credentialState.shouldPersistRefreshToken(currentValue: manualRefreshToken) {
            let cleaned = JikeWebSessionTokenParser.cleanToken(manualRefreshToken) ?? ""
            try controller.saveKeychainSecret(cleaned, forKey: resolvedRefreshKeychainKey)
            credentialState.refreshToken.markSaved(cleaned)
            manualRefreshToken = cleaned
        }
    }

    private func persistManualSecretsBestEffort() {
        guard settings.mode == .webSessionDirect else { return }

        if credentialState.shouldPersistAccessToken(currentValue: manualAccessToken) {
            let cleaned = JikeWebSessionTokenParser.cleanToken(manualAccessToken) ?? ""
            if (try? controller.saveKeychainSecret(cleaned, forKey: resolvedAccessKeychainKey)) != nil {
                credentialState.accessToken.markSaved(cleaned)
            }
        }
        if credentialState.shouldPersistRefreshToken(currentValue: manualRefreshToken) {
            let cleaned = JikeWebSessionTokenParser.cleanToken(manualRefreshToken) ?? ""
            if (try? controller.saveKeychainSecret(cleaned, forKey: resolvedRefreshKeychainKey)) != nil {
                credentialState.refreshToken.markSaved(cleaned)
            }
        }
    }

    private func currentDestinationConfig() -> DestinationConfig {
        var resolved = settings
        if resolved.accessTokenKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolved.accessTokenKeychainKey = JikeDestinationSettings.defaultAccessTokenKeychainKey
        }
        if resolved.refreshTokenKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolved.refreshTokenKeychainKey = JikeDestinationSettings.defaultRefreshTokenKeychainKey
        }
        let trimmedTopicID = defaultTopicIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTopicName = defaultTopicNameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        resolved.defaultTopicID = trimmedTopicID.isEmpty ? nil : trimmedTopicID
        resolved.defaultTopicName = (trimmedTopicID.isEmpty || trimmedTopicName.isEmpty) ? nil : trimmedTopicName

        var updated = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
        updated.settings = .jike(resolved)
        return updated
    }

    private func persistConfig() async {
        await controller.saveDestination(currentDestinationConfig())
    }

    private func saveManualTokensAndShowStatus() async {
        do {
            try saveManualSecretsIfNeeded()
            await persistConfig()
            statusMessage = "即刻手动 Token 已安全存入 Keychain"
            statusIsError = false
        } catch {
            statusMessage = redactedMessage(error.localizedDescription)
            statusIsError = true
        }
    }

    private func saveAllAndShowStatus() async {
        do {
            try saveManualSecretsIfNeeded()
            await persistConfig()
            statusMessage = "即刻出口配置已保存"
            statusIsError = false
        } catch {
            statusMessage = redactedMessage(error.localizedDescription)
            statusIsError = true
        }
    }

    private func runWebSessionQRLogin() async {
        isAuthorizing = true
        defer { isAuthorizing = false }

        let config = currentDestinationConfig()
        do {
            let tokens = try await controller.authorizeJikeDestination(config)
            credentialState.markSessionAuthorized(
                accessToken: tokens.accessToken,
                refreshToken: tokens.refreshToken
            )
            manualAccessToken = tokens.accessToken
            if let refreshToken = tokens.refreshToken {
                manualRefreshToken = refreshToken
            }
            statusMessage = "即刻扫码登录成功，凭据已写入 Keychain"
            statusIsError = false
        } catch let loginError as JikeWebSessionLoginError where loginError == .userCancelled {
            statusMessage = loginError.errorDescription
            statusIsError = false
        } catch {
            statusMessage = redactedMessage(error.localizedDescription)
            statusIsError = true
        }
    }

    private func clearSessionCredentials() {
        do {
            try controller.clearJikeCredentials(for: currentDestinationConfig())
            credentialState.markSessionCleared()
            manualAccessToken = ""
            manualRefreshToken = ""
            suggestedTopics = []
            statusMessage = "已清除即刻网页会话登录态"
            statusIsError = false
        } catch {
            statusMessage = redactedMessage(error.localizedDescription)
            statusIsError = true
        }
    }

    private func loadSuggestedTopicsForSettings() async {
        isLoadingTopics = true
        topicFetchError = nil
        defer { isLoadingTopics = false }

        do {
            try saveManualSecretsIfNeeded()
            let config = currentDestinationConfig()
            await controller.saveDestination(config)
            let topics = try await controller.fetchJikeDraftSuggestions(
                for: config,
                content: "日常随手记录",
                limit: 8
            )
            suggestedTopics = topics
            syncFromCacheIfNeeded()
            if topics.isEmpty {
                topicFetchError = "暂未返回推荐圈子，可在上方手动指定圈子 ID"
            }
        } catch {
            topicFetchError = redactedMessage(error.localizedDescription)
        }
    }

    private func runConnectionTest() async {
        isTesting = true
        defer {
            isTesting = false
            syncFromCacheIfNeeded()
        }

        do {
            try saveManualSecretsIfNeeded()
            let config = currentDestinationConfig()
            await controller.saveDestination(config)

            let summary = try await controller.testDestinationConnection(config)
            statusMessage = summary
            statusIsError = false
        } catch {
            statusMessage = redactedMessage(error.localizedDescription)
            statusIsError = true
        }
    }

    private func redactedMessage(_ message: String) -> String {
        var result = message
        for raw in [manualAccessToken, manualRefreshToken] {
            if let cleaned = JikeWebSessionTokenParser.cleanToken(raw), !cleaned.isEmpty {
                result = result.replacingOccurrences(of: cleaned, with: "[REDACTED]")
            }
        }
        return result
    }
}
