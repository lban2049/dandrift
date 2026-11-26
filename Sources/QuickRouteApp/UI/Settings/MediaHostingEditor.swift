import QuickRouteAdapters
import QuickRouteCore
import SwiftUI

/// `P5` 设置页「图床与媒体」面板：配置 Cloudflare R2（S3 兼容 AWS SigV4）统一外部图床。
struct MediaHostingEditor: View {
    @Bindable var controller: AppController

    @State private var settings: MediaHostingSettings
    @State private var accessKeyID: String
    @State private var secretAccessKey: String
    @State private var credentialState: OnDemandMediaHostingCredentialState
    @State private var showAccessKeyID = false
    @State private var showSecretAccessKey = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var isTesting = false

    init(controller: AppController) {
        self.controller = controller
        let initial = controller.appSettings.mediaHosting
        let accessKey = Self.resolvedKeychainKey(
            initial.accessKeyIDKeychainKey,
            fallback: MediaHostingSettings.defaultAccessKeyIDKeychainKey
        )
        let secretKey = Self.resolvedKeychainKey(
            initial.secretAccessKeyKeychainKey,
            fallback: MediaHostingSettings.defaultSecretAccessKeyKeychainKey
        )

        var initialState = OnDemandMediaHostingCredentialState()
        let cachedAK = initialState.accessKeyID.applyCacheLookup(
            controller.cachedKeychainSecretIfLoaded(forKey: accessKey)
        ) ?? ""
        let cachedSK = initialState.secretAccessKey.applyCacheLookup(
            controller.cachedKeychainSecretIfLoaded(forKey: secretKey)
        ) ?? ""

        _settings = State(initialValue: initial)
        _accessKeyID = State(initialValue: cachedAK)
        _secretAccessKey = State(initialValue: cachedSK)
        _credentialState = State(initialValue: initialState)
    }

    private var hasUnsavedSecretEdits: Bool {
        credentialState.hasUnsavedSecretEdits(
            accessKeyID: accessKeyID,
            secretAccessKey: secretAccessKey
        )
    }

    private var statusBadge: (text: String, color: Color) {
        if !settings.isEnabled {
            return ("未启用", .secondary)
        }
        if controller.isMediaHostConfigured && !hasUnsavedSecretEdits {
            return ("已就绪", .green)
        }
        return ("待完善", .orange)
    }

    private var accessKeyPlaceholder: String {
        switch credentialState.accessKeyID.loadState {
        case .loaded:
            return "R2 Access Key ID"
        case .unloaded:
            return "已存钥匙串或未配置（点击读取或输入新值）"
        case .loadFailed:
            return "钥匙串读取失败（点击重试或输入新值）"
        }
    }

    private var secretKeyPlaceholder: String {
        switch credentialState.secretAccessKey.loadState {
        case .loaded:
            return "R2 Secret Access Key"
        case .unloaded:
            return "已存钥匙串或未配置（点击读取或输入新值）"
        case .loadFailed:
            return "钥匙串读取失败（点击重试或输入新值）"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsPageHeader(
                    systemImage: "photo.on.rectangle.angled",
                    title: "图床与媒体",
                    subtitle: "配置 Cloudflare R2（S3 兼容），为 flomo、X (Buffer) 与自定义接口提供自动传图"
                ) {
                    HStack(spacing: 10) {
                        StatusPill(text: statusBadge.text, color: statusBadge.color)

                        HStack(spacing: 6) {
                            Text("启用 R2 图床")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)

                            Toggle("", isOn: $settings.isEnabled)
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }
                    }
                }

                SettingsSection("存储桶与访问域名", systemImage: "externaldrive.connected.to.line.below") {
                    SettingsInputRow(
                        "Endpoint",
                        placeholder: "https://<account_id>.r2.cloudflarestorage.com",
                        text: $settings.endpointURL
                    )

                    SettingsCardDivider()

                    SettingsInputRow(
                        "Bucket",
                        placeholder: "my-dandrift-media",
                        text: $settings.bucketName
                    )

                    SettingsCardDivider()

                    SettingsInputRow(
                        "Public URL",
                        placeholder: "https://img.example.com",
                        text: $settings.publicBaseURL
                    )

                    SettingsCardDivider()

                    SettingsInputRow(
                        "路径前缀",
                        placeholder: "quickroute/（可选）",
                        text: $settings.keyPrefix
                    )

                    SettingsCardDivider()

                    SettingsInputRow(
                        "Region",
                        placeholder: "auto",
                        text: $settings.region
                    )
                }

                SettingsSection("API 凭据（存 Keychain）", systemImage: "key.fill") {
                    SettingsInputRow(
                        "Access Key ID",
                        placeholder: accessKeyPlaceholder,
                        text: $accessKeyID,
                        isMonospaced: true,
                        isSecure: !showAccessKeyID
                    ) {
                        HStack(spacing: 6) {
                            if !credentialState.accessKeyID.loadState.isLoaded {
                                Button(credentialState.accessKeyID.loadState.isLoadFailed ? "重试" : "读取") {
                                    _ = loadAccessKeyIDOnDemand()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("按需从系统钥匙串读取 Access Key ID")
                            }

                            Button {
                                toggleShowAccessKeyID()
                            } label: {
                                Image(systemName: showAccessKeyID ? "eye.slash" : "eye")
                                    .font(.system(size: 12))
                                    .frame(width: 24, height: 20)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(showAccessKeyID ? "隐藏 Access Key ID" : "显示 Access Key ID")
                        }
                    }

                    SettingsCardDivider()

                    SettingsInputRow(
                        "Secret Key",
                        placeholder: secretKeyPlaceholder,
                        text: $secretAccessKey,
                        isMonospaced: true,
                        isSecure: !showSecretAccessKey
                    ) {
                        HStack(spacing: 6) {
                            if !credentialState.secretAccessKey.loadState.isLoaded {
                                Button(credentialState.secretAccessKey.loadState.isLoadFailed ? "重试" : "读取") {
                                    _ = loadSecretAccessKeyOnDemand()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("按需从系统钥匙串读取 Secret Access Key")
                            }

                            Button {
                                toggleShowSecretAccessKey()
                            } label: {
                                Image(systemName: showSecretAccessKey ? "eye.slash" : "eye")
                                    .font(.system(size: 12))
                                    .frame(width: 24, height: 20)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(showSecretAccessKey ? "隐藏 Secret Access Key" : "显示 Secret Access Key")
                        }
                    }
                }

                SettingsSection("Cloudflare R2 免费配置说明", systemImage: "info.circle") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("• 免费额度：Cloudflare R2 每月提供 10 GB 存储、100 万次写入与 1,000 万次读取，且免出站流量费。")
                        Text("• 公开域名：请在 Bucket 设置中绑定自定义 HTTPS 域名（如 https://img.example.com）或开启 r2.dev 公网访问。")
                        Text("• 创建密钥：前往 R2 → Manage R2 API Tokens 创建具备「Object Read & Write」权限的 Token，填入 Endpoint、Access Key ID 与 Secret Access Key（Region 保持 auto）。")
                        Text("• 安全边界：Access Key ID 与 Secret Access Key 仅保存于 macOS Keychain，绝不写入 config.json。")
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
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
                        Task { await saveConfiguration() }
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task { await runUploadTest() }
                    } label: {
                        HStack(spacing: 5) {
                            if isTesting {
                                ProgressView().controlSize(.mini)
                            }
                            Text(isTesting ? "上传测试中..." : "测试上传")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isTesting)
                }
            }
            .padding(24)
        }
        .onAppear {
            loadFromControllerCacheOnly()
        }
        .onChange(of: settings.isEnabled) { _, _ in
            Task { await persistSilentlyOnToggle() }
        }
        .onDisappear {
            Task { await persistSilentlyOnDisappear() }
        }
    }

    // MARK: - Helpers

    private static func resolvedKeychainKey(_ key: String, fallback: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private func resolvedAccessKeychainKey(in source: MediaHostingSettings) -> String {
        Self.resolvedKeychainKey(
            source.accessKeyIDKeychainKey,
            fallback: MediaHostingSettings.defaultAccessKeyIDKeychainKey
        )
    }

    private func resolvedSecretKeychainKey(in source: MediaHostingSettings) -> String {
        Self.resolvedKeychainKey(
            source.secretAccessKeyKeychainKey,
            fallback: MediaHostingSettings.defaultSecretAccessKeyKeychainKey
        )
    }

    private func loadFromControllerCacheOnly() {
        let current = controller.appSettings.mediaHosting
        settings = current
        syncCredentialsFromCacheIfLoaded(settings: current)
    }

    private func syncCredentialsFromCacheIfLoaded(settings source: MediaHostingSettings) {
        let accessKey = resolvedAccessKeychainKey(in: source)
        let secretKey = resolvedSecretKeychainKey(in: source)

        if !credentialState.shouldPersistAccessKeyID(currentValue: accessKeyID),
           let cachedAK = credentialState.accessKeyID.applyCacheLookup(
               controller.cachedKeychainSecretIfLoaded(forKey: accessKey)
           ),
           accessKeyID != cachedAK {
            accessKeyID = cachedAK
        }

        if !credentialState.shouldPersistSecretAccessKey(currentValue: secretAccessKey),
           let cachedSK = credentialState.secretAccessKey.applyCacheLookup(
               controller.cachedKeychainSecretIfLoaded(forKey: secretKey)
           ),
           secretAccessKey != cachedSK {
            secretAccessKey = cachedSK
        }
    }

    @discardableResult
    private func loadAccessKeyIDOnDemand() -> Bool {
        let key = resolvedAccessKeychainKey(in: settings)
        let result = controller.loadKeychainSecretResult(forKey: key)
        if let loaded = credentialState.accessKeyID.applyLoadResult(result) {
            if !credentialState.shouldPersistAccessKeyID(currentValue: accessKeyID) || accessKeyID.isEmpty {
                accessKeyID = loaded
            }
            if statusIsError {
                statusMessage = nil
                statusIsError = false
            }
            return true
        }
        if let error = result.error {
            statusMessage = redactedErrorMessage(error)
            statusIsError = true
        }
        return false
    }

    @discardableResult
    private func loadSecretAccessKeyOnDemand() -> Bool {
        let key = resolvedSecretKeychainKey(in: settings)
        let result = controller.loadKeychainSecretResult(forKey: key)
        if let loaded = credentialState.secretAccessKey.applyLoadResult(result) {
            if !credentialState.shouldPersistSecretAccessKey(currentValue: secretAccessKey) || secretAccessKey.isEmpty {
                secretAccessKey = loaded
            }
            if statusIsError {
                statusMessage = nil
                statusIsError = false
            }
            return true
        }
        if let error = result.error {
            statusMessage = redactedErrorMessage(error)
            statusIsError = true
        }
        return false
    }

    private func toggleShowAccessKeyID() {
        if showAccessKeyID {
            showAccessKeyID = false
            return
        }
        if !credentialState.accessKeyID.loadState.isLoaded,
           !credentialState.shouldPersistAccessKeyID(currentValue: accessKeyID) {
            if loadAccessKeyIDOnDemand() {
                showAccessKeyID = true
            }
            return
        }
        showAccessKeyID = true
    }

    private func toggleShowSecretAccessKey() {
        if showSecretAccessKey {
            showSecretAccessKey = false
            return
        }
        if !credentialState.secretAccessKey.loadState.isLoaded,
           !credentialState.shouldPersistSecretAccessKey(currentValue: secretAccessKey) {
            if loadSecretAccessKeyOnDemand() {
                showSecretAccessKey = true
            }
            return
        }
        showSecretAccessKey = true
    }

    private func normalizedSettings() -> MediaHostingSettings {
        var resolved = settings
        resolved.endpointURL = resolved.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        resolved.bucketName = resolved.bucketName.trimmingCharacters(in: .whitespacesAndNewlines)
        resolved.publicBaseURL = resolved.publicBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        resolved.keyPrefix = resolved.keyPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRegion = resolved.region.trimmingCharacters(in: .whitespacesAndNewlines)
        resolved.region = trimmedRegion.isEmpty ? "auto" : trimmedRegion
        resolved.accessKeyIDKeychainKey = resolvedAccessKeychainKey(in: resolved)
        resolved.secretAccessKeyKeychainKey = resolvedSecretKeychainKey(in: resolved)
        return resolved
    }

    private func pendingSecretsToPersist() -> (accessKeyID: String?, secretAccessKey: String?) {
        let ak = credentialState.shouldPersistAccessKeyID(currentValue: accessKeyID)
            ? SecretFieldDirtyTracker.normalize(accessKeyID)
            : nil
        let sk = credentialState.shouldPersistSecretAccessKey(currentValue: secretAccessKey)
            ? SecretFieldDirtyTracker.normalize(secretAccessKey)
            : nil
        return (ak, sk)
    }

    private func saveConfiguration() async {
        let resolved = normalizedSettings()
        settings = resolved
        let pending = pendingSecretsToPersist()
        do {
            try await controller.saveMediaHostingConfiguration(
                resolved,
                accessKeyID: pending.accessKeyID,
                secretAccessKey: pending.secretAccessKey
            )
            credentialState.markSaved(
                accessKeyID: pending.accessKeyID,
                secretAccessKey: pending.secretAccessKey
            )
            if resolved.isEnabled && !controller.isMediaHostConfigured {
                statusMessage = "配置已保存，请补充完整 Endpoint、Bucket、Public URL 与 R2 密钥后再启用测试。"
                statusIsError = false
            } else {
                statusMessage = resolved.isEnabled ? "R2 图床配置已保存并即时生效" : "已保存（R2 图床当前未启用）"
                statusIsError = false
            }
        } catch {
            statusMessage = redactedErrorMessage(error)
            statusIsError = true
        }
    }

    private func runUploadTest() async {
        isTesting = true
        defer { isTesting = false }

        let resolved = normalizedSettings()
        settings = resolved
        let pending = pendingSecretsToPersist()
        do {
            let summary = try await controller.testMediaHostingConnection(
                resolved,
                accessKeyID: pending.accessKeyID,
                secretAccessKey: pending.secretAccessKey
            )
            credentialState.markSaved(
                accessKeyID: pending.accessKeyID,
                secretAccessKey: pending.secretAccessKey
            )
            syncCredentialsFromCacheIfLoaded(settings: resolved)
            statusMessage = summary
            statusIsError = false
        } catch {
            syncCredentialsFromCacheIfLoaded(settings: resolved)
            statusMessage = redactedErrorMessage(error)
            statusIsError = true
        }
    }

    private func persistSilentlyOnToggle() async {
        let resolved = normalizedSettings()
        let pending = pendingSecretsToPersist()
        if (try? await controller.saveMediaHostingConfiguration(
            resolved,
            accessKeyID: pending.accessKeyID,
            secretAccessKey: pending.secretAccessKey
        )) != nil {
            credentialState.markSaved(
                accessKeyID: pending.accessKeyID,
                secretAccessKey: pending.secretAccessKey
            )
        }
    }

    private func persistSilentlyOnDisappear() async {
        let resolved = normalizedSettings()
        let pending = pendingSecretsToPersist()
        let hasSettingsChanges = resolved != controller.appSettings.mediaHosting
        guard hasSettingsChanges || pending.accessKeyID != nil || pending.secretAccessKey != nil else {
            return
        }

        if (try? await controller.saveMediaHostingConfiguration(
            resolved,
            accessKeyID: pending.accessKeyID,
            secretAccessKey: pending.secretAccessKey
        )) != nil {
            credentialState.markSaved(
                accessKeyID: pending.accessKeyID,
                secretAccessKey: pending.secretAccessKey
            )
        }
    }

    private func redactedErrorMessage(_ error: Error) -> String {
        var text = error.localizedDescription
        for secret in [accessKeyID, secretAccessKey]
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .filter({ !$0.isEmpty }) {
            text = text.replacingOccurrences(of: secret, with: "[REDACTED]")
        }
        return text
    }
}
