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
    @State private var webhookTracker: SecretFieldDirtyTracker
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
        let initialWebhook = controller.loadKeychainSecret(forKey: initialSettings.webhookKeychainKey) ?? ""
        _webhookURL = State(initialValue: initialWebhook)
        _webhookTracker = State(initialValue: SecretFieldDirtyTracker(savedValue: initialWebhook))
    }

    private var hasUnsavedEdits: Bool {
        webhookTracker.isDirty(currentValue: webhookURL)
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
                        placeholder: "https://flomoapp.com/iwh/...",
                        text: $webhookURL,
                        isMonospaced: true,
                        isSecure: !showSecret
                    ) {
                        Button {
                            showSecret.toggle()
                        } label: {
                            Image(systemName: showSecret ? "eye.slash" : "eye")
                                .font(.system(size: 12))
                                .frame(width: 24, height: 20)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(showSecret ? "隐藏 Webhook URL" : "显示 Webhook URL")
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
            let loaded = controller.loadKeychainSecret(forKey: settings.webhookKeychainKey) ?? ""
            webhookTracker.markSaved(loaded)
            if webhookURL != loaded {
                webhookURL = loaded
            }
        }
        .onDisappear {
            guard controller.destinations.contains(where: { $0.id == destination.id }) else { return }
            if hasUnsavedEdits {
                let value = SecretFieldDirtyTracker.normalize(webhookURL)
                if (try? controller.saveKeychainSecret(value, forKey: settings.webhookKeychainKey)) != nil {
                    webhookTracker.markSaved(value)
                }
            }
        }
    }

    private func saveSecretOnly() async {
        let trimmed = SecretFieldDirtyTracker.normalize(webhookURL)
        do {
            try controller.saveKeychainSecret(trimmed, forKey: settings.webhookKeychainKey)
            webhookTracker.markSaved(trimmed)
            var updated = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
            updated.settings = .flomo(settings)
            await controller.saveDestination(updated)
            statusMessage = trimmed.isEmpty ? "已清除 flomo Webhook" : "Webhook 已保存"
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func runConnectionTest() async {
        isTesting = true
        defer { isTesting = false }

        let trimmed = SecretFieldDirtyTracker.normalize(webhookURL)
        do {
            try controller.saveKeychainSecret(trimmed, forKey: settings.webhookKeychainKey)
            webhookTracker.markSaved(trimmed)

            var config = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
            config.settings = .flomo(settings)
            await controller.saveDestination(config)

            let summary = try await controller.testDestinationConnection(config)
            statusMessage = summary
            statusIsError = false
        } catch {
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
    @State private var secretHeaderValues: [UUID: String] = [:]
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
        let rows = initialSettings.mediaUploadStep.extraFormFields
            .keys
            .sorted()
            .map { ExtraFormFieldRow(id: UUID(), key: $0, value: initialSettings.mediaUploadStep.extraFormFields[$0] ?? "") }
        _extraFormRows = State(initialValue: rows)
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
            loadSecretsFromKeychain()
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

        return HStack(alignment: .center, spacing: 8) {
            TextField("Header Name", text: entry.key)
                .dandriftTextField(monospaced: true)
                .frame(width: 140)

            Group {
                if isSecret {
                    SecureField(
                        "Header Value",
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

    private func loadSecretsFromKeychain() {
        var loaded: [UUID: String] = [:]
        for entry in settings.headers where entry.isSecret {
            if let key = entry.keychainKey, let value = controller.loadKeychainSecret(forKey: key) {
                loaded[entry.id] = value
            }
        }
        secretHeaderValues = loaded
    }

    private func insertBrowserUserAgentHeader() {
        if let index = settings.headers.firstIndex(where: { $0.key.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
            settings.headers[index].isSecret = false
            settings.headers[index].keychainKey = nil
            settings.headers[index].value = CustomWebhookAdapter.browserUserAgent
            secretHeaderValues.removeValue(forKey: settings.headers[index].id)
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
            current.isSecret = true
            current.keychainKey = key
            current.value = ""
        } else {
            if let secret = secretHeaderValues[current.id], !secret.isEmpty {
                current.value = secret
            }
            if let key = current.keychainKey {
                try? controller.saveKeychainSecret("", forKey: key)
            }
            secretHeaderValues.removeValue(forKey: current.id)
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
                let secretValue = secretHeaderValues[entry.id] ?? ""
                try controller.saveKeychainSecret(secretValue, forKey: key)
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
            diagnosticMessage = result
            diagnosticIsError = false
        } catch {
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
    @State private var hasCredentials = false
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
    @State private var credentialState: XCredentialDirtyState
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
        let typefullyKey = Self.resolvedKeychainKey(
            initialSettings.typefullyAPIKeyKeychainKey,
            fallback: XDestinationSettings.defaultTypefullyAPIKeyKeychainKey
        )
        let bufferKey = Self.resolvedKeychainKey(
            initialSettings.bufferAPIKeyKeychainKey,
            fallback: XDestinationSettings.defaultBufferAPIKeyKeychainKey
        )
        let initialTypefullyValue = controller.loadKeychainSecret(forKey: typefullyKey) ?? ""
        let initialBufferValue = controller.loadKeychainSecret(forKey: bufferKey) ?? ""
        _typefullyAPIKey = State(initialValue: initialTypefullyValue)
        _bufferAPIKey = State(initialValue: initialBufferValue)
        _credentialState = State(
            initialValue: XCredentialDirtyState(
                savedTypefullyKey: initialTypefullyValue,
                savedBufferKey: initialBufferValue
            )
        )
    }

    private var hasUnsavedTypefullyKey: Bool {
        credentialState.isTypefullyDirty(currentValue: typefullyAPIKey)
    }

    private var hasUnsavedBufferKey: Bool {
        credentialState.isBufferDirty(currentValue: bufferAPIKey)
    }

    private var hasUnsavedSecretEdits: Bool {
        credentialState.hasUnsavedSecretEdits(
            mode: settings.mode,
            typefullyKey: typefullyAPIKey,
            bufferKey: bufferAPIKey
        )
    }

    private var modeDescription: String {
        switch settings.mode {
        case .webIntent:
            return "无需 API Key，打开网页预填正文；带图时自动复制首图"
        case .typefullyAPI:
            return "通过 Typefully API v2 发推或加入队列（支持多图直传）"
        case .bufferAPI:
            return "通过 Buffer GraphQL API 发布或排期（需搭配图床直传图片，否则带图降级仅发文字）"
        case .oauth2PKCE:
            return "使用自己的 X App Client ID 授权直发（支持图文）"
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
            refreshCredentialStatus()
            loadAPIKeysFromKeychain()
            triggerAutoFetchForCurrentModeIfNeeded()
        }
        .onChange(of: settings.mode) { _, newMode in
            statusMessage = nil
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
            return "输入并保存 API Key 后自动获取账号列表"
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
            return "输入并保存 API Key 后自动获取渠道列表"
        }
        return "点击「获取渠道」或「保存配置」拉取可用渠道"
    }

    private var typefullyConfigurationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsSection("Typefully API 配置", systemImage: "key.fill") {
                SettingsInputRow(
                    "API Key",
                    placeholder: "typ_...",
                    text: $typefullyAPIKey,
                    isMonospaced: true,
                    isSecure: !showTypefullyAPIKey
                ) {
                    Button {
                        showTypefullyAPIKey.toggle()
                    } label: {
                        Image(systemName: showTypefullyAPIKey ? "eye.slash" : "eye")
                            .font(.system(size: 12))
                            .frame(width: 24, height: 20)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(showTypefullyAPIKey ? "隐藏 API Key" : "显示 API Key")
                }
                .onChange(of: typefullyAPIKey) { _, newValue in
                    if credentialState.isTypefullyDirty(currentValue: newValue) {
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
                        .disabled(isLoadingTypefullySets || trimmedTypefullyAPIKey.isEmpty)
                        .help("保存 API Key 并拉取 Social Set 列表")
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
            return "请求参数 publish_at = \"now\"，提交后立即发推"
        case .nextFreeSlot:
            return "请求参数 publish_at = \"next-free-slot\"，排入队列"
        case .draft:
            return "省略 publish_at，仅保存至 Typefully 草稿箱"
        }
    }

    private var bufferConfigurationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsSection("Buffer API 配置", systemImage: "key.fill") {
                SettingsInputRow(
                    "API Key",
                    placeholder: "Buffer API Key",
                    text: $bufferAPIKey,
                    isMonospaced: true,
                    isSecure: !showBufferAPIKey
                ) {
                    Button {
                        showBufferAPIKey.toggle()
                    } label: {
                        Image(systemName: showBufferAPIKey ? "eye.slash" : "eye")
                            .font(.system(size: 12))
                            .frame(width: 24, height: 20)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(showBufferAPIKey ? "隐藏 API Key" : "显示 API Key")
                }
                .onChange(of: bufferAPIKey) { _, newValue in
                    if credentialState.isBufferDirty(currentValue: newValue) {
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
                        .disabled(isLoadingBufferChannels || trimmedBufferAPIKey.isEmpty)
                        .help("保存 API Key 并拉取 Buffer 渠道列表")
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
            return "对应 GraphQL ShareMode: shareNow"
        case .addToQueue:
            return "对应 GraphQL ShareMode: addToQueue"
        case .shareNext:
            return "对应 GraphQL ShareMode: shareNext"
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

    private var oauthCredentialsSection: some View {
        SettingsSection("授权状态", systemImage: "lock.fill") {
            SettingsRow(
                title: hasCredentials ? "已授权" : "未授权"
            ) {
                StatusPill(
                    text: hasCredentials ? "已授权" : "未授权",
                    color: hasCredentials ? .green : .orange
                )
            }

            SettingsCardDivider()

            HStack(spacing: 10) {
                Button {
                    Task { await runOAuthAuthorization() }
                } label: {
                    HStack(spacing: 5) {
                        if isAuthorizing {
                            ProgressView().controlSize(.mini)
                        }
                        Text(isAuthorizing ? "授权中..." : (hasCredentials ? "重新授权" : "授权登录"))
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
                .disabled(!hasCredentials || isAuthorizing || isTesting)

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func refreshCredentialStatus() {
        hasCredentials = controller.hasXCredentials(for: destination)
    }

    private static func resolvedKeychainKey(_ key: String, fallback: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private func loadAPIKeysFromKeychain() {
        let typefullyKey = Self.resolvedKeychainKey(
            settings.typefullyAPIKeyKeychainKey,
            fallback: XDestinationSettings.defaultTypefullyAPIKeyKeychainKey
        )
        let bufferKey = Self.resolvedKeychainKey(
            settings.bufferAPIKeyKeychainKey,
            fallback: XDestinationSettings.defaultBufferAPIKeyKeychainKey
        )
        let loadedTypefully = controller.loadKeychainSecret(forKey: typefullyKey) ?? ""
        let loadedBuffer = controller.loadKeychainSecret(forKey: bufferKey) ?? ""
        credentialState.syncFromKeychain(typefullyKey: loadedTypefully, bufferKey: loadedBuffer)
        if typefullyAPIKey != loadedTypefully {
            typefullyAPIKey = loadedTypefully
        }
        if bufferAPIKey != loadedBuffer {
            bufferAPIKey = loadedBuffer
        }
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
        if hasUnsavedTypefullyKey || settings.mode == .typefullyAPI {
            let trimmedTypefully = SecretFieldDirtyTracker.normalize(typefullyAPIKey)
            try controller.saveKeychainSecret(trimmedTypefully, forKey: typefullyKey)
            credentialState.markTypefullySaved(trimmedTypefully)
        }
        if hasUnsavedBufferKey || settings.mode == .bufferAPI {
            let trimmedBuffer = SecretFieldDirtyTracker.normalize(bufferAPIKey)
            try controller.saveKeychainSecret(trimmedBuffer, forKey: bufferKey)
            credentialState.markBufferSaved(trimmedBuffer)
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
                credentialState.markTypefullySaved(trimmed)
            }
        }
        if hasUnsavedBufferKey {
            let bufferKey = Self.resolvedKeychainKey(
                settings.bufferAPIKeyKeychainKey,
                fallback: XDestinationSettings.defaultBufferAPIKeyKeychainKey
            )
            let trimmed = SecretFieldDirtyTracker.normalize(bufferAPIKey)
            if (try? controller.saveKeychainSecret(trimmed, forKey: bufferKey)) != nil {
                credentialState.markBufferSaved(trimmed)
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
        do {
            try saveActiveSecrets()
            await persistConfig()
        } catch {
            typefullyFetchError = redactedMessage(error.localizedDescription, secret: trimmedTypefullyAPIKey)
            return
        }

        guard !trimmedTypefullyAPIKey.isEmpty else {
            typefullySocialSets = []
            typefullyFetchError = nil
            typefullyAccountNotice = nil
            return
        }
        await fetchTypefullySets(replaceUnmatched: hadUnsaved)
    }

    private func saveBufferKeyAndFetch() async {
        let hadUnsaved = hasUnsavedBufferKey
        do {
            try saveActiveSecrets()
            await persistConfig()
        } catch {
            bufferFetchError = redactedMessage(error.localizedDescription, secret: trimmedBufferAPIKey)
            return
        }

        guard !trimmedBufferAPIKey.isEmpty else {
            bufferChannels = []
            bufferFetchError = nil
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
                    typefullySocialSets = []
                    typefullyFetchError = nil
                    typefullyAccountNotice = nil
                } else if hadUnsavedTypefully || typefullySocialSets.isEmpty {
                    await fetchTypefullySets(replaceUnmatched: hadUnsavedTypefully)
                }
            } else if settings.mode == .bufferAPI {
                if trimmedBufferAPIKey.isEmpty {
                    bufferChannels = []
                    bufferFetchError = nil
                    bufferAccountNotice = nil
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
            refreshCredentialStatus()
        }

        let config = currentDestinationConfig()
        do {
            _ = try await controller.authorizeXDestination(config)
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
            refreshCredentialStatus()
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
        defer {
            isTesting = false
            refreshCredentialStatus()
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
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var isTesting = false

    init(
        destination: DestinationConfig,
        initialSettings: JikeDestinationSettings,
        controller: AppController
    ) {
        self.destination = destination
        self.controller = controller
        _settings = State(initialValue: initialSettings)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DestinationEditorHeader(
                    destination: destination,
                    controller: controller,
                    subtitle: "复制内容并跳转即刻网页版粘贴发布"
                )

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

                if let statusMessage {
                    DiagnosticBanner(message: statusMessage, isError: statusIsError)
                }

                HStack(spacing: 10) {
                    Spacer()

                    Button("保存配置") {
                        Task {
                            await persistConfig()
                            statusMessage = "即刻出口配置已保存"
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
                            Text(isTesting ? "检查中..." : "测试连接")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isTesting)
                }
            }
            .padding(24)
        }
        .onChange(of: settings.autoOpenBrowser) { _, _ in
            Task { await persistConfig() }
        }
        .onChange(of: settings.imageClipboardStrategy) { _, _ in
            Task { await persistConfig() }
        }
        .onDisappear {
            guard controller.destinations.contains(where: { $0.id == destination.id }) else { return }
            Task { await persistConfig() }
        }
    }

    private func currentDestinationConfig() -> DestinationConfig {
        var updated = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
        updated.settings = .jike(settings)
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
