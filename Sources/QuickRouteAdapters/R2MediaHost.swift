import CryptoKit
import Foundation
import QuickRouteCore

/// Cloudflare R2（S3 兼容 AWS Signature Version 4）外部图床实现。
///
/// 使用纯原生 `Foundation` + `CryptoKit` 完成 `AWS4-HMAC-SHA256` 签名与 `PUT` 对象上传，
/// Access Key ID 与 Secret Access Key 严格通过 `KeychainStoring` 读取，并在所有错误摘要中自动脱敏。
public struct R2MediaHost: MediaHosting, Sendable {
    private static let maxSnippetLength = 500
    private static let redactedPlaceholder = "[REDACTED]"
    private static let serviceName = "s3"

    private struct ResolvedConfiguration: Sendable {
        let endpointURL: URL
        let bucketName: String
        let publicBaseURL: URL
        let keyPrefix: String
        let region: String
        let accessKeyID: String
        let secretAccessKey: String
    }

    /// 图床配置快照。
    public let settings: MediaHostingSettings

    private let keychain: any KeychainStoring
    private let httpTransport: any HTTPTransport
    private let dateProvider: any DateProviding
    private let objectKeyGenerator: @Sendable (String, Date, URL) -> String

    /// 创建一个 Cloudflare R2 图床上传实例。
    /// - Parameters:
    ///   - settings: R2 图床持久化配置。
    ///   - keychain: Keychain 凭据存取服务。
    ///   - httpTransport: HTTP 请求传输抽象。
    ///   - dateProvider: 确定性时间提供者。
    ///   - objectKeyGenerator: 对象键生成器（默认按 UTC 日期分层与 UUID 生成）。
    public init(
        settings: MediaHostingSettings,
        keychain: any KeychainStoring,
        httpTransport: any HTTPTransport,
        dateProvider: any DateProviding = SystemDateProvider(),
        objectKeyGenerator: @escaping @Sendable (String, Date, URL) -> String = {
            R2MediaHost.defaultObjectKey(prefix: $0, now: $1, fileURL: $2)
        }
    ) {
        self.settings = settings
        self.keychain = keychain
        self.httpTransport = httpTransport
        self.dateProvider = dateProvider
        self.objectKeyGenerator = objectKeyGenerator
    }

    /// 当前 R2 图床是否已启用、配置合法且 Keychain 凭据齐全。
    public var isConfigured: Bool {
        (try? resolveConfiguration()) != nil
    }

    /// 校验 R2 配置参数与 Keychain 凭据完整性；缺失或非法时抛出明确 `AdapterError`。
    public func validateConfiguration() throws {
        _ = try resolveConfiguration()
    }

    /// 执行轻量上传探针测试并尝试清理探针对象，验证 R2 写通路与配置可用性。
    public func testConnection() async throws -> String {
        let resolved = try resolveConfiguration()
        let probeFileName = ".quickroute-probe-\(UUID().uuidString.lowercased()).txt"
        let prefix = Self.normalizedPrefix(resolved.keyPrefix)
        let probeKey = prefix.isEmpty ? probeFileName : "\(prefix)/\(probeFileName)"
        let probeBody = Data("QuickRoute R2 connection probe".utf8)

        let putSigned = try Self.buildSignedRequest(
            method: "PUT",
            endpointURL: resolved.endpointURL,
            bucketName: resolved.bucketName,
            objectKey: probeKey,
            region: resolved.region,
            accessKeyID: resolved.accessKeyID,
            secretAccessKey: resolved.secretAccessKey,
            contentType: "text/plain; charset=utf-8",
            bodyData: probeBody,
            timestamp: dateProvider.now
        )

        let response = try await executeRequest(putSigned.request, secretsToRedact: putSigned.secrets)
        try validateResponse(response, actionLabel: "R2 测试上传", secretsToRedact: putSigned.secrets)

        // 尽力清理探针对象；若 Token 为仅写权限导致 DELETE 被拒，不影响测试结果。
        if let deleteSigned = try? Self.buildSignedRequest(
            method: "DELETE",
            endpointURL: resolved.endpointURL,
            bucketName: resolved.bucketName,
            objectKey: probeKey,
            region: resolved.region,
            accessKeyID: resolved.accessKeyID,
            secretAccessKey: resolved.secretAccessKey,
            contentType: nil,
            bodyData: Data(),
            timestamp: dateProvider.now
        ) {
            _ = try? await httpTransport.send(deleteSigned.request)
        }

        let publicHost = resolved.publicBaseURL.host ?? resolved.publicBaseURL.absoluteString
        return "Cloudflare R2 连接与上传测试成功（Bucket：\(resolved.bucketName)，公开域名：\(publicHost)）。"
    }

    /// 上传本地图片文件到 Cloudflare R2，并返回对应的公开 HTTPS 访问 URL。
    public func uploadImage(at fileURL: URL, mimeType: String) async throws -> URL {
        let resolved = try resolveConfiguration()

        let fileData: Data
        do {
            fileData = try Data(contentsOf: fileURL)
        } catch {
            throw AdapterError.mediaUploadFailed(
                reason: "无法读取图片文件 '\(fileURL.lastPathComponent)'：\(error.localizedDescription)"
            )
        }

        let rawKey = objectKeyGenerator(resolved.keyPrefix, dateProvider.now, fileURL)
        let objectKey = Self.normalizedObjectKey(rawKey)
        guard !objectKey.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "生成的 R2 对象路径不能为空。")
        }

        let resolvedMimeType = mimeType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "application/octet-stream"
            : mimeType.trimmingCharacters(in: .whitespacesAndNewlines)

        let signed = try Self.buildSignedRequest(
            method: "PUT",
            endpointURL: resolved.endpointURL,
            bucketName: resolved.bucketName,
            objectKey: objectKey,
            region: resolved.region,
            accessKeyID: resolved.accessKeyID,
            secretAccessKey: resolved.secretAccessKey,
            contentType: resolvedMimeType,
            bodyData: fileData,
            timestamp: dateProvider.now
        )

        let response = try await executeRequest(signed.request, secretsToRedact: signed.secrets)
        try validateResponse(response, actionLabel: "R2 图片上传", secretsToRedact: signed.secrets)

        return try Self.buildPublicURL(publicBaseURL: resolved.publicBaseURL, objectKey: objectKey)
    }

    // MARK: - Default Key Generator

    /// 默认 R2 对象键生成策略：`<normalizedPrefix>/yyyy/MM/dd/<uuid>.<ext>`。
    public static func defaultObjectKey(prefix: String, now: Date, fileURL: URL) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
        let parts = calendar.dateComponents(in: utc, from: now)
        let datePath = String(
            format: "%04d/%02d/%02d",
            parts.year ?? 1970,
            parts.month ?? 1,
            parts.day ?? 1
        )

        let ext = fileURL.pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let safeExt = ext.range(of: "^[a-z0-9]{2,5}$", options: .regularExpression) != nil ? ext : "png"
        let fileName = "\(UUID().uuidString.lowercased()).\(safeExt)"

        let cleanPrefix = normalizedPrefix(prefix)
        if cleanPrefix.isEmpty {
            return "\(datePath)/\(fileName)"
        }
        return "\(cleanPrefix)/\(datePath)/\(fileName)"
    }

    // MARK: - Configuration Resolution

    private func resolveConfiguration() throws -> ResolvedConfiguration {
        guard settings.isEnabled else {
            throw AdapterError.invalidConfiguration(reason: "Cloudflare R2 图床未启用。")
        }

        let endpointURL = try Self.validatedHTTPSURL(settings.endpointURL, fieldLabel: "R2 Endpoint URL")

        let bucketName = settings.bucketName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !bucketName.isEmpty, !bucketName.contains("/") else {
            throw AdapterError.invalidConfiguration(reason: "R2 Bucket 名称不能为空且不能包含 '/'。")
        }

        let publicBaseURL = try Self.validatedHTTPSURL(settings.publicBaseURL, fieldLabel: "公开访问域名（Public URL）")

        let region = settings.region.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !region.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "R2 Region 不能为空（默认填 auto）。")
        }

        let accessKeyKey = settings.accessKeyIDKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accessKeyKey.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "R2 Access Key ID Keychain 键名不能为空。")
        }
        let secretKeyKey = settings.secretAccessKeyKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secretKeyKey.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "R2 Secret Access Key Keychain 键名不能为空。")
        }

        let accessKeyID = try keychain.get(forKey: accessKeyKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !accessKeyID.isEmpty else {
            throw AdapterError.missingCredential(key: accessKeyKey)
        }

        let secretAccessKey = try keychain.get(forKey: secretKeyKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !secretAccessKey.isEmpty else {
            throw AdapterError.missingCredential(key: secretKeyKey)
        }

        return ResolvedConfiguration(
            endpointURL: endpointURL,
            bucketName: bucketName,
            publicBaseURL: publicBaseURL,
            keyPrefix: settings.keyPrefix,
            region: region,
            accessKeyID: accessKeyID,
            secretAccessKey: secretAccessKey
        )
    }

    private static func validatedHTTPSURL(_ rawURL: String, fieldLabel: String) throws -> URL {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "https",
              let host = components.host,
              !host.isEmpty,
              let url = components.url
        else {
            throw AdapterError.invalidConfiguration(reason: "\(fieldLabel) 必须为合法的 https:// URL。")
        }
        return url
    }

    // MARK: - AWS SigV4 Signing

    private struct SignedRequest {
        let request: URLRequest
        let secrets: [String]
    }

    private static func buildSignedRequest(
        method: String,
        endpointURL: URL,
        bucketName: String,
        objectKey: String,
        region: String,
        accessKeyID: String,
        secretAccessKey: String,
        contentType: String?,
        bodyData: Data,
        timestamp: Date
    ) throws -> SignedRequest {
        guard var components = URLComponents(url: endpointURL, resolvingAgainstBaseURL: false),
              let host = components.host,
              !host.isEmpty
        else {
            throw AdapterError.invalidConfiguration(reason: "R2 Endpoint URL 缺少有效主机名。")
        }

        let endpointBasePath = normalizedObjectKey(components.path)
        let fullPathSegments = [endpointBasePath, bucketName, objectKey]
            .filter { !$0.isEmpty }
            .joined(separator: "/")
        let canonicalURI = "/" + awsURIEncode(fullPathSegments, encodeSlash: false)

        components.percentEncodedPath = canonicalURI
        components.percentEncodedQuery = nil
        guard let targetURL = components.url else {
            throw AdapterError.encodingError(reason: "无法构造 R2 目标请求 URL。")
        }

        let hostHeader: String = if let port = components.port {
            "\(host):\(port)"
        } else {
            host
        }

        let (amzDate, dateStamp) = formatSigV4Dates(timestamp)
        let payloadHash = sha256Hex(bodyData)

        var headerPairs: [(key: String, value: String)] = [
            ("host", hostHeader),
            ("x-amz-content-sha256", payloadHash),
            ("x-amz-date", amzDate)
        ]
        if let contentType, !contentType.isEmpty {
            headerPairs.append(("content-type", contentType))
        }
        headerPairs.sort { $0.key < $1.key }

        let canonicalHeaders = headerPairs.map { "\($0.key):\($0.value)\n" }.joined()
        let signedHeaders = headerPairs.map(\.key).joined(separator: ";")

        let canonicalRequest = [
            method,
            canonicalURI,
            "",
            canonicalHeaders + "\n" + signedHeaders,
            payloadHash
        ].joined(separator: "\n")

        let scope = "\(dateStamp)/\(region)/\(serviceName)/aws4_request"
        let canonicalRequestHash = sha256Hex(Data(canonicalRequest.utf8))
        let stringToSign = "AWS4-HMAC-SHA256\n\(amzDate)\n\(scope)\n\(canonicalRequestHash)"

        let kDate = hmacSHA256(key: Data(("AWS4" + secretAccessKey).utf8), data: Data(dateStamp.utf8))
        let kRegion = hmacSHA256(key: kDate, data: Data(region.utf8))
        let kService = hmacSHA256(key: kRegion, data: Data(serviceName.utf8))
        let kSigning = hmacSHA256(key: kService, data: Data("aws4_request".utf8))
        let signature = hexString(hmacSHA256(key: kSigning, data: Data(stringToSign.utf8)))

        let authorization =
            "AWS4-HMAC-SHA256 Credential=\(accessKeyID)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)"

        var request = URLRequest(url: targetURL)
        request.httpMethod = method
        request.setValue(hostHeader, forHTTPHeaderField: "Host")
        request.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
        request.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
        if let contentType, !contentType.isEmpty {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        if !bodyData.isEmpty {
            request.httpBody = bodyData
        }

        return SignedRequest(
            request: request,
            secrets: [accessKeyID, secretAccessKey, signature, authorization]
        )
    }

    private static func buildPublicURL(publicBaseURL: URL, objectKey: String) throws -> URL {
        guard var components = URLComponents(url: publicBaseURL, resolvingAgainstBaseURL: false) else {
            throw AdapterError.invalidConfiguration(reason: "公开访问域名格式无效。")
        }

        let basePath = normalizedObjectKey(components.path)
        let combined = [basePath, objectKey]
            .filter { !$0.isEmpty }
            .joined(separator: "/")
        components.percentEncodedPath = "/" + awsURIEncode(combined, encodeSlash: false)
        guard let url = components.url else {
            throw AdapterError.encodingError(reason: "无法构造图片公开访问 URL。")
        }
        return url
    }

    private static func normalizedPrefix(_ raw: String) -> String {
        normalizedObjectKey(raw)
    }

    private static func normalizedObjectKey(_ raw: String) -> String {
        raw.split(separator: "/")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "/")
    }

    private static func formatSigV4Dates(_ date: Date) -> (amzDate: String, dateStamp: String) {
        let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
        let amzFormatter = DateFormatter()
        amzFormatter.locale = Locale(identifier: "en_US_POSIX")
        amzFormatter.timeZone = utc
        amzFormatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"

        let stampFormatter = DateFormatter()
        stampFormatter.locale = Locale(identifier: "en_US_POSIX")
        stampFormatter.timeZone = utc
        stampFormatter.dateFormat = "yyyyMMdd"

        return (amzFormatter.string(from: date), stampFormatter.string(from: date))
    }

    private static func awsURIEncode(_ value: String, encodeSlash: Bool) -> String {
        var result = ""
        result.reserveCapacity(value.count)
        for byte in value.utf8 {
            let isUnreserved = (byte >= 0x41 && byte <= 0x5A) // A-Z
                || (byte >= 0x61 && byte <= 0x7A)             // a-z
                || (byte >= 0x30 && byte <= 0x39)             // 0-9
                || byte == 0x2D                               // -
                || byte == 0x5F                               // _
                || byte == 0x2E                               // .
                || byte == 0x7E                               // ~
            if isUnreserved || (!encodeSlash && byte == 0x2F) {
                result.append(Character(UnicodeScalar(byte)))
            } else {
                result.append(String(format: "%%%02X", byte))
            }
        }
        return result
    }

    private static func sha256Hex(_ data: Data) -> String {
        hexString(Data(SHA256.hash(data: data)))
    }

    private static func hmacSHA256(key: Data, data: Data) -> Data {
        let symmetricKey = SymmetricKey(data: key)
        let code = HMAC<SHA256>.authenticationCode(for: data, using: symmetricKey)
        return Data(code)
    }

    private static func hexString(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Networking & Redacted Error Mapping

    private func executeRequest(
        _ request: URLRequest,
        secretsToRedact: [String]
    ) async throws -> HTTPResponseData {
        do {
            return try await httpTransport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AdapterError {
            throw Self.sanitizeAdapterError(error, secretsToRedact: secretsToRedact)
        } catch let urlError as URLError {
            if urlError.code == .timedOut {
                throw AdapterError.networkTimeout
            }
            if urlError.code == .cancelled {
                throw CancellationError()
            }
            throw AdapterError.mediaUploadFailed(
                reason: Self.sanitize(
                    "网络请求失败（URLError \(urlError.code.rawValue)）：\(urlError.localizedDescription)",
                    secretsToRedact: secretsToRedact
                )
            )
        } catch {
            throw AdapterError.mediaUploadFailed(
                reason: Self.sanitize(error.localizedDescription, secretsToRedact: secretsToRedact)
            )
        }
    }

    private func validateResponse(
        _ response: HTTPResponseData,
        actionLabel: String,
        secretsToRedact: [String]
    ) throws {
        guard !(200...299).contains(response.statusCode) else {
            return
        }

        let detail = Self.extractErrorDetail(from: response.body, secretsToRedact: secretsToRedact)

        if response.statusCode == 401 || response.statusCode == 403 {
            let message = detail.isEmpty
                ? "\(actionLabel)鉴权失败（HTTP \(response.statusCode)），请检查 R2 Access Key / Secret Key 与权限。"
                : detail
            throw AdapterError.unauthorized(message: message)
        }

        if response.statusCode == 429 {
            let retryAfter = Self.parseRetryAfterSeconds(from: response.headers)
            let message = detail.isEmpty ? "\(actionLabel)触发速率限制。" : detail
            throw AdapterError.rateLimited(retryAfterSeconds: retryAfter, message: message)
        }

        let reason = detail.isEmpty
            ? "\(actionLabel)失败（HTTP \(response.statusCode)）。"
            : "\(actionLabel)失败（HTTP \(response.statusCode)）：\(detail)"
        throw AdapterError.mediaUploadFailed(reason: reason)
    }

    private static func extractErrorDetail(from data: Data, secretsToRedact: [String]) -> String {
        guard !data.isEmpty else { return "" }
        let raw = String(decoding: data.prefix(8192), as: UTF8.self)

        let code = extractXMLTag("Code", in: raw)
        let message = extractXMLTag("Message", in: raw)
        if let code, let message {
            return sanitize("\(code): \(message)", secretsToRedact: secretsToRedact)
        }
        if let code {
            return sanitize(code, secretsToRedact: secretsToRedact)
        }
        if let message {
            return sanitize(message, secretsToRedact: secretsToRedact)
        }

        return sanitize(raw, secretsToRedact: secretsToRedact)
    }

    private static func extractXMLTag(_ tag: String, in xml: String) -> String? {
        let openTag = "<\(tag)>"
        let closeTag = "</\(tag)>"
        guard let start = xml.range(of: openTag)?.upperBound,
              let end = xml[start...].range(of: closeTag)?.lowerBound
        else {
            return nil
        }
        let value = xml[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func parseRetryAfterSeconds(from headers: [String: String]) -> Int? {
        guard let rawValue = headers.first(where: {
            $0.key.caseInsensitiveCompare("Retry-After") == .orderedSame
        })?.value else {
            return nil
        }
        return Int(rawValue.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func sanitize(_ text: String, secretsToRedact: [String]) -> String {
        var sanitized = text

        for secret in secretsToRedact.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .filter({ !$0.isEmpty })
            .sorted(by: { $0.count > $1.count }) {
            sanitized = sanitized.replacingOccurrences(of: secret, with: redactedPlaceholder)
        }

        let patterns = [
            #"Credential=[^/\s,]+"#,
            #"Signature=[0-9a-fA-F]{16,}"#,
            #"(?i)AWS4-HMAC-SHA256[^\r\n]*"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(sanitized.startIndex..<sanitized.endIndex, in: sanitized)
                let replacement = pattern.hasPrefix("Credential=")
                    ? "Credential=\(redactedPlaceholder)"
                    : (pattern.hasPrefix("Signature=") ? "Signature=\(redactedPlaceholder)" : redactedPlaceholder)
                sanitized = regex.stringByReplacingMatches(in: sanitized, range: range, withTemplate: replacement)
            }
        }

        let trimmed = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxSnippetLength else {
            return trimmed
        }
        return String(trimmed.prefix(maxSnippetLength - 3)) + "..."
    }

    private static func sanitizeAdapterError(_ error: AdapterError, secretsToRedact: [String]) -> AdapterError {
        switch error {
        case let .serverError(statusCode, bodySnippet):
            return .serverError(
                statusCode: statusCode,
                bodySnippet: sanitize(bodySnippet, secretsToRedact: secretsToRedact)
            )
        case let .unauthorized(message):
            return .unauthorized(message: sanitize(message, secretsToRedact: secretsToRedact))
        case let .rateLimited(retryAfterSeconds, message):
            return .rateLimited(
                retryAfterSeconds: retryAfterSeconds,
                message: sanitize(message, secretsToRedact: secretsToRedact)
            )
        case let .mediaUploadFailed(reason):
            return .mediaUploadFailed(reason: sanitize(reason, secretsToRedact: secretsToRedact))
        default:
            return error
        }
    }
}
