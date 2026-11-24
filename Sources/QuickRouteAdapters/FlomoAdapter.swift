import Foundation
import QuickRouteCore

/// flomo Webhook 出口适配器。
///
/// 通过 Keychain 中存储的专属 HTTPS Webhook 地址发送捕捉内容，支持：
/// - P0 默认纯文字降级与明确 `.warning` 提示（避免静默丢图）；
/// - 注入已配置的 `MediaHosting` 时前置上传图片并拼接 Markdown 图片链接；
/// - 服务端错误与错误摘要的 Webhook 秘钥脱敏处理。
public struct FlomoAdapter: DestinationAdapter, Sendable {
    private static let maxBodySnippetLength = 500
    private static let redactedPlaceholder = "[REDACTED]"

    private struct ResolvedConfiguration: Sendable {
        let settings: FlomoDestinationSettings
        let webhookURL: URL
    }

    private struct RequestBody: Encodable, Sendable {
        let content: String
    }

    private struct ResponseBody: Decodable, Sendable {
        let code: Int?
        let message: String?
    }

    /// 对应 `DestinationConfig` 实例。
    public let config: DestinationConfig

    private let keychain: any KeychainStoring
    private let httpTransport: any HTTPTransport
    private let mediaHost: any MediaHosting
    private let dateProvider: any DateProviding

    /// 对应 `DestinationConfig` 实例的唯一标识。
    public var id: UUID {
        config.id
    }

    /// 出口类型（固定为 `.flomo`）。
    public var kind: DestinationKind {
        .flomo
    }

    /// 用户可见出口名称。
    public var displayName: String {
        config.name
    }

    /// 是否属于公域社交出口。
    public var isPublicChannel: Bool {
        config.isPublicChannel
    }

    /// 仅当配置为 `.uploadToMediaHost` 且外部图床已就绪时支持图片转链发送。
    public var supportsImages: Bool {
        guard case let .flomo(settings) = config.settings else {
            return false
        }
        return settings.imageFallbackMode == .uploadToMediaHost && mediaHost.isConfigured
    }

    /// 创建一个 flomo 出口适配器实例。
    /// - Parameters:
    ///   - config: 目标出口配置（`kind` 需为 `.flomo`）。
    ///   - keychain: Keychain 凭据读取存储。
    ///   - httpTransport: HTTP 请求传输层。
    ///   - mediaHost: 可选图床上传服务，默认注入 `NoopMediaHost`。
    ///   - dateProvider: 时间提供者，默认注入 `SystemDateProvider`。
    public init(
        config: DestinationConfig,
        keychain: any KeychainStoring,
        httpTransport: any HTTPTransport,
        mediaHost: any MediaHosting = NoopMediaHost(),
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        self.config = config
        self.keychain = keychain
        self.httpTransport = httpTransport
        self.mediaHost = mediaHost
        self.dateProvider = dateProvider
    }

    /// 校验 flomo 配置与 Keychain 中的 HTTPS Webhook URL 完整性。
    public func validateConfiguration() throws {
        _ = try resolveConfiguration()
    }

    /// 执行轻量配置可用性检查，不向用户 flomo 账号写入测试笔记。
    public func testConnection() async throws -> String {
        let resolved = try resolveConfiguration()
        let host = resolved.webhookURL.host ?? "flomo"
        if resolved.settings.imageFallbackMode == .uploadToMediaHost && !mediaHost.isConfigured {
            return "flomo Webhook 配置有效（主机：\(host)，外部图床未配置，带图将降级仅发文字）。"
        }
        return "flomo Webhook 配置有效（主机：\(host)）。"
    }

    /// 将捕捉载荷发送至 flomo Webhook 并返回发送回执。
    public func send(payload: CapturePayload) async throws -> PublishReceipt {
        guard payload.hasContent else {
            throw AdapterError.emptyPayload
        }

        let resolved = try resolveConfiguration()
        let prepared = try await prepareContent(for: payload, resolved: resolved)
        let request = try buildRequest(webhookURL: resolved.webhookURL, content: prepared.content)
        let response = try await performRequest(request, webhookURL: resolved.webhookURL)
        try validateResponse(response, webhookURL: resolved.webhookURL)

        let status: PublishStatus = prepared.warningMessage.map { .warning(message: $0) } ?? .published(remoteURL: nil)
        return PublishReceipt(
            destinationID: id,
            status: status,
            finishedAt: dateProvider.now
        )
    }

    // MARK: - Configuration & Payload Preparation

    private func resolveConfiguration() throws -> ResolvedConfiguration {
        guard config.kind == .flomo, case let .flomo(settings) = config.settings else {
            throw AdapterError.invalidConfiguration(reason: "出口配置类型与 flomo 适配器不匹配。")
        }

        let keychainKey = settings.webhookKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keychainKey.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "flomo Webhook Keychain 键名不能为空。")
        }

        let storedValue = try keychain.get(forKey: keychainKey)
        let rawURL = storedValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !rawURL.isEmpty else {
            throw AdapterError.missingCredential(key: keychainKey)
        }

        guard
            let components = URLComponents(string: rawURL),
            let scheme = components.scheme?.lowercased(),
            scheme == "https",
            let host = components.host,
            !host.isEmpty,
            let url = components.url
        else {
            throw AdapterError.invalidConfiguration(reason: "flomo Webhook 地址必须为合法的 https:// URL。")
        }

        return ResolvedConfiguration(settings: settings, webhookURL: url)
    }

    private func prepareContent(
        for payload: CapturePayload,
        resolved: ResolvedConfiguration
    ) async throws -> (content: String, warningMessage: String?) {
        guard !payload.images.isEmpty else {
            return (payload.text, nil)
        }

        if resolved.settings.imageFallbackMode == .uploadToMediaHost && mediaHost.isConfigured {
            var markdownLinks: [String] = []
            markdownLinks.reserveCapacity(payload.images.count)

            for image in payload.images {
                do {
                    let remoteURL = try await mediaHost.uploadImage(at: image.localURL, mimeType: image.mimeType)
                    markdownLinks.append("![](\(remoteURL.absoluteString))")
                } catch let error as AdapterError {
                    throw error
                } catch {
                    throw AdapterError.mediaUploadFailed(
                        reason: Self.sanitize(error.localizedDescription, webhookURL: resolved.webhookURL)
                    )
                }
            }

            let linksBlock = markdownLinks.joined(separator: "\n")
            let hasText = !payload.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let content: String
            if !hasText {
                content = linksBlock
            } else if payload.text.hasSuffix("\n") {
                content = payload.text + linksBlock
            } else {
                content = payload.text + "\n" + linksBlock
            }
            return (content, nil)
        }

        let hasText = !payload.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasText else {
            throw AdapterError.mediaUploadFailed(
                reason: "flomo 暂不支持直传图片，纯图片内容在未配置可用图床时无法发送，请补充文字说明或配置外部图床。"
            )
        }

        let notice = "flomo 暂不支持直传图片，已仅发送文字内容（\(payload.images.count) 张图片未上传）。"
        return (payload.text, notice)
    }

    // MARK: - HTTP Request & Response

    private func buildRequest(webhookURL: URL, content: String) throws -> URLRequest {
        var request = URLRequest(url: webhookURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            request.httpBody = try JSONEncoder().encode(RequestBody(content: content))
        } catch {
            throw AdapterError.encodingError(reason: "flomo 请求体 JSON 编码失败：\(error.localizedDescription)")
        }

        return request
    }

    private func performRequest(_ request: URLRequest, webhookURL: URL) async throws -> HTTPResponseData {
        do {
            return try await httpTransport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AdapterError {
            throw sanitizeAdapterError(error, webhookURL: webhookURL)
        } catch let urlError as URLError {
            if urlError.code == .timedOut {
                throw AdapterError.networkTimeout
            }
            if urlError.code == .cancelled {
                throw CancellationError()
            }
            throw AdapterError.serverError(
                statusCode: -1,
                bodySnippet: Self.sanitize(
                    "网络请求失败（URLError \(urlError.code.rawValue)）：\(urlError.localizedDescription)",
                    webhookURL: webhookURL
                )
            )
        } catch {
            throw AdapterError.serverError(
                statusCode: -1,
                bodySnippet: Self.sanitize(error.localizedDescription, webhookURL: webhookURL)
            )
        }
    }

    private func validateResponse(_ response: HTTPResponseData, webhookURL: URL) throws {
        guard (200...299).contains(response.statusCode) else {
            let snippet = buildErrorSnippet(from: response.body, webhookURL: webhookURL)
            throw AdapterError.serverError(statusCode: response.statusCode, bodySnippet: snippet)
        }

        guard let decoded = try? JSONDecoder().decode(ResponseBody.self, from: response.body),
              let code = decoded.code
        else {
            let rawSnippet = Self.sanitizeRawBody(response.body, webhookURL: webhookURL)
            let snippet = rawSnippet.isEmpty ? "flomo 返回了无法解析的响应格式。" : rawSnippet
            throw AdapterError.serverError(statusCode: response.statusCode, bodySnippet: snippet)
        }

        guard code == 0 else {
            let message = decoded.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let detail = message.isEmpty
                ? "flomo 返回业务错误码 \(code)"
                : "code=\(code): \(message)"
            throw AdapterError.serverError(
                statusCode: response.statusCode,
                bodySnippet: Self.sanitize(detail, webhookURL: webhookURL)
            )
        }
    }

    private func buildErrorSnippet(from data: Data, webhookURL: URL) -> String {
        if let decoded = try? JSONDecoder().decode(ResponseBody.self, from: data) {
            let message = decoded.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let code = decoded.code, !message.isEmpty {
                return Self.sanitize("code=\(code): \(message)", webhookURL: webhookURL)
            }
            if !message.isEmpty {
                return Self.sanitize(message, webhookURL: webhookURL)
            }
        }
        return Self.sanitizeRawBody(data, webhookURL: webhookURL)
    }

    private func sanitizeAdapterError(_ error: AdapterError, webhookURL: URL) -> AdapterError {
        switch error {
        case let .serverError(statusCode, bodySnippet):
            return .serverError(
                statusCode: statusCode,
                bodySnippet: Self.sanitize(bodySnippet, webhookURL: webhookURL)
            )
        case let .unauthorized(message):
            return .unauthorized(message: Self.sanitize(message, webhookURL: webhookURL))
        case let .rateLimited(retryAfterSeconds, message):
            return .rateLimited(
                retryAfterSeconds: retryAfterSeconds,
                message: Self.sanitize(message, webhookURL: webhookURL)
            )
        case let .mediaUploadFailed(reason):
            return .mediaUploadFailed(reason: Self.sanitize(reason, webhookURL: webhookURL))
        default:
            return error
        }
    }

    // MARK: - Secret Redaction

    private static func sanitizeRawBody(_ data: Data, webhookURL: URL) -> String {
        guard !data.isEmpty else { return "" }
        let prefixData = data.prefix(8192)
        let decoded = String(decoding: prefixData, as: UTF8.self)
        return sanitize(decoded, webhookURL: webhookURL)
    }

    private static func sanitize(_ text: String, webhookURL: URL) -> String {
        var sanitized = text
        for secret in secretFragments(from: webhookURL) {
            sanitized = sanitized.replacingOccurrences(of: secret, with: redactedPlaceholder)
        }
        sanitized = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
        if sanitized.count > maxBodySnippetLength {
            let endIndex = sanitized.index(sanitized.startIndex, offsetBy: maxBodySnippetLength)
            return String(sanitized[..<endIndex]) + "..."
        }
        return sanitized
    }

    private static func secretFragments(from webhookURL: URL) -> [String] {
        var fragments = Set<String>()
        let absolute = webhookURL.absoluteString
        fragments.insert(absolute)

        let trimmedTrailingSlash = absolute.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !trimmedTrailingSlash.isEmpty {
            fragments.insert(trimmedTrailingSlash)
        }
        if let decoded = absolute.removingPercentEncoding {
            fragments.insert(decoded)
        }

        if webhookURL.path.count > 1 {
            fragments.insert(webhookURL.path)
        }

        for component in webhookURL.pathComponents {
            let normalized = component.lowercased()
            if component != "/" && normalized != "iwh" && normalized != "webhook" && component.count >= 3 {
                fragments.insert(component)
            }
        }

        if let components = URLComponents(url: webhookURL, resolvingAgainstBaseURL: false) {
            for item in components.queryItems ?? [] {
                if let value = item.value, !value.isEmpty {
                    fragments.insert(value)
                }
            }
            if let password = components.password, !password.isEmpty {
                fragments.insert(password)
            }
        }

        return fragments.sorted { $0.count > $1.count }
    }
}
