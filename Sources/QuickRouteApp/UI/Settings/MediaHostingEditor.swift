import QuickRouteAdapters
import QuickRouteCore
import SwiftUI

/// `P5` 设置页「图床与媒体」面板：配置 Cloudflare R2（S3 兼容 AWS SigV4）统一外部图床。
struct MediaHostingEditor: View {
    @Bindable var controller: AppController

    @State private var settings: MediaHostingSettings
    @State private var accessKeyID: String
    @State private var secretAccessKey: String
    @State private var credentialState: MediaHostingSecretDirtyState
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
        let initialAccessKeyID = controller.loadKeychainSecret(forKey: accessKey) ?? ""
        let initialSecretAccessKey = controller.loadKeychainSecret(forKey: secretKey) ?? ""
        _settings = State(initialValue: initial)
        _accessKeyID = State(initialValue: initialAccessKeyID)
        _secretAccessKey = State(initialValue: initialSecretAccessKey)
        _credentialState = State(
            initialValue: MediaHostingSecretDirtyState(
                savedAccessKeyID: initialAccessKeyID,
                savedSecretAccessKey: initialSecretAccessKey
            )
        )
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
                        placeholder: "R2 Access Key ID",
                        text: $accessKeyID,
                        isMonospaced: true,
                        isSecure: !showAccessKeyID
                    ) {
                        Button {
                            showAccessKeyID.toggle()
                        } label: {
                            Image(systemName: showAccessKeyID ? "eye.slash" : "eye")
                                .font(.system(size: 12))
                                .frame(width: 24, height: 20)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(showAccessKeyID ? "隐藏 Access Key ID" : "显示 Access Key ID")
                    }

                    SettingsCardDivider()

                    SettingsInputRow(
                        "Secret Key",
                        placeholder: "R2 Secret Access Key",
                        text: $secretAccessKey,
                        isMonospaced: true,
                        isSecure: !showSecretAccessKey
                    ) {
                        Button {
                            showSecretAccessKey.toggle()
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
            loadFromController()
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

    private func loadFromController() {
        let current = controller.appSettings.mediaHosting
        settings = current
        let accessKey = Self.resolvedKeychainKey(
            current.accessKeyIDKeychainKey,
            fallback: MediaHostingSettings.defaultAccessKeyIDKeychainKey
        )
        let secretKey = Self.resolvedKeychainKey(
            current.secretAccessKeyKeychainKey,
            fallback: MediaHostingSettings.defaultSecretAccessKeyKeychainKey
        )
        let loadedAccessKeyID = controller.loadKeychainSecret(forKey: accessKey) ?? ""
        let loadedSecretAccessKey = controller.loadKeychainSecret(forKey: secretKey) ?? ""
        credentialState.markSaved(accessKeyID: loadedAccessKeyID, secretAccessKey: loadedSecretAccessKey)
        if accessKeyID != loadedAccessKeyID {
            accessKeyID = loadedAccessKeyID
        }
        if secretAccessKey != loadedSecretAccessKey {
            secretAccessKey = loadedSecretAccessKey
        }
    }

    private func normalizedSettings() -> MediaHostingSettings {
        var resolved = settings
        resolved.endpointURL = resolved.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        resolved.bucketName = resolved.bucketName.trimmingCharacters(in: .whitespacesAndNewlines)
        resolved.publicBaseURL = resolved.publicBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        resolved.keyPrefix = resolved.keyPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRegion = resolved.region.trimmingCharacters(in: .whitespacesAndNewlines)
        resolved.region = trimmedRegion.isEmpty ? "auto" : trimmedRegion
        resolved.accessKeyIDKeychainKey = Self.resolvedKeychainKey(
            resolved.accessKeyIDKeychainKey,
            fallback: MediaHostingSettings.defaultAccessKeyIDKeychainKey
        )
        resolved.secretAccessKeyKeychainKey = Self.resolvedKeychainKey(
            resolved.secretAccessKeyKeychainKey,
            fallback: MediaHostingSettings.defaultSecretAccessKeyKeychainKey
        )
        return resolved
    }

    private func saveConfiguration() async {
        let resolved = normalizedSettings()
        settings = resolved
        do {
            try await controller.saveMediaHostingConfiguration(
                resolved,
                accessKeyID: accessKeyID,
                secretAccessKey: secretAccessKey
            )
            credentialState.markSaved(accessKeyID: accessKeyID, secretAccessKey: secretAccessKey)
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
        do {
            let summary = try await controller.testMediaHostingConnection(
                resolved,
                accessKeyID: accessKeyID,
                secretAccessKey: secretAccessKey
            )
            credentialState.markSaved(accessKeyID: accessKeyID, secretAccessKey: secretAccessKey)
            statusMessage = summary
            statusIsError = false
        } catch {
            let storedAccessKeyID = controller.loadKeychainSecret(forKey: resolved.accessKeyIDKeychainKey) ?? ""
            let storedSecretAccessKey = controller.loadKeychainSecret(forKey: resolved.secretAccessKeyKeychainKey) ?? ""
            credentialState.markSaved(accessKeyID: storedAccessKeyID, secretAccessKey: storedSecretAccessKey)
            statusMessage = redactedErrorMessage(error)
            statusIsError = true
        }
    }

    private func persistSilentlyOnToggle() async {
        let resolved = normalizedSettings()
        if (try? await controller.saveMediaHostingConfiguration(
            resolved,
            accessKeyID: accessKeyID,
            secretAccessKey: secretAccessKey
        )) != nil {
            credentialState.markSaved(accessKeyID: accessKeyID, secretAccessKey: secretAccessKey)
        }
    }

    private func persistSilentlyOnDisappear() async {
        let resolved = normalizedSettings()
        if (try? await controller.saveMediaHostingConfiguration(
            resolved,
            accessKeyID: accessKeyID,
            secretAccessKey: secretAccessKey
        )) != nil {
            credentialState.markSaved(accessKeyID: accessKeyID, secretAccessKey: secretAccessKey)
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
