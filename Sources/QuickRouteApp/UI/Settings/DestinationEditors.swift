import AppKit
import QuickRouteAdapters
import QuickRouteCore
import SwiftUI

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
            VStack(alignment: .leading, spacing: 14) {
                headerRow

                GroupBox("根目录授权") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: settings.rootDirectoryPath.isEmpty ? "folder.badge.questionmark" : "folder.fill")
                                .foregroundStyle(settings.rootDirectoryPath.isEmpty ? .orange : Color.accentColor)

                            Text(settings.rootDirectoryPath.isEmpty ? "尚未选择 Markdown / Obsidian 根目录" : settings.rootDirectoryPath)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(settings.rootDirectoryPath.isEmpty ? .orange : .primary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Spacer()

                            Button("选择根目录...") {
                                pickRootDirectory()
                            }
                            .controlSize(.small)
                        }

                        Text("支持选择本地 Obsidian Vault 或任意笔记文件夹，保存 Security-Scoped Bookmark 权限。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                }

                GroupBox("写入模式与路径") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("写入模式", selection: $settings.writeMode) {
                            Text("按日追加 (Daily Note)").tag(MarkdownDestinationSettings.WriteMode.appendDailyNote)
                            Text("每条独立文件").tag(MarkdownDestinationSettings.WriteMode.newFilePerCapture)
                        }
                        .pickerStyle(.segmented)

                        if settings.writeMode == .appendDailyNote {
                            labeledField("Daily 文件命名", placeholder: "yyyy-MM-dd'.md'", text: $settings.dailyFilePattern)
                        } else {
                            labeledField("独立文件命名", placeholder: "yyyy-MM-dd-HHmmss'.md'", text: $settings.newFilePattern)
                        }

                        labeledField("附件目录", placeholder: "attachments", text: $settings.attachmentsSubdir)

                        Picker("图片引用语法", selection: $settings.imageLinkStyle) {
                            Text("标准 Markdown (![](...))").tag(MarkdownDestinationSettings.ImageLinkStyle.standardMarkdown)
                            Text("Obsidian Wikilink (![[...]])").tag(MarkdownDestinationSettings.ImageLinkStyle.obsidianWikilink)
                        }
                    }
                    .padding(6)
                }

                GroupBox("条目模板与 Frontmatter") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("条目模板（支持 {{HH:mm}}、{{text}}、{{images}}、{{tags}}、{{date}}）")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        TextEditor(text: $settings.entryTemplate)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(height: 64)
                            .padding(4)
                            .background(Color.primary.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                        Toggle("新建文件时写入 YAML Frontmatter", isOn: $enableFrontmatter)

                        if enableFrontmatter {
                            TextEditor(text: $frontmatterText)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(height: 58)
                                .padding(4)
                                .background(Color.primary.opacity(0.04))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }

                        Toggle("条目末尾自动追加 #标签 行 (appendTagsLine)", isOn: $settings.appendTagsLine)
                    }
                    .padding(6)
                }

                if let statusMessage {
                    diagnosticBanner(message: statusMessage, isError: statusIsError)
                }

                HStack {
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
                        Task {
                            await runConnectionTest()
                        }
                    } label: {
                        HStack(spacing: 4) {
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
            .padding(16)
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

    private var headerRow: some View {
        HStack {
            Label(destination.name, systemImage: "doc.text")
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            Text("私域笔记")
                .font(.system(size: 11))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.green.opacity(0.14))
                .foregroundStyle(.green)
                .clipShape(Capsule())
        }
    }

    private func labeledField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .frame(width: 96, alignment: .leading)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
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

        var updated = destination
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
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label(destination.name, systemImage: "note.text")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("Keychain 加密")
                        .font(.system(size: 11))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14))
                        .foregroundStyle(Color.accentColor)
                        .clipShape(Capsule())
                }

                GroupBox("专属 Webhook 地址") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Group {
                                if showSecret {
                                    TextField("https://flomoapp.com/iwh/...", text: $webhookURL)
                                } else {
                                    SecureField("https://flomoapp.com/iwh/...", text: $webhookURL)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onChange(of: webhookURL) { _, _ in
                                hasUnsavedEdits = true
                            }
                            .onSubmit {
                                Task { await saveSecretOnly() }
                            }

                            Button {
                                showSecret.toggle()
                            } label: {
                                Image(systemName: showSecret ? "eye.slash" : "eye")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.bordered)
                            .help(showSecret ? "隐藏 Webhook URL" : "显示 Webhook URL")
                        }

                        HStack {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.green)
                            Text("Webhook URL 仅存入 macOS Keychain（键：\(settings.webhookKeychainKey)），绝不明文写入 config.json。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(6)
                }

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text("官方 Webhook 仅接收文本，带图时将发出警告并仅发送文字")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                if let statusMessage {
                    diagnosticBanner(message: statusMessage, isError: statusIsError)
                }

                HStack {
                    if hasUnsavedEdits {
                        Text("有未保存凭据修改")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    }

                    Spacer()

                    Button("保存配置") {
                        Task { await saveSecretOnly() }
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task { await runConnectionTest() }
                    } label: {
                        HStack(spacing: 4) {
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
            .padding(16)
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
            var updated = destination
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

            var config = destination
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
            VStack(alignment: .leading, spacing: 14) {
                basicSection
                endpointSection
                headersSection
                mediaUploadSection
                bodyTemplateSection
                testAndDiagnosticsSection
            }
            .padding(16)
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
        GroupBox("基本信息") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("出口名称")
                        .font(.system(size: 12))
                        .frame(width: 72, alignment: .leading)
                    TextField("例如：个人站点草稿 / Memos", text: $name)
                        .textFieldStyle(.roundedBorder)
                }

                Toggle("是否公开渠道（开启后每次打开浮窗默认不自动勾选，防误发）", isOn: $isPublicChannel)
                    .font(.system(size: 12))
            }
            .padding(6)
        }
    }

    private var endpointSection: some View {
        GroupBox("主请求配置") {
            HStack(spacing: 8) {
                Picker("Method", selection: $settings.method) {
                    ForEach(CustomWebhookSettings.HTTPMethod.allCases, id: \.self) { method in
                        Text(method.rawValue).tag(method)
                    }
                }
                .labelsHidden()
                .frame(width: 82)

                TextField("https://api.example.com/v1/contents", text: $settings.endpointURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
            }
            .padding(6)
        }
    }

    private var headersSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if settings.headers.isEmpty {
                    Text("暂无自定义请求头，可点击右上角添加或一键填入浏览器 User-Agent。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach($settings.headers) { $entry in
                        headerRow(entry: $entry)
                    }
                }
            }
            .padding(6)
        } label: {
            HStack {
                Text("请求头 (Headers)")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("+ 浏览器 User-Agent") {
                    insertBrowserUserAgentHeader()
                }
                .controlSize(.small)

                Button("+ 添加 Header") {
                    settings.headers.append(
                        CustomWebhookSettings.HeaderEntry(key: "", value: "", isSecret: false)
                    )
                }
                .controlSize(.small)
            }
        }
    }

    private func headerRow(entry: Binding<CustomWebhookSettings.HeaderEntry>) -> some View {
        let entryID = entry.wrappedValue.id
        let isSecret = entry.wrappedValue.isSecret

        return HStack(spacing: 6) {
            TextField("Header Name", text: entry.key)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 130)

            if isSecret {
                SecureField(
                    "敏感值（存入钥匙串）",
                    text: Binding(
                        get: { secretHeaderValues[entryID] ?? "" },
                        set: { secretHeaderValues[entryID] = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
            } else {
                TextField("Header Value", text: entry.value)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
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
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("标记为敏感字段（值存入系统 Keychain，不写入 config.json）")

            Button {
                removeHeader(id: entryID)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private var mediaUploadSection: some View {
        GroupBox("两步媒体上传（可选）") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("先上传图片提取 URL，再渲染主请求模板", isOn: $settings.mediaUploadStep.isEnabled)
                    .font(.system(size: 12))

                if settings.mediaUploadStep.isEnabled {
                    HStack {
                        Text("上传 URL")
                            .font(.system(size: 11))
                            .frame(width: 84, alignment: .leading)
                        TextField("https://api.example.com/v1/media/upload", text: $settings.mediaUploadStep.endpointURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                    }

                    HStack(spacing: 12) {
                        HStack {
                            Text("文件字段名")
                                .font(.system(size: 11))
                                .frame(width: 84, alignment: .leading)
                            TextField("file", text: $settings.mediaUploadStep.fileFieldName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                        }

                        HStack {
                            Text("响应提取路径")
                                .font(.system(size: 11))
                            TextField("data.url", text: $settings.mediaUploadStep.responseURLPath)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("附加表单字段（可选）")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("+ 字段") {
                                extraFormRows.append(ExtraFormFieldRow(id: UUID(), key: "", value: ""))
                            }
                            .controlSize(.mini)
                        }

                        ForEach($extraFormRows) { $row in
                            HStack(spacing: 6) {
                                TextField("字段名", text: $row.key)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(width: 120)
                                TextField("字段值", text: $row.value)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11, design: .monospaced))
                                Button {
                                    extraFormRows.removeAll { $0.id == row.id }
                                } label: {
                                    Image(systemName: "xmark.circle")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(6)
        }
    }

    private var bodyTemplateSection: some View {
        GroupBox("Body 模板编辑器") {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.bodyVariables, id: \.self) { variable in
                            Button(variable) {
                                insertTemplateVariable(variable)
                            }
                            .controlSize(.mini)
                            .buttonStyle(.bordered)
                            .font(.system(size: 10, design: .monospaced))
                        }
                    }
                }

                TextEditor(text: $settings.bodyTemplate)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 110)
                    .padding(4)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .padding(6)
        }
    }

    private var testAndDiagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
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

                Spacer()

                Button {
                    Task { await runTestRequest() }
                } label: {
                    HStack(spacing: 4) {
                        if isTesting {
                            ProgressView().controlSize(.mini)
                        }
                        Text(isTesting ? "请求发送中..." : "发送测试请求")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isTesting)
            }

            DisclosureGroup("响应诊断预览", isExpanded: $isDiagnosticsExpanded) {
                Group {
                    if let diagnosticMessage {
                        diagnosticBanner(message: diagnosticMessage, isError: diagnosticIsError, selectable: true)
                    } else {
                        Text("点击「发送测试请求」后，将在此展示 HTTP 状态码与截断响应体摘要（敏感请求头已自动脱敏）。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 12, weight: .medium))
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

        var updatedConfig = destination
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

// MARK: - Upcoming M4 Preview Card

struct UpcomingM4DestinationView: View {
    let destination: DestinationConfig

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: destination.kind == .x ? "at" : "bubble.left.and.bubble.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(destination.name)
                    .font(.system(size: 16, weight: .semibold))

                Text("M4 阶段接入")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.16))
                    .foregroundStyle(.secondary)
                    .clipShape(Capsule())
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    if destination.kind == .x {
                        Text("X 出口将于 M4 阶段接入，支持两种分发方式：")
                            .font(.system(size: 13, weight: .medium))
                        Text("• BYOK 模式：OAuth 2.0 PKCE + X API v2（支持最多 4 张图片直传与 401 自动刷新）")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text("• 零 Key 兜底：网页 Intent 一键预填跳转，配合实时 280 权重字数校验")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("即刻出口将于 M4 阶段接入，提供半自动分发工作流：")
                            .font(.system(size: 13, weight: .medium))
                        Text("• 按策略自动写入剪贴板（优先文本或优先首图）并打开即刻网页版")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text("• 回执明确标识为「半自动移交」，配合公域渠道防误发保护")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Text("当前 M3 已完整支持「本地 Markdown」「flomo」与「自定义 HTTP / Webhook」真实路由与队列重试。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Shared Diagnostic Banner

private func diagnosticBanner(message: String, isError: Bool, selectable: Bool = false) -> some View {
    HStack(alignment: .top, spacing: 8) {
        Image(systemName: isError ? "xmark.octagon.fill" : "checkmark.circle.fill")
            .font(.system(size: 12))
            .foregroundStyle(isError ? .red : .green)
            .padding(.top, 2)

        Group {
            if selectable {
                Text(message)
                    .textSelection(.enabled)
            } else {
                Text(message)
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .foregroundStyle(isError ? .red : .primary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(10)
    .background((isError ? Color.red : Color.green).opacity(0.11))
    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
}
