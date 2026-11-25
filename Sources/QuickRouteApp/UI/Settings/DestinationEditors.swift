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
                    subtitle: "写入本地 Markdown 文件或 Obsidian Vault，支持按日追加与附件归档"
                )

                SettingsSection("根目录授权", systemImage: "folder") {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: settings.rootDirectoryPath.isEmpty ? "folder.badge.questionmark" : "folder.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(settings.rootDirectoryPath.isEmpty ? .orange : Color.accentColor)
                            .frame(width: 18)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(settings.rootDirectoryPath.isEmpty ? "尚未选择 Markdown / Obsidian 根目录" : settings.rootDirectoryPath)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(settings.rootDirectoryPath.isEmpty ? .orange : .primary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Text("支持选择本地 Obsidian Vault 或任意笔记文件夹，保存 Security-Scoped Bookmark 权限。")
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
                        Text("条目模板（支持 {{HH:mm}}、{{text}}、{{images}}、{{tags}}、{{date}}）")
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
                        subtitle: "仅在新建 Markdown 文件顶部插入 Frontmatter 元数据"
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
                        subtitle: "自动汇总正文中出现的标签并应用 appendTagsLine"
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
    @State private var webhookURL: String = ""
    @State private var showSecret = false
    @State private var hasUnsavedEdits = false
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
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DestinationEditorHeader(
                    destination: destination,
                    controller: controller,
                    subtitle: "通过个人专属 Webhook 快速写入 flomo 浮墨笔记"
                )

                SettingsSection("专属 Webhook 地址", systemImage: "key.fill") {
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
                    .onChange(of: webhookURL) { _, _ in
                        hasUnsavedEdits = true
                    }
                    .onSubmit {
                        Task { await saveSecretOnly() }
                    }

                    SettingsCardDivider()

                    SettingsRow(
                        title: "系统钥匙串隔离存储",
                        subtitle: "Webhook URL 仅存入 macOS Keychain（键：\(settings.webhookKeychainKey)），绝不明文写入 config.json。"
                    ) {
                        StatusPill(text: "Keychain 加密", color: .green)
                    }
                }

                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text("官方 Webhook 仅接收文本，带图时将发出警告并仅发送文字。")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.24), lineWidth: 1)
                )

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
            webhookURL = controller.loadKeychainSecret(forKey: settings.webhookKeychainKey) ?? ""
            hasUnsavedEdits = false
        }
        .onDisappear {
            guard controller.destinations.contains(where: { $0.id == destination.id }) else { return }
            if hasUnsavedEdits {
                let value = webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
                try? controller.saveKeychainSecret(value, forKey: settings.webhookKeychainKey)
                hasUnsavedEdits = false
            }
        }
    }

    private func saveSecretOnly() async {
        let trimmed = webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try controller.saveKeychainSecret(trimmed, forKey: settings.webhookKeychainKey)
            var updated = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
            updated.settings = .flomo(settings)
            await controller.saveDestination(updated)
            hasUnsavedEdits = false
            statusMessage = trimmed.isEmpty ? "已从系统钥匙串清除 flomo Webhook" : "Webhook 已加密保存到系统钥匙串"
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func runConnectionTest() async {
        isTesting = true
        defer { isTesting = false }

        let trimmed = webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try controller.saveKeychainSecret(trimmed, forKey: settings.webhookKeychainKey)
            hasUnsavedEdits = false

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
                    subtitle: "连接个人站点、Memos、Notion Proxy 或任意 REST HTTP 接口",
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
                subtitle: "开启后每次打开捕捉浮窗默认不自动勾选，防误发"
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
                    title: "暂无自定义请求头",
                    subtitle: "可点击右上角添加自定义 Header 或一键填入浏览器 User-Agent"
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
                        "敏感值（存入钥匙串）",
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
            .help("标记为敏感字段（值存入系统 Keychain，不写入 config.json）")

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
                subtitle: "先 POST 图片文件提取返回字段中的 URL，再渲染主请求模板"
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
                            diagnosticMessage = "配置与敏感请求头已安全保存"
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
                            Text("点击「发送测试请求」后，将在此展示 HTTP 状态码与截断响应体摘要（敏感请求头已自动脱敏）。")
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
    @State private var hasRefreshToken = false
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
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DestinationEditorHeader(
                    destination: destination,
                    controller: controller,
                    subtitle: "支持零密钥网页 Intent 兜底或 OAuth 2.0 PKCE 直发 X API v2"
                )

                SettingsSection("发送模式", systemImage: "paperplane") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("发送模式", selection: $settings.mode) {
                            Text("网页 Intent 零 Key 兜底").tag(XDestinationSettings.Mode.webIntent)
                            Text("OAuth 2.0 PKCE 直发 (BYOK)").tag(XDestinationSettings.Mode.oauth2PKCE)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        Text(
                            settings.mode == .oauth2PKCE
                                ? "使用你自己的 X Developer App Client ID，通过系统原生 ASWebAuthenticationSession 授权并直发 X API v2（支持最多 4 张图片直传与 401 自动刷新）。"
                                : "无需任何 API Key：提交后自动在默认浏览器打开 x.com/intent/post 并预填正文；若附带图片则自动复制首图到剪贴板。"
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                }

                if settings.mode == .oauth2PKCE {
                    oauthConfigurationSection
                    oauthCredentialsSection
                } else {
                    webIntentSummarySection
                }

                if let statusMessage {
                    DiagnosticBanner(message: statusMessage, isError: statusIsError)
                }

                HStack(spacing: 10) {
                    Spacer()

                    Button("保存配置") {
                        Task {
                            await persistConfig()
                            statusMessage = "X 出口配置已保存"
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
                    .disabled(isTesting || isAuthorizing)
                }
            }
            .padding(24)
        }
        .onAppear {
            refreshCredentialStatus()
        }
        .onChange(of: settings.mode) { _, _ in
            Task { await persistConfig() }
        }
        .onDisappear {
            guard controller.destinations.contains(where: { $0.id == destination.id }) else { return }
            Task { await persistConfig() }
        }
    }

    private var oauthConfigurationSection: some View {
        SettingsSection("OAuth 2.0 PKCE 应用参数", systemImage: "app.badge.checkmark") {
            SettingsInputRow(
                "Client ID",
                placeholder: "输入 X Developer App Client ID",
                text: $settings.clientID
            )

            SettingsCardDivider()

            SettingsInputRow(
                "Redirect URI",
                placeholder: "quickroute://oauth/x",
                text: $settings.oauthRedirectURI
            ) {
                if settings.oauthRedirectURI != "quickroute://oauth/x" {
                    Button("恢复默认") {
                        settings.oauthRedirectURI = "quickroute://oauth/x"
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }
            }

            SettingsCardDivider()

            SettingsRow(
                title: "Developer Portal 回调设置",
                subtitle: "请将 App Type 设为 Native App，并将 Callback URI 配置为 \(settings.oauthRedirectURI.isEmpty ? "quickroute://oauth/x" : settings.oauthRedirectURI)。"
            ) {
                EmptyView()
            }
        }
    }

    private var oauthCredentialsSection: some View {
        SettingsSection("Keychain 授权状态", systemImage: "lock.fill") {
            SettingsRow(
                title: hasCredentials
                    ? (hasRefreshToken ? "已授权（Access + Refresh Token）" : "已授权（Access Token）")
                    : "未授权",
                subtitle: "权限范围：tweet.write、users.read、media.write、offline.access；Token 仅存 macOS Keychain。"
            ) {
                StatusPill(
                    text: hasCredentials ? "凭据就绪" : "需授权",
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

    private var webIntentSummarySection: some View {
        SettingsSection("网页 Intent 工作流", systemImage: "safari") {
            SettingsRow(
                title: "零密钥即开即用",
                subtitle: "勾选 X 提交后，将在默认浏览器打开发帖页并带入完整正文。"
            ) {
                EmptyView()
            }

            SettingsCardDivider()

            SettingsRow(
                title: "带图自动兜底",
                subtitle: "若包含图片附件，会自动把首图写入系统剪贴板，在网页内按 Cmd+V 即可贴图。"
            ) {
                EmptyView()
            }

            SettingsCardDivider()

            SettingsRow(
                title: "状态回执诚实标识",
                subtitle: "网页 Intent 移交后回执记为「半自动移交」，不会伪装为 API 直发成功。"
            ) {
                EmptyView()
            }
        }
    }

    private func refreshCredentialStatus() {
        hasCredentials = controller.hasXCredentials(for: destination)
        hasRefreshToken = controller.hasXRefreshToken(for: destination)
    }

    private func currentDestinationConfig() -> DestinationConfig {
        var resolved = settings
        if resolved.oauthRedirectURI.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolved.oauthRedirectURI = "quickroute://oauth/x"
        }
        var updated = controller.destinations.first(where: { $0.id == destination.id }) ?? destination
        updated.settings = .x(resolved)
        return updated
    }

    private func persistConfig() async {
        await controller.saveDestination(currentDestinationConfig())
    }

    private func runOAuthAuthorization() async {
        isAuthorizing = true
        defer {
            isAuthorizing = false
            refreshCredentialStatus()
        }

        let config = currentDestinationConfig()
        do {
            let token = try await controller.authorizeXDestination(config)
            let refreshHint = (token.refreshToken?.isEmpty == false) ? "（含自动续期 Refresh Token）" : ""
            statusMessage = "X OAuth 授权成功，凭据已写入系统 Keychain\(refreshHint)"
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func clearAuthorization() {
        do {
            try controller.clearXCredentials(for: destination)
            refreshCredentialStatus()
            statusMessage = "已从系统钥匙串清除 X OAuth 凭据"
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func runConnectionTest() async {
        isTesting = true
        defer {
            isTesting = false
            refreshCredentialStatus()
        }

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
                    subtitle: "零风控半自动分发：按策略复制内容并跳转 web.okjike.com 粘贴发布"
                )

                SettingsSection("零风控半自动分发说明", systemImage: "checkmark.shield") {
                    SettingsRow(
                        title: "不抓包、不保存 Cookie",
                        subtitle: "避免即刻账号触发风控或非官方接口失效。"
                    ) {
                        StatusPill(text: "零风控", color: .green)
                    }

                    SettingsCardDivider()

                    SettingsRow(
                        title: "剪贴板接力 + 网页直达",
                        subtitle: "提交后按策略将正文或首图写入剪贴板，并自动跳转 https://web.okjike.com 供粘贴发布。"
                    ) {
                        EmptyView()
                    }

                    SettingsCardDivider()

                    SettingsRow(
                        title: "回执记录与防误发保护",
                        subtitle: "回执严格记录为「半自动移交」，并默认受公域重置保护。"
                    ) {
                        EmptyView()
                    }
                }

                SettingsSection("剪贴板与浏览器行为", systemImage: "doc.on.clipboard") {
                    SettingsRow(
                        title: "自动打开浏览器",
                        subtitle: "提交后在默认浏览器打开 https://web.okjike.com"
                    ) {
                        Toggle("", isOn: $settings.autoOpenBrowser)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    SettingsCardDivider()

                    SettingsRow(
                        title: "带图时剪贴板写入策略",
                        subtitle: settings.imageClipboardStrategy == .preferText
                            ? "图文并存时优先复制完整文案，图片可在网页中手动拖入或粘贴。"
                            : "图文并存时优先复制第一张图片（纯图片无文字时始终复制首图）。"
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
