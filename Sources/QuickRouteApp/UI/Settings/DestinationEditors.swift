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
            VStack(alignment: .leading, spacing: 14) {
                headerRow

                GroupBox("发送模式") {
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
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    }
                    .padding(6)
                }

                if settings.mode == .oauth2PKCE {
                    oauthConfigurationSection
                    oauthCredentialsSection
                } else {
                    webIntentSummarySection
                }

                if let statusMessage {
                    diagnosticBanner(message: statusMessage, isError: statusIsError)
                }

                HStack {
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
                        HStack(spacing: 4) {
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
            .padding(16)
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

    private var headerRow: some View {
        HStack {
            Label(destination.name, systemImage: "at")
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            Text("公域社交")
                .font(.system(size: 11))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.16))
                .foregroundStyle(.orange)
                .clipShape(Capsule())
        }
    }

    private var oauthConfigurationSection: some View {
        GroupBox("OAuth 2.0 PKCE 应用参数") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Client ID")
                        .font(.system(size: 12))
                        .frame(width: 84, alignment: .leading)
                    TextField("输入 X Developer App Client ID", text: $settings.clientID)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }

                HStack {
                    Text("Redirect URI")
                        .font(.system(size: 12))
                        .frame(width: 84, alignment: .leading)
                    TextField("quickroute://oauth/x", text: $settings.oauthRedirectURI)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    if settings.oauthRedirectURI != "quickroute://oauth/x" {
                        Button("恢复默认") {
                            settings.oauthRedirectURI = "quickroute://oauth/x"
                        }
                        .controlSize(.small)
                    }
                }

                Text("请在 X Developer Portal 将 App Type 设为 Native App，并将 Callback URI 配置为 \(settings.oauthRedirectURI.isEmpty ? "quickroute://oauth/x" : settings.oauthRedirectURI)。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(6)
        }
    }

    private var oauthCredentialsSection: some View {
        GroupBox("Keychain 授权状态") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(hasCredentials ? Color.green : Color.orange)
                        .frame(width: 9, height: 9)

                    Text(
                        hasCredentials
                            ? (hasRefreshToken ? "已授权（Access + Refresh Token 已存 Keychain）" : "已授权（Access Token 已存 Keychain）")
                            : "未授权（需完成 OAuth 登录获取 Token）"
                    )
                    .font(.system(size: 12, weight: .medium))

                    Spacer()
                }

                HStack(spacing: 8) {
                    Button {
                        Task { await runOAuthAuthorization() }
                    } label: {
                        HStack(spacing: 4) {
                            if isAuthorizing {
                                ProgressView().controlSize(.mini)
                            }
                            Text(isAuthorizing ? "授权中..." : (hasCredentials ? "重新授权" : "授权登录"))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        isAuthorizing
                            || isTesting
                            || settings.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )

                    Button("清除授权", role: .destructive) {
                        clearAuthorization()
                    }
                    .buttonStyle(.bordered)
                    .disabled(!hasCredentials || isAuthorizing || isTesting)
                }

                Text("权限范围：tweet.write、users.read、media.write、offline.access；Token 仅存于 macOS Keychain，绝不写入 config.json。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(6)
        }
    }

    private var webIntentSummarySection: some View {
        GroupBox("网页 Intent 工作流") {
            VStack(alignment: .leading, spacing: 6) {
                Text("• 零密钥即开即用：勾选 X 提交后，将在默认浏览器打开发帖页并带入完整正文。")
                    .font(.system(size: 12))
                Text("• 带图自动兜底：若包含图片附件，会自动把首图写入系统剪贴板，在网页内按 Cmd+V 即可贴图。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text("• 状态回执诚实标识：网页 Intent 移交后回执记为「半自动移交」，不会伪装为 API 直发成功。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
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
        var updated = destination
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
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label(destination.name, systemImage: "bubble.left.and.bubble.right")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("半自动 · 零风控")
                        .font(.system(size: 11))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.16))
                        .foregroundStyle(.orange)
                        .clipShape(Capsule())
                }

                GroupBox("零风控半自动分发说明") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("• 不抓包、不存储网页 Cookie 或私有接口凭据，避免即刻账号风控或接口失效。")
                            .font(.system(size: 12))
                        Text("• 提交后按策略把正文或首图写入剪贴板，并自动跳转 https://web.okjike.com 供粘贴发布。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text("• 回执严格记录为「半自动移交」，并受公域防误发重置保护。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox("剪贴板与浏览器行为") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("自动打开浏览器（https://web.okjike.com）", isOn: $settings.autoOpenBrowser)
                            .font(.system(size: 12))

                        VStack(alignment: .leading, spacing: 6) {
                            Text("带图时剪贴板写入策略")
                                .font(.system(size: 12, weight: .medium))

                            Picker("带图剪贴板策略", selection: $settings.imageClipboardStrategy) {
                                Text("优先复制文字").tag(JikeDestinationSettings.ImageClipboardStrategy.preferText)
                                Text("优先复制首图").tag(JikeDestinationSettings.ImageClipboardStrategy.preferFirstImage)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()

                            Text(
                                settings.imageClipboardStrategy == .preferText
                                    ? "图文同时存在时优先复制完整文案到剪贴板，图片可在网页中手动拖入或粘贴。"
                                    : "图文同时存在时优先复制第一张图片到剪贴板（纯图片无文字时始终复制首图）。"
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        }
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
                            statusMessage = "即刻出口配置已保存"
                            statusIsError = false
                        }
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
        var updated = destination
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
