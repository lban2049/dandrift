import Foundation
import QuickRouteCore

/// 自定义 HTTP / Webhook 出口适配器。
///
/// 支持：
/// - 基于双大括号变量的 JSON / 文本模板渲染（`{{text_json}}`、`{{text_raw}}`、
///   `{{title_or_first_line_json}}`、`{{tags_json_array}}`、`{{image_urls_json_array}}`、
///   `{{first_image_url_json}}`、`{{created_at_iso}}`）；
/// - 可选两步媒体上传（`multipart/form-data` 上传图片并按点分路径提取响应 JSON 中的图片 URL）；
/// - 从 `KeychainStoring` 注入敏感请求头，并在错误诊断摘要中自动脱敏与截断（`<= 500` 字符）。
public struct CustomWebhookAdapter: DestinationAdapter, Sendable {
    /// 预设桌面浏览器 `User-Agent` 字符串，用于规避常见 WAF 对默认客户端 UA 的拦截。
    public static let browserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    /// 预设 Safari 桌面浏览器 `User-Agent` 字符串。
    public static let safariBrowserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15"

    /// 非 2xx 响应诊断摘要与测试响应摘要的最大字符长度。
    public static let maxDiagnosticBodyLength = 500

    /// 对应 `DestinationConfig` 实例的唯一标识。
    public let id: UUID

    /// 出口类型（固定为 `.customWebhook`）。
    public let kind: DestinationKind = .customWebhook

    /// 用户可见出口名称。
    public let displayName: String

    /// 是否属于公域社交出口。
    public let isPublicChannel: Bool

    /// 自定义 Webhook 出口配置参数。
    public let settings: CustomWebhookSettings

    private let keychain: any KeychainStoring
    private let httpTransport: any HTTPTransport
    private let mediaHost: any MediaHosting
    private let dateProvider: any DateProviding

    /// 当前配置是否支持图片上传（独立两步上传已开启，或全局外部图床已就绪）。
    public var supportsImages: Bool {
        settings.mediaUploadStep.isEnabled || mediaHost.isConfigured
    }

    /// 直接通过配置参数与依赖创建自定义 Webhook 适配器。
    /// - Parameters:
    ///   - id: 出口唯一标识。
    ///   - displayName: 显示名称。
    ///   - isPublicChannel: 是否属于公域社交出口。
    ///   - settings: 自定义 Webhook 具体配置。
    ///   - keychain: Keychain 凭据存储服务。
    ///   - httpTransport: HTTP 网络传输抽象。
    ///   - mediaHost: 可选全局外部图床服务（当未开启两步上传时自动复用），默认注入 `NoopMediaHost`。
    ///   - dateProvider: 当前时间提供者。
    public init(
        id: UUID = UUID(),
        displayName: String,
        isPublicChannel: Bool = false,
        settings: CustomWebhookSettings,
        keychain: any KeychainStoring,
        httpTransport: any HTTPTransport,
        mediaHost: any MediaHosting = NoopMediaHost(),
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        self.id = id
        self.displayName = displayName
        self.isPublicChannel = isPublicChannel
        self.settings = settings
        self.keychain = keychain
        self.httpTransport = httpTransport
        self.mediaHost = mediaHost
        self.dateProvider = dateProvider
    }

    /// 从通用 `DestinationConfig` 构造自定义 Webhook 适配器；当类型不匹配时返回 `nil`。
    public init?(
        config: DestinationConfig,
        keychain: any KeychainStoring,
        httpTransport: any HTTPTransport,
        mediaHost: any MediaHosting = NoopMediaHost(),
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        guard config.kind == .customWebhook,
              case let .customWebhook(webhookSettings) = config.settings
        else {
            return nil
        }

        self.init(
            id: config.id,
            displayName: config.name,
            isPublicChannel: config.isPublicChannel,
            settings: webhookSettings,
            keychain: keychain,
            httpTransport: httpTransport,
            mediaHost: mediaHost,
            dateProvider: dateProvider
        )
    }

    /// 使用 `AdapterDependencies` 从 `DestinationConfig` 构造适配器；当类型不匹配时返回 `nil`。
    public init?(config: DestinationConfig, dependencies: AdapterDependencies) {
        self.init(
            config: config,
            keychain: dependencies.keychain,
            httpTransport: dependencies.httpTransport,
            mediaHost: dependencies.mediaHost,
            dateProvider: dependencies.dateProvider
        )
    }

    /// 校验主请求 URL、模板语法、可选两步媒体上传配置以及敏感 Header Keychain 凭据完整性。
    public func validateConfiguration() throws {
        _ = try Self.validatedHTTPURL(settings.endpointURL, fieldLabel: "目标 URL")
        try Self.validateBodyTemplate(settings.bodyTemplate)

        if settings.mediaUploadStep.isEnabled {
            _ = try Self.validatedHTTPURL(
                settings.mediaUploadStep.endpointURL,
                fieldLabel: "媒体上传 URL"
            )
            let fieldName = settings.mediaUploadStep.fileFieldName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fieldName.isEmpty else {
                throw AdapterError.invalidConfiguration(reason: "媒体上传文件字段名不能为空。")
            }
            let pathSegments = Self.parsedPathSegments(settings.mediaUploadStep.responseURLPath)
            guard let pathSegments, !pathSegments.isEmpty else {
                throw AdapterError.invalidConfiguration(reason: "媒体上传响应 JSON 路径格式无效或为空。")
            }
        }

        _ = try resolveHeaders()
    }

    /// 发送一条轻量测试请求以验证接口连通性，并返回包含 HTTP 状态码与截断摘要的诊断文本。
    public func testConnection() async throws -> String {
        try validateConfiguration()
        let resolved = try resolveHeaders()
        let endpointURL = try Self.validatedHTTPURL(settings.endpointURL, fieldLabel: "目标 URL")

        let probePayload = CapturePayload(
            text: "QuickRoute Webhook Connection Test",
            images: [],
            createdAt: dateProvider.now
        )
        let renderedBody = try Self.renderBodyTemplate(
            settings.bodyTemplate,
            payload: probePayload,
            uploadedImageURLs: []
        )

        let request = Self.buildMainRequest(
            url: endpointURL,
            method: settings.method,
            headers: resolved.headers,
            bodyString: renderedBody
        )
        let response = try await executeRequest(request, secretsToRedact: resolved.secrets)
        let snippet = Self.sanitizeAndTruncate(
            String(decoding: response.body, as: UTF8.self),
            redacting: resolved.secrets,
            maxLength: Self.maxDiagnosticBodyLength
        )

        if snippet.isEmpty {
            return "HTTP \(response.statusCode)（连接成功）"
        }
        return "HTTP \(response.statusCode)：\(snippet)"
    }

    /// 将捕捉载荷发送到自定义 Webhook 出口；若开启两步上传且含图片，会先上传图片再渲染主请求。
    public func send(payload: CapturePayload) async throws -> PublishReceipt {
        guard payload.hasContent else {
            throw AdapterError.emptyPayload
        }

        try validateConfiguration()
        let resolved = try resolveHeaders()
        let endpointURL = try Self.validatedHTTPURL(settings.endpointURL, fieldLabel: "目标 URL")

        let uploadedImageURLs: [String]
        if !payload.images.isEmpty {
            if settings.mediaUploadStep.isEnabled {
                uploadedImageURLs = try await uploadImages(
                    payload.images,
                    headers: resolved.headers,
                    secretsToRedact: resolved.secrets
                )
            } else if mediaHost.isConfigured {
                uploadedImageURLs = try await uploadImagesViaMediaHost(
                    payload.images,
                    secretsToRedact: resolved.secrets
                )
            } else {
                uploadedImageURLs = []
            }
        } else {
            uploadedImageURLs = []
        }

        let renderedBody = try Self.renderBodyTemplate(
            settings.bodyTemplate,
            payload: payload,
            uploadedImageURLs: uploadedImageURLs
        )
        let request = Self.buildMainRequest(
            url: endpointURL,
            method: settings.method,
            headers: resolved.headers,
            bodyString: renderedBody
        )

        _ = try await executeRequest(request, secretsToRedact: resolved.secrets)
        return PublishReceipt(
            destinationID: id,
            status: .published(remoteURL: nil),
            finishedAt: dateProvider.now
        )
    }

    // MARK: - Template Rendering & JSON Path Extraction

    /// 使用给定的捕捉载荷与已上传图片 URL 列表渲染请求体模板。
    ///
    /// 采用单次扫描替换策略，避免正文中的字面量 `{{...}}` 被二次展开。
    public static func renderBodyTemplate(
        _ template: String,
        payload: CapturePayload,
        uploadedImageURLs: [String]
    ) throws -> String {
        let firstLine = firstNonEmptyLine(in: payload.text) ?? ""
        let variables: [String: String] = [
            "text_json": try jsonStringLiteral(payload.text),
            "text_raw": payload.text,
            "title_or_first_line_json": try jsonStringLiteral(firstLine),
            "tags_json_array": try jsonStringArrayLiteral(payload.extractedTags),
            "image_urls_json_array": try jsonStringArrayLiteral(uploadedImageURLs),
            "first_image_url_json": try uploadedImageURLs.first.map { try jsonStringLiteral($0) } ?? "null",
            "created_at_iso": iso8601UTCString(from: payload.createdAt)
        ]

        return substituteVariables(in: template, using: variables)
    }

    /// 按点分路径（如 `url`、`data.url` 或 `data.0.url`）从响应 JSON 数据中提取非空字符串值。
    public static func extractJSONString(atPath path: String, from data: Data) throws -> String {
        guard let segments = parsedPathSegments(path), !segments.isEmpty else {
            throw AdapterError.mediaUploadFailed(reason: "响应提取路径 '\(path)' 格式无效。")
        }

        let rootObject: Any
        do {
            rootObject = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw AdapterError.mediaUploadFailed(reason: "上传响应不是合法 JSON：\(error.localizedDescription)")
        }

        var current: Any = rootObject
        for segment in segments {
            if let dictionary = current as? [String: Any], let next = dictionary[segment] {
                current = next
            } else if let array = current as? [Any],
                      let index = Int(segment),
                      index >= 0,
                      index < array.count {
                current = array[index]
            } else {
                throw AdapterError.mediaUploadFailed(reason: "上传响应 JSON 中未找到路径 '\(path)'。")
            }
        }

        guard let extracted = current as? String else {
            throw AdapterError.mediaUploadFailed(reason: "路径 '\(path)' 对应的值不是字符串。")
        }
        let trimmed = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AdapterError.mediaUploadFailed(reason: "路径 '\(path)' 提取到的 URL 为空。")
        }
        return trimmed
    }

    /// 屏蔽所有敏感凭据原文并将诊断文本安全截断至指定最大字符数以内。
    public static func sanitizeAndTruncate(
        _ text: String,
        redacting secrets: [String],
        maxLength: Int = maxDiagnosticBodyLength
    ) -> String {
        var sanitized = text
        var targets: [String] = []
        for secret in secrets {
            let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            targets.append(secret)
            if trimmed.lowercased().hasPrefix("bearer ") {
                let bareToken = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                if bareToken.count >= 4 {
                    targets.append(bareToken)
                }
            }
        }

        for target in targets.sorted(by: { $0.count > $1.count }) {
            sanitized = sanitized.replacingOccurrences(of: target, with: "[REDACTED]")
        }

        let trimmed = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxLength > 0, trimmed.count > maxLength else {
            return trimmed
        }
        if maxLength <= 3 {
            return String(trimmed.prefix(maxLength))
        }
        return String(trimmed.prefix(maxLength - 3)) + "..."
    }

    // MARK: - Private Networking & Helpers

    private struct ResolvedHeaders {
        let headers: [(key: String, value: String)]
        let secrets: [String]
    }

    private func resolveHeaders() throws -> ResolvedHeaders {
        var resolved: [(key: String, value: String)] = []
        var secrets: [String] = []

        for entry in settings.headers {
            let key = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                throw AdapterError.invalidConfiguration(reason: "请求头名称不能为空。")
            }

            if entry.isSecret {
                let keychainKey = (entry.keychainKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !keychainKey.isEmpty else {
                    throw AdapterError.invalidConfiguration(reason: "敏感请求头 '\(key)' 缺少 Keychain 引用键名。")
                }

                let secretValue: String?
                do {
                    secretValue = try keychain.get(forKey: keychainKey)
                } catch {
                    throw AdapterError.fileSystemError(reason: "读取钥匙串凭据失败：\(error.localizedDescription)")
                }

                guard let secretValue, !secretValue.isEmpty else {
                    throw AdapterError.missingCredential(key: keychainKey)
                }

                resolved.append((key: key, value: secretValue))
                secrets.append(secretValue)
            } else {
                resolved.append((key: key, value: entry.value))
            }
        }

        return ResolvedHeaders(headers: resolved, secrets: secrets)
    }

    private func uploadImages(
        _ images: [AttachmentImage],
        headers: [(key: String, value: String)],
        secretsToRedact: [String]
    ) async throws -> [String] {
        let step = settings.mediaUploadStep
        let uploadURL = try Self.validatedHTTPURL(step.endpointURL, fieldLabel: "媒体上传 URL")
        let fileFieldName = step.fileFieldName.trimmingCharacters(in: .whitespacesAndNewlines)

        var uploadedURLs: [String] = []
        uploadedURLs.reserveCapacity(images.count)

        for image in images {
            let imageData: Data
            do {
                imageData = try Data(contentsOf: image.localURL)
            } catch {
                throw AdapterError.mediaUploadFailed(
                    reason: "无法读取图片文件 '\(image.localURL.lastPathComponent)'：\(error.localizedDescription)"
                )
            }

            let boundary = "QuickRouteBoundary-\(UUID().uuidString)"
            let bodyData = Self.buildMultipartBody(
                boundary: boundary,
                fileFieldName: fileFieldName,
                fileName: image.localURL.lastPathComponent.isEmpty ? "image.bin" : image.localURL.lastPathComponent,
                mimeType: image.mimeType.isEmpty ? "application/octet-stream" : image.mimeType,
                fileData: imageData,
                extraFormFields: step.extraFormFields
            )

            var request = URLRequest(url: uploadURL)
            request.httpMethod = "POST"
            for header in headers where header.key.caseInsensitiveCompare("Content-Type") != .orderedSame {
                request.setValue(header.value, forHTTPHeaderField: header.key)
            }
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData

            let response = try await executeRequest(request, secretsToRedact: secretsToRedact)
            let extractedURL = try Self.extractJSONString(atPath: step.responseURLPath, from: response.body)
            uploadedURLs.append(extractedURL)
        }

        return uploadedURLs
    }

    private func uploadImagesViaMediaHost(
        _ images: [AttachmentImage],
        secretsToRedact: [String]
    ) async throws -> [String] {
        var uploadedURLs: [String] = []
        uploadedURLs.reserveCapacity(images.count)

        for image in images {
            do {
                let remoteURL = try await mediaHost.uploadImage(at: image.localURL, mimeType: image.mimeType)
                uploadedURLs.append(remoteURL.absoluteString)
            } catch let error as AdapterError {
                throw error
            } catch {
                let reason = Self.sanitizeAndTruncate(
                    error.localizedDescription,
                    redacting: secretsToRedact,
                    maxLength: Self.maxDiagnosticBodyLength
                )
                throw AdapterError.mediaUploadFailed(reason: reason)
            }
        }

        return uploadedURLs
    }

    private func executeRequest(
        _ request: URLRequest,
        secretsToRedact: [String]
    ) async throws -> HTTPResponseData {
        let response: HTTPResponseData
        do {
            response = try await httpTransport.send(request)
        } catch let error as AdapterError {
            if case let .serverError(statusCode, bodySnippet) = error {
                let sanitized = Self.sanitizeAndTruncate(
                    bodySnippet,
                    redacting: secretsToRedact,
                    maxLength: Self.maxDiagnosticBodyLength
                )
                throw AdapterError.serverError(statusCode: statusCode, bodySnippet: sanitized)
            }
            throw error
        }

        guard (200...299).contains(response.statusCode) else {
            let rawBody = String(decoding: response.body, as: UTF8.self)
            let snippet = Self.sanitizeAndTruncate(
                rawBody,
                redacting: secretsToRedact,
                maxLength: Self.maxDiagnosticBodyLength
            )
            throw AdapterError.serverError(statusCode: response.statusCode, bodySnippet: snippet)
        }

        return response
    }

    private static func buildMainRequest(
        url: URL,
        method: CustomWebhookSettings.HTTPMethod,
        headers: [(key: String, value: String)],
        bodyString: String
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        for header in headers {
            request.setValue(header.value, forHTTPHeaderField: header.key)
        }
        if request.value(forHTTPHeaderField: "Content-Type") == nil {
            let trimmed = bodyString.trimmingCharacters(in: .whitespacesAndNewlines)
            let defaultContentType = (trimmed.hasPrefix("{") || trimmed.hasPrefix("["))
                ? "application/json; charset=utf-8"
                : "text/plain; charset=utf-8"
            request.setValue(defaultContentType, forHTTPHeaderField: "Content-Type")
        }
        request.httpBody = Data(bodyString.utf8)
        return request
    }

    private static func buildMultipartBody(
        boundary: String,
        fileFieldName: String,
        fileName: String,
        mimeType: String,
        fileData: Data,
        extraFormFields: [String: String]
    ) -> Data {
        var body = Data()

        for key in extraFormFields.keys.sorted() {
            guard let value = extraFormFields[key] else { continue }
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(escapeFormFieldParam(key))\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }

        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(
            Data(
                "Content-Disposition: form-data; name=\"\(escapeFormFieldParam(fileFieldName))\"; filename=\"\(escapeFormFieldParam(fileName))\"\r\n"
                    .utf8
            )
        )
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(fileData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    private static func escapeFormFieldParam(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
    }

    private static func validatedHTTPURL(_ rawURL: String, fieldLabel: String) throws -> URL {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty,
              let url = components.url
        else {
            throw AdapterError.invalidConfiguration(reason: "\(fieldLabel)必须为合法的 http 或 https URL。")
        }
        return url
    }

    private static func validateBodyTemplate(_ template: String) throws {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "请求体模板不能为空。")
        }

        var cursor = template.startIndex
        while cursor < template.endIndex {
            let remaining = template[cursor...]
            let nextOpen = remaining.range(of: "{{")
            let nextClose = remaining.range(of: "}}")

            if let closeRange = nextClose, nextOpen == nil || closeRange.lowerBound < nextOpen!.lowerBound {
                throw AdapterError.invalidConfiguration(reason: "请求体模板存在未配对的 '}}'。")
            }

            guard let openRange = nextOpen else {
                break
            }

            let afterOpen = template[openRange.upperBound...]
            guard let closeRange = afterOpen.range(of: "}}") else {
                throw AdapterError.invalidConfiguration(reason: "请求体模板存在未闭合的双大括号变量 '{{'。")
            }

            let inner = template[openRange.upperBound..<closeRange.lowerBound]
            if inner.contains("{{") {
                throw AdapterError.invalidConfiguration(reason: "请求体模板变量不允许嵌套或缺少闭合 '}}'。")
            }
            if inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw AdapterError.invalidConfiguration(reason: "请求体模板存在空的占位变量 '{{}}'。")
            }

            cursor = closeRange.upperBound
        }

        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let probeVariables: [String: String] = [
                "text_json": "\"sample\"",
                "text_raw": "sample",
                "title_or_first_line_json": "\"sample\"",
                "tags_json_array": "[]",
                "image_urls_json_array": "[]",
                "first_image_url_json": "null",
                "created_at_iso": "2026-01-01T00:00:00Z"
            ]
            let renderedProbe = substituteVariables(in: template, using: probeVariables)
            do {
                _ = try JSONSerialization.jsonObject(with: Data(renderedProbe.utf8), options: [.fragmentsAllowed])
            } catch {
                throw AdapterError.invalidConfiguration(reason: "请求体 JSON 模板语法无效：\(error.localizedDescription)")
            }
        }
    }

    private static func substituteVariables(in template: String, using variables: [String: String]) -> String {
        var result = ""
        result.reserveCapacity(template.count)

        var cursor = template.startIndex
        while cursor < template.endIndex {
            guard let openRange = template[cursor...].range(of: "{{") else {
                result.append(contentsOf: template[cursor...])
                break
            }

            result.append(contentsOf: template[cursor..<openRange.lowerBound])

            guard let closeRange = template[openRange.upperBound...].range(of: "}}") else {
                result.append(contentsOf: template[openRange.lowerBound...])
                break
            }

            let key = template[openRange.upperBound..<closeRange.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let replacement = variables[key] {
                result.append(replacement)
            } else {
                result.append(contentsOf: template[openRange.lowerBound..<closeRange.upperBound])
            }
            cursor = closeRange.upperBound
        }

        return result
    }

    private static func parsedPathSegments(_ rawPath: String) -> [String]? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            return nil
        }
        return parts
    }

    private static func firstNonEmptyLine(in text: String) -> String? {
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    private static func jsonStringLiteral(_ value: String) throws -> String {
        let data: Data
        do {
            data = try JSONSerialization.data(withJSONObject: [value], options: [.withoutEscapingSlashes])
        } catch {
            throw AdapterError.encodingError(reason: "JSON 字符串编码失败：\(error.localizedDescription)")
        }
        guard let arrayText = String(data: data, encoding: .utf8),
              arrayText.hasPrefix("["),
              arrayText.hasSuffix("]")
        else {
            throw AdapterError.encodingError(reason: "JSON 字符串编码格式异常。")
        }
        return String(arrayText.dropFirst().dropLast())
    }

    private static func jsonStringArrayLiteral(_ values: [String]) throws -> String {
        let data: Data
        do {
            data = try JSONSerialization.data(withJSONObject: values, options: [.withoutEscapingSlashes])
        } catch {
            throw AdapterError.encodingError(reason: "JSON 字符串数组编码失败：\(error.localizedDescription)")
        }
        guard let arrayText = String(data: data, encoding: .utf8) else {
            throw AdapterError.encodingError(reason: "JSON 字符串数组 UTF-8 解码失败。")
        }
        return arrayText
    }

    private static func iso8601UTCString(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
