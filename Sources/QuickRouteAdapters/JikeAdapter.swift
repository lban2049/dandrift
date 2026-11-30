import Foundation
import QuickRouteCore

/// 即刻网页会话 Token 清洗与解析工具（兼容前端 `localStorage` JSON 序列化双引号字符串）。
public enum JikeWebSessionTokenParser: Sendable {
    /// 清理从 `localStorage`、Cookie 或手动输入中读取的即刻 Token，去除首尾空白、外层双引号与无效占位字面量。
    public static func cleanToken(_ rawValue: String?) -> String? {
        guard var current = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !current.isEmpty else {
            return nil
        }

        if current.count >= 2, current.hasPrefix("\""), current.hasSuffix("\"") {
            if let data = current.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(String.self, from: data) {
                current = decoded
            } else {
                current = String(current.dropFirst().dropLast())
            }
        }

        current = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !current.isEmpty else {
            return nil
        }

        let lowered = current.lowercased()
        if lowered == "null" || lowered == "undefined" {
            return nil
        }
        return current
    }
}

/// 即刻网页会话 `401` 并发刷新防重入协调器。
///
/// 当多个并发请求同时收到 `401 Unauthorized` 时合并为单次刷新（Single-Flight），
/// 并在 Keychain 已被先前刷新更新时直接复用新 Token，确保最多仅发起一次 `app_auth_tokens.refresh` 请求。
public actor JikeTokenRefreshCoordinator {
    private var inFlightTask: Task<String, Error>?

    /// 创建一个即刻 Token 刷新协调器。
    public init() {}

    /// 刷新失效的即刻 Access Token 并回写 Keychain；并发调用会自动合并为单次请求。
    public func refreshAccessToken(
        failedToken: String,
        keychain: any KeychainStoring,
        httpTransport: any HTTPTransport,
        accessTokenKeychainKey: String = JikeDestinationSettings.defaultAccessTokenKeychainKey,
        refreshTokenKeychainKey: String = JikeDestinationSettings.defaultRefreshTokenKeychainKey
    ) async throws -> String {
        if let inFlightTask {
            return try await inFlightTask.value
        }

        if let rawCurrent = try keychain.get(forKey: accessTokenKeychainKey),
           let currentToken = JikeWebSessionTokenParser.cleanToken(rawCurrent),
           currentToken != failedToken {
            return currentToken
        }

        let task = Task<String, Error> {
            try await Self.performRefresh(
                failedToken: failedToken,
                keychain: keychain,
                httpTransport: httpTransport,
                accessTokenKeychainKey: accessTokenKeychainKey,
                refreshTokenKeychainKey: refreshTokenKeychainKey
            )
        }
        self.inFlightTask = task

        do {
            let newToken = try await task.value
            self.inFlightTask = nil
            return newToken
        } catch {
            self.inFlightTask = nil
            throw error
        }
    }

    private static func performRefresh(
        failedToken: String,
        keychain: any KeychainStoring,
        httpTransport: any HTTPTransport,
        accessTokenKeychainKey: String,
        refreshTokenKeychainKey: String
    ) async throws -> String {
        let rawRefresh = try keychain.get(forKey: refreshTokenKeychainKey)
        guard let refreshToken = JikeWebSessionTokenParser.cleanToken(rawRefresh) else {
            throw AdapterError.unauthorized(message: "即刻登录态已过期且缺少 Refresh Token，请重新扫码登录即刻。")
        }

        let secrets = [failedToken, refreshToken]
        var request = URLRequest(url: JikeAdapter.refreshTokenURL)
        request.httpMethod = "POST"
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "accept")
        request.setValue("web", forHTTPHeaderField: "platform")
        request.setValue(refreshToken, forHTTPHeaderField: "x-jike-refresh-token")

        let response: HTTPResponseData
        do {
            response = try await JikeHTTPHelpers.send(request, via: httpTransport, secretsToRedact: secrets)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AdapterError {
            throw mapRefreshFailure(error, secretsToRedact: secrets)
        } catch {
            let reason = JikeHTTPHelpers.sanitize(error.localizedDescription, secretsToRedact: secrets)
            throw AdapterError.unauthorized(message: reason.isEmpty ? "即刻刷新登录态失败。" : reason)
        }

        guard (200...299).contains(response.statusCode) else {
            let detail = JikeHTTPHelpers.extractErrorDetail(from: response.body, secretsToRedact: secrets)
            let message = detail.isEmpty
                ? "即刻刷新登录态失败（HTTP \(response.statusCode)），请重新扫码登录。"
                : detail
            throw AdapterError.unauthorized(message: message)
        }

        let jsonObject = (try? JSONSerialization.jsonObject(with: response.body) as? [String: Any]) ?? [:]
        let newAccessToken = extractToken(
            headers: response.headers,
            json: jsonObject,
            headerName: "x-jike-access-token",
            bodyKeys: ["x-jike-access-token", "accessToken"]
        )
        let newRefreshToken = extractToken(
            headers: response.headers,
            json: jsonObject,
            headerName: "x-jike-refresh-token",
            bodyKeys: ["x-jike-refresh-token", "refreshToken"]
        )

        guard let newAccessToken else {
            throw AdapterError.unauthorized(message: "即刻刷新登录态未返回有效 Access Token，请重新扫码登录。")
        }

        do {
            try keychain.set(newAccessToken, forKey: accessTokenKeychainKey)
            if let newRefreshToken {
                try keychain.set(newRefreshToken, forKey: refreshTokenKeychainKey)
            }
        } catch {
            throw AdapterError.fileSystemError(reason: "写入即刻 Keychain 凭据失败：\(error.localizedDescription)")
        }

        return newAccessToken
    }

    private static func extractToken(
        headers: [String: String],
        json: [String: Any],
        headerName: String,
        bodyKeys: [String]
    ) -> String? {
        if let headerValue = headers.first(where: { $0.key.caseInsensitiveCompare(headerName) == .orderedSame })?.value,
           let cleaned = JikeWebSessionTokenParser.cleanToken(headerValue) {
            return cleaned
        }

        for key in bodyKeys {
            if let value = json[key] as? String,
               let cleaned = JikeWebSessionTokenParser.cleanToken(value) {
                return cleaned
            }
        }

        if let nestedData = json["data"] as? [String: Any] {
            for key in bodyKeys {
                if let value = nestedData[key] as? String,
                   let cleaned = JikeWebSessionTokenParser.cleanToken(value) {
                    return cleaned
                }
            }
        }
        return nil
    }

    private static func mapRefreshFailure(_ error: AdapterError, secretsToRedact: [String]) -> AdapterError {
        switch error {
        case let .unauthorized(message):
            return .unauthorized(message: JikeHTTPHelpers.sanitize(message, secretsToRedact: secretsToRedact))
        case let .serverError(statusCode, bodySnippet):
            let detail = JikeHTTPHelpers.sanitize(bodySnippet, secretsToRedact: secretsToRedact)
            return .unauthorized(
                message: detail.isEmpty ? "即刻刷新登录态失败（HTTP \(statusCode)），请重新扫码登录。" : detail
            )
        case .networkTimeout:
            return .unauthorized(message: "即刻刷新登录态请求超时，请稍后重试或重新扫码登录。")
        default:
            let detail = JikeHTTPHelpers.sanitize(error.localizedDescription, secretsToRedact: secretsToRedact)
            return .unauthorized(message: detail)
        }
    }
}

/// 即刻平台分发适配器，支持网页会话扫码直发（默认）与半自动剪贴板兜底双模式。
public struct JikeAdapter: DestinationAdapter, Sendable {
    /// 即刻网页版入口地址。
    public static let webURL = URL(string: "https://web.okjike.com")!

    /// 即刻发布原创动态接口。
    public static let createOriginalPostURL = URL(string: "https://api.ruguoapp.com/1.0/originalPosts/create")!

    /// 即刻推荐圈子列表接口。
    public static let listDraftSuggestionsURL = URL(string: "https://api.ruguoapp.com/1.0/originalPosts/listDraftSuggestions")!

    /// 即刻七牛图片上传凭证获取接口。
    public static let uploadTokenURL = URL(string: "https://upload.ruguoapp.com/token?bucket=jike&uploadType=PIC")!

    /// 七牛华东/通用表单直传端点。
    public static let qiniuUploadURL = URL(string: "https://upload.qiniup.com/")!

    /// 即刻登录态刷新接口。
    public static let refreshTokenURL = URL(string: "https://api.ruguoapp.com/app_auth_tokens.refresh")!

    /// 对应 `DestinationConfig` 实例。
    public let config: DestinationConfig

    private let keychain: any KeychainStoring
    private let httpTransport: any HTTPTransport
    private let clipboard: any ClipboardServicing
    private let workspace: any WorkspaceOpening
    private let dateProvider: any DateProviding
    private let tokenRefreshCoordinator: JikeTokenRefreshCoordinator

    /// 对应 `DestinationConfig` 实例的唯一标识。
    public var id: UUID {
        config.id
    }

    /// 出口类型（固定为 `.jike`）。
    public var kind: DestinationKind {
        .jike
    }

    /// 用户可见出口名称。
    public var displayName: String {
        config.name
    }

    /// 是否属于公域社交出口。
    public var isPublicChannel: Bool {
        config.isPublicChannel
    }

    /// 当配置为合法 `.jike` 出口时支持图片附件（直发模式经七牛多图上传，兜底模式经剪贴板移交首图）。
    public var supportsImages: Bool {
        (try? resolveSettings()) != nil
    }

    /// 创建一个即刻出口适配器实例。
    /// - Parameters:
    ///   - config: 目标出口配置（`kind` 需为 `.jike`）。
    ///   - keychain: Keychain 凭据存储服务。
    ///   - httpTransport: HTTP 网络传输层。
    ///   - clipboard: 剪贴板读写服务。
    ///   - workspace: 外部 URL / 默认浏览器打开服务。
    ///   - dateProvider: 时间提供者，默认注入 `SystemDateProvider`。
    ///   - tokenRefreshCoordinator: 并发 `401` Refresh Token 协调器。
    public init(
        config: DestinationConfig,
        keychain: any KeychainStoring,
        httpTransport: any HTTPTransport,
        clipboard: any ClipboardServicing,
        workspace: any WorkspaceOpening,
        dateProvider: any DateProviding = SystemDateProvider(),
        tokenRefreshCoordinator: JikeTokenRefreshCoordinator = JikeTokenRefreshCoordinator()
    ) {
        self.config = config
        self.keychain = keychain
        self.httpTransport = httpTransport
        self.clipboard = clipboard
        self.workspace = workspace
        self.dateProvider = dateProvider
        self.tokenRefreshCoordinator = tokenRefreshCoordinator
    }

    /// 校验即刻出口配置类型与当前模式所需凭据完整性。
    public func validateConfiguration() throws {
        let settings = try resolveSettings()
        switch settings.mode {
        case .webSessionDirect:
            _ = try loadRequiredAccessToken(settings: settings)
        case .clipboardHandoff:
            break
        }
    }

    /// 执行配置与会话可用性检查（直发模式调用推荐圈子接口校验 Token；兜底模式不写入剪贴板或打开浏览器）。
    public func testConnection() async throws -> String {
        let settings = try resolveSettings()
        switch settings.mode {
        case .webSessionDirect:
            let topics = try await fetchDraftSuggestions(content: "Dandrift 连接测试", limit: 1)
            if topics.isEmpty {
                return "即刻网页会话连接正常（Token 有效）。"
            }
            return "即刻网页会话连接正常（可用推荐圈子 \(topics.count) 个）。"
        case .clipboardHandoff:
            if settings.autoOpenBrowser {
                return "即刻半自动出口配置有效，发送时将写入剪贴板并打开 \(Self.webURL.absoluteString)。"
            }
            return "即刻半自动出口配置有效，发送时仅写入剪贴板（已关闭自动打开浏览器）。"
        }
    }

    /// 根据当前配置的发送模式，直发动态到即刻或写入剪贴板并打开即刻网页版。
    public func send(payload: CapturePayload) async throws -> PublishReceipt {
        guard payload.hasContent else {
            throw AdapterError.emptyPayload
        }

        let settings = try resolveSettings()
        switch settings.mode {
        case .webSessionDirect:
            return try await sendViaWebSessionDirect(payload: payload, settings: settings)
        case .clipboardHandoff:
            return try sendViaClipboardHandoff(payload: payload, settings: settings)
        }
    }

    /// 拉取即刻推荐圈子列表（支持 `401` 自动无感刷新 Token，自动过滤 `enableForUserPost == false`）。
    public func fetchDraftSuggestions(
        content: String,
        localTimezone: String = TimeZone.current.identifier,
        limit: Int = 5
    ) async throws -> [JikeTopicOption] {
        let settings = try resolveSettings()
        guard settings.mode == .webSessionDirect else {
            return []
        }

        let bodyPayload: [String: Any] = [
            "content": content,
            "localTimezone": localTimezone,
            "pictures": [Any](),
            "limit": max(1, limit)
        ]
        let bodyData: Data
        do {
            bodyData = try JSONSerialization.data(withJSONObject: bodyPayload, options: [])
        } catch {
            throw AdapterError.encodingError(reason: "即刻推荐圈子请求 JSON 编码失败：\(error.localizedDescription)")
        }

        let (response, accessToken) = try await performAuthenticatedRequest(settings: settings) { token in
            var request = URLRequest(url: Self.listDraftSuggestionsURL)
            request.httpMethod = "POST"
            Self.applyCommonAPIHeaders(to: &request, accessToken: token, includeJSONContentType: true)
            request.httpBody = bodyData
            return request
        }

        try Self.validateAPIResponse(
            response,
            context: "拉取即刻推荐圈子",
            secretsToRedact: allKnownSecrets(extra: [accessToken], settings: settings)
        )

        return try parseDraftSuggestionTopics(from: response.body, secretsToRedact: [accessToken])
    }

    // MARK: - Mode A: Web Session Direct Publish

    private func sendViaWebSessionDirect(
        payload: CapturePayload,
        settings: JikeDestinationSettings
    ) async throws -> PublishReceipt {
        var currentAccessToken = try loadRequiredAccessToken(settings: settings)

        var pictureKeys: [String] = []
        if !payload.images.isEmpty {
            let (uptoken, refreshedAccessToken) = try await fetchUploadToken(settings: settings)
            currentAccessToken = refreshedAccessToken
            pictureKeys.reserveCapacity(payload.images.count)

            for image in payload.images {
                let key = try await uploadImageToQiniu(
                    image,
                    uptoken: uptoken,
                    extraSecretsToRedact: allKnownSecrets(extra: [currentAccessToken, uptoken], settings: settings)
                )
                pictureKeys.append(key)
            }
        }

        let postID = try await createOriginalPost(
            content: payload.text,
            pictureKeys: pictureKeys,
            topicID: payload.jikeTopicID,
            settings: settings,
            extraSecretsToRedact: [currentAccessToken]
        )

        let remoteURL = URL(string: "https://web.okjike.com/originalPost/\(postID)")
        return PublishReceipt(
            destinationID: id,
            status: .published(remoteURL: remoteURL),
            finishedAt: dateProvider.now
        )
    }

    private func fetchUploadToken(
        settings: JikeDestinationSettings
    ) async throws -> (uptoken: String, accessToken: String) {
        let (response, accessToken) = try await performAuthenticatedRequest(settings: settings) { token in
            var request = URLRequest(url: Self.uploadTokenURL)
            request.httpMethod = "GET"
            Self.applyCommonAPIHeaders(to: &request, accessToken: token, includeJSONContentType: false)
            return request
        }

        let secrets = allKnownSecrets(extra: [accessToken], settings: settings)
        if !(200...299).contains(response.statusCode) {
            if response.statusCode == 401 || response.statusCode == 403 {
                let detail = JikeHTTPHelpers.extractErrorDetail(from: response.body, secretsToRedact: secrets)
                throw AdapterError.unauthorized(message: detail.isEmpty ? "即刻图片上传鉴权失败，请重新扫码登录。" : detail)
            }
            if response.statusCode == 429 {
                let retryAfter = Self.parseRetryAfterSeconds(from: response.headers)
                let detail = JikeHTTPHelpers.extractErrorDetail(from: response.body, secretsToRedact: secrets)
                throw AdapterError.rateLimited(
                    retryAfterSeconds: retryAfter,
                    message: detail.isEmpty ? "即刻请求过于频繁，请稍后重试。" : detail
                )
            }
            let detail = JikeHTTPHelpers.extractErrorDetail(from: response.body, secretsToRedact: secrets)
            throw AdapterError.mediaUploadFailed(
                reason: detail.isEmpty ? "获取即刻图片上传凭证失败（HTTP \(response.statusCode)）。" : detail
            )
        }

        guard let json = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
            let snippet = JikeHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: secrets)
            throw AdapterError.mediaUploadFailed(
                reason: snippet.isEmpty ? "获取即刻图片上传凭证返回无法解析的响应。" : snippet
            )
        }

        let rawToken = (json["uptoken"] as? String)
            ?? (json["token"] as? String)
            ?? ((json["data"] as? [String: Any])?["uptoken"] as? String)
            ?? ((json["data"] as? [String: Any])?["token"] as? String)

        guard let uptoken = JikeWebSessionTokenParser.cleanToken(rawToken) else {
            let snippet = JikeHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: secrets)
            throw AdapterError.mediaUploadFailed(
                reason: snippet.isEmpty ? "即刻图片上传凭证响应缺少 uptoken。" : snippet
            )
        }

        return (uptoken, accessToken)
    }

    private func uploadImageToQiniu(
        _ image: AttachmentImage,
        uptoken: String,
        extraSecretsToRedact: [String]
    ) async throws -> String {
        let secrets = extraSecretsToRedact + [uptoken]
        let fileData: Data
        do {
            fileData = try Data(contentsOf: image.localURL)
        } catch {
            throw AdapterError.mediaUploadFailed(
                reason: JikeHTTPHelpers.sanitize("无法读取图片文件：\(error.localizedDescription)", secretsToRedact: secrets)
            )
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        let resolved = Self.resolveUploadFilenameAndMimeType(for: image)
        let body = Self.buildQiniuMultipartBody(
            boundary: boundary,
            uptoken: uptoken,
            fileName: resolved.fileName,
            mimeType: resolved.mimeType,
            fileData: fileData
        )

        // 严禁向七牛上传端点发送 x-jike-access-token
        var request = URLRequest(url: Self.qiniuUploadURL)
        request.httpMethod = "POST"
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "accept")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "content-type")
        request.httpBody = body

        let response: HTTPResponseData
        do {
            response = try await JikeHTTPHelpers.send(request, via: httpTransport, secretsToRedact: secrets)
        } catch let error as AdapterError {
            switch error {
            case .networkTimeout, .rateLimited, .mediaUploadFailed:
                throw error
            case let .serverError(statusCode, bodySnippet):
                let reason = bodySnippet.isEmpty ? "七牛图片上传失败（HTTP \(statusCode)）。" : bodySnippet
                throw AdapterError.mediaUploadFailed(reason: JikeHTTPHelpers.sanitize(reason, secretsToRedact: secrets))
            default:
                let reason = error.errorDescription ?? error.localizedDescription
                throw AdapterError.mediaUploadFailed(reason: JikeHTTPHelpers.sanitize(reason, secretsToRedact: secrets))
            }
        }

        guard (200...299).contains(response.statusCode) else {
            let detail = JikeHTTPHelpers.extractErrorDetail(from: response.body, secretsToRedact: secrets)
            if response.statusCode == 429 {
                throw AdapterError.rateLimited(
                    retryAfterSeconds: Self.parseRetryAfterSeconds(from: response.headers),
                    message: detail.isEmpty ? "即刻图床上传过于频繁，请稍后重试。" : detail
                )
            }
            throw AdapterError.mediaUploadFailed(
                reason: detail.isEmpty ? "七牛图片上传失败（HTTP \(response.statusCode)）。" : detail
            )
        }

        guard let json = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
            let snippet = JikeHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: secrets)
            throw AdapterError.mediaUploadFailed(
                reason: snippet.isEmpty ? "七牛图片上传返回无法解析的响应。" : snippet
            )
        }

        let rawKey = (json["key"] as? String)
            ?? ((json["data"] as? [String: Any])?["key"] as? String)

        guard let key = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            let snippet = JikeHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: secrets)
            throw AdapterError.mediaUploadFailed(
                reason: snippet.isEmpty ? "七牛图片上传响应缺少 key。" : snippet
            )
        }

        return key
    }

    private func createOriginalPost(
        content: String,
        pictureKeys: [String],
        topicID: String?,
        settings: JikeDestinationSettings,
        extraSecretsToRedact: [String]
    ) async throws -> String {
        var bodyDict: [String: Any] = [
            "content": content,
            "pictureKeys": pictureKeys,
            "syncToPersonalUpdate": true
        ]
        if let trimmedTopic = topicID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedTopic.isEmpty {
            bodyDict["submitToTopic"] = trimmedTopic
        }

        let bodyData: Data
        do {
            bodyData = try JSONSerialization.data(withJSONObject: bodyDict, options: [])
        } catch {
            throw AdapterError.encodingError(reason: "即刻发帖请求 JSON 编码失败：\(error.localizedDescription)")
        }

        let (response, latestAccessToken) = try await performAuthenticatedRequest(settings: settings) { token in
            var request = URLRequest(url: Self.createOriginalPostURL)
            request.httpMethod = "POST"
            Self.applyCommonAPIHeaders(to: &request, accessToken: token, includeJSONContentType: true)
            request.httpBody = bodyData
            return request
        }

        let secrets = allKnownSecrets(extra: extraSecretsToRedact + [latestAccessToken], settings: settings)
        try Self.validateAPIResponse(response, context: "发布即刻动态", secretsToRedact: secrets)

        guard let json = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
            let snippet = JikeHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: secrets)
            throw AdapterError.serverError(
                statusCode: response.statusCode,
                bodySnippet: snippet.isEmpty ? "即刻发帖返回无法解析的响应。" : snippet
            )
        }

        let postID = Self.stringIdentifier(from: (json["data"] as? [String: Any])?["id"])
            ?? Self.stringIdentifier(from: json["id"])

        guard let postID else {
            let snippet = JikeHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: secrets)
            throw AdapterError.serverError(
                statusCode: response.statusCode,
                bodySnippet: snippet.isEmpty ? "即刻发帖响应缺少动态 ID。" : snippet
            )
        }

        return postID
    }

    private func performAuthenticatedRequest(
        settings: JikeDestinationSettings,
        buildRequest: (String) throws -> URLRequest
    ) async throws -> (response: HTTPResponseData, usedAccessToken: String) {
        let initialToken = try loadRequiredAccessToken(settings: settings)
        let initialSecrets = allKnownSecrets(extra: [initialToken], settings: settings)
        let initialRequest = try buildRequest(initialToken)
        let firstResponse = try await JikeHTTPHelpers.send(initialRequest, via: httpTransport, secretsToRedact: initialSecrets)

        guard firstResponse.statusCode == 401 else {
            return (firstResponse, initialToken)
        }

        let refreshedToken = try await tokenRefreshCoordinator.refreshAccessToken(
            failedToken: initialToken,
            keychain: keychain,
            httpTransport: httpTransport,
            accessTokenKeychainKey: settings.accessTokenKeychainKey,
            refreshTokenKeychainKey: settings.refreshTokenKeychainKey
        )

        let retrySecrets = allKnownSecrets(extra: [initialToken, refreshedToken], settings: settings)
        let retryRequest = try buildRequest(refreshedToken)
        let retryResponse = try await JikeHTTPHelpers.send(retryRequest, via: httpTransport, secretsToRedact: retrySecrets)
        return (retryResponse, refreshedToken)
    }

    private func loadRequiredAccessToken(settings: JikeDestinationSettings) throws -> String {
        let raw = try keychain.get(forKey: settings.accessTokenKeychainKey)
        guard let token = JikeWebSessionTokenParser.cleanToken(raw) else {
            throw AdapterError.missingCredential(key: settings.accessTokenKeychainKey)
        }
        return token
    }

    private func allKnownSecrets(extra: [String], settings: JikeDestinationSettings) -> [String] {
        var secrets = extra
        if let rawAccess = try? keychain.get(forKey: settings.accessTokenKeychainKey),
           let access = JikeWebSessionTokenParser.cleanToken(rawAccess) {
            secrets.append(access)
        }
        if let rawRefresh = try? keychain.get(forKey: settings.refreshTokenKeychainKey),
           let refresh = JikeWebSessionTokenParser.cleanToken(rawRefresh) {
            secrets.append(refresh)
        }
        return secrets
    }

    private func parseDraftSuggestionTopics(
        from data: Data,
        secretsToRedact: [String]
    ) throws -> [JikeTopicOption] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let snippet = JikeHTTPHelpers.sanitizeRawBody(data, secretsToRedact: secretsToRedact)
            throw AdapterError.serverError(
                statusCode: 200,
                bodySnippet: snippet.isEmpty ? "即刻推荐圈子响应无法解析。" : snippet
            )
        }

        let rawTopics = (json["topics"] as? [[String: Any]])
            ?? ((json["data"] as? [String: Any])?["topics"] as? [[String: Any]])
            ?? []

        var seenIDs = Set<String>()
        var options: [JikeTopicOption] = []

        for item in rawTopics {
            guard let id = Self.stringIdentifier(from: item["id"]),
                  let content = (item["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !content.isEmpty else {
                continue
            }
            let enabled = (item["enableForUserPost"] as? Bool) ?? true
            guard enabled else {
                continue
            }
            guard seenIDs.insert(id).inserted else {
                continue
            }

            let option = JikeTopicOption(
                id: id,
                content: content,
                label: item["label"] as? String,
                subscribersDescription: item["subscribersDescription"] as? String,
                enableForUserPost: enabled
            )
            options.append(option)
        }

        return options
    }

    private static func applyCommonAPIHeaders(
        to request: inout URLRequest,
        accessToken: String,
        includeJSONContentType: Bool
    ) {
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "accept")
        request.setValue("web", forHTTPHeaderField: "platform")
        request.setValue(accessToken, forHTTPHeaderField: "x-jike-access-token")
        if includeJSONContentType {
            request.setValue("application/json", forHTTPHeaderField: "content-type")
        }
    }

    private static func validateAPIResponse(
        _ response: HTTPResponseData,
        context: String,
        secretsToRedact: [String]
    ) throws {
        guard !(200...299).contains(response.statusCode) else {
            return
        }

        let detail = JikeHTTPHelpers.extractErrorDetail(from: response.body, secretsToRedact: secretsToRedact)
        if response.statusCode == 401 || response.statusCode == 403 {
            throw AdapterError.unauthorized(
                message: detail.isEmpty ? "即刻登录态已失效或无权限，请重新扫码登录即刻。" : detail
            )
        }
        if response.statusCode == 429 {
            let retryAfter = parseRetryAfterSeconds(from: response.headers)
            throw AdapterError.rateLimited(
                retryAfterSeconds: retryAfter,
                message: detail.isEmpty ? "\(context)触发速率限制，请稍后重试。" : detail
            )
        }
        throw AdapterError.serverError(
            statusCode: response.statusCode,
            bodySnippet: detail.isEmpty ? "\(context)失败（HTTP \(response.statusCode)）。" : detail
        )
    }

    private static func resolveUploadFilenameAndMimeType(
        for image: AttachmentImage
    ) -> (fileName: String, mimeType: String) {
        let trimmedMime = image.mimeType.trimmingCharacters(in: .whitespacesAndNewlines)
        let mimeType = trimmedMime.isEmpty ? "image/jpeg" : trimmedMime
        let rawName = image.localURL.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)

        if !rawName.isEmpty && !image.localURL.pathExtension.isEmpty {
            return (rawName, mimeType)
        }

        let ext: String
        switch mimeType.lowercased() {
        case "image/png":
            ext = "png"
        case "image/webp":
            ext = "webp"
        case "image/gif":
            ext = "gif"
        default:
            ext = "jpg"
        }
        let baseName = rawName.isEmpty ? "image" : rawName
        return ("\(baseName).\(ext)", mimeType)
    }

    private static func buildQiniuMultipartBody(
        boundary: String,
        uptoken: String,
        fileName: String,
        mimeType: String,
        fileData: Data
    ) -> Data {
        let safeFileName = fileName
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "\"", with: "_")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")

        var body = Data()
        // 1. token 字段
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"token\"\r\n\r\n".utf8))
        body.append(Data("\(uptoken)\r\n".utf8))

        // 2. file 字段
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(
            Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeFileName)\"\r\n".utf8)
        )
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(fileData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    private static func stringIdentifier(from value: Any?) -> String? {
        if let stringValue = value as? String {
            let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let intValue = value as? Int64 {
            return String(intValue)
        }
        if let uintValue = value as? UInt64 {
            return String(uintValue)
        }
        if let intValue = value as? Int {
            return String(intValue)
        }
        return nil
    }

    private static func parseRetryAfterSeconds(from headers: [String: String]) -> Int? {
        guard let rawValue = headers.first(where: {
            $0.key.caseInsensitiveCompare("Retry-After") == .orderedSame
        })?.value else {
            return nil
        }
        return Int(rawValue.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - Mode B: Clipboard Handoff Fallback

    private func sendViaClipboardHandoff(
        payload: CapturePayload,
        settings: JikeDestinationSettings
    ) throws -> PublishReceipt {
        let clipboardOutcome = try writePayloadToClipboard(payload, strategy: settings.imageClipboardStrategy)

        if settings.autoOpenBrowser {
            let opened = workspace.open(Self.webURL)
            guard opened else {
                throw AdapterError.handoffFailed(
                    reason: "无法打开即刻网页版（\(Self.webURL.absoluteString)），请检查默认浏览器设置后重试。"
                )
            }
        }

        let message = handoffMessage(
            for: clipboardOutcome,
            imageCount: payload.images.count,
            openedBrowser: settings.autoOpenBrowser
        )
        return PublishReceipt(
            destinationID: id,
            status: .handedOff(message: message),
            finishedAt: dateProvider.now
        )
    }

    private enum ClipboardOutcome {
        case textOnly
        case textWithPendingImages
        case firstImageOnly
        case firstImageWithPendingText
    }

    private func resolveSettings() throws -> JikeDestinationSettings {
        guard config.kind == .jike, case let .jike(settings) = config.settings else {
            throw AdapterError.invalidConfiguration(reason: "出口配置类型与即刻适配器不匹配。")
        }
        return settings
    }

    private func writePayloadToClipboard(
        _ payload: CapturePayload,
        strategy: JikeDestinationSettings.ImageClipboardStrategy
    ) throws -> ClipboardOutcome {
        let hasText = !payload.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let firstImage = payload.images.first

        do {
            switch (hasText, firstImage, strategy) {
            case (true, nil, _):
                try clipboard.writeText(payload.text)
                return .textOnly
            case (true, .some, .preferText):
                try clipboard.writeText(payload.text)
                return .textWithPendingImages
            case (true, let .some(image), .preferFirstImage):
                try clipboard.writeImage(at: image.localURL)
                return .firstImageWithPendingText
            case (false, let .some(image), _):
                try clipboard.writeImage(at: image.localURL)
                return .firstImageOnly
            case (false, nil, _):
                throw AdapterError.emptyPayload
            }
        } catch let error as AdapterError {
            throw error
        } catch {
            throw AdapterError.handoffFailed(reason: "写入剪贴板失败：\(error.localizedDescription)")
        }
    }

    private func handoffMessage(
        for outcome: ClipboardOutcome,
        imageCount: Int,
        openedBrowser: Bool
    ) -> String {
        switch (outcome, openedBrowser) {
        case (.textOnly, true):
            return "文案已复制，已打开即刻网页版"
        case (.textOnly, false):
            return "文案已复制到剪贴板，请前往即刻网页版粘贴发布"
        case (.textWithPendingImages, true):
            return "文案已复制，已打开即刻网页版（含 \(imageCount) 张图片，可另行粘贴或拖入）"
        case (.textWithPendingImages, false):
            return "文案已复制到剪贴板（含 \(imageCount) 张图片，可另行粘贴或拖入即刻网页版）"
        case (.firstImageWithPendingText, true):
            return "首图已复制，已打开即刻网页版（文案与其余内容请另行粘贴）"
        case (.firstImageWithPendingText, false):
            return "首图已复制到剪贴板（文案与其余内容请另行粘贴至即刻网页版）"
        case (.firstImageOnly, true):
            if imageCount > 1 {
                return "首图已复制，已打开即刻网页版（共 \(imageCount) 张图片，其余图片请另行粘贴）"
            }
            return "首图已复制，已打开即刻网页版"
        case (.firstImageOnly, false):
            return "首图已复制到剪贴板，请前往即刻网页版粘贴发布"
        }
    }
}

// MARK: - HTTP & Secret Redaction Helpers

private enum JikeHTTPHelpers {
    private static let maxSnippetLength = 500
    private static let redactedPlaceholder = "[REDACTED]"

    static func send(
        _ request: URLRequest,
        via transport: any HTTPTransport,
        secretsToRedact: [String]
    ) async throws -> HTTPResponseData {
        do {
            return try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AdapterError {
            throw sanitizeAdapterError(error, secretsToRedact: secretsToRedact)
        } catch let urlError as URLError {
            if urlError.code == .timedOut {
                throw AdapterError.networkTimeout
            }
            if urlError.code == .cancelled {
                throw CancellationError()
            }
            throw AdapterError.serverError(
                statusCode: -1,
                bodySnippet: sanitize(
                    "网络请求失败（URLError \(urlError.code.rawValue)）：\(urlError.localizedDescription)",
                    secretsToRedact: secretsToRedact
                )
            )
        } catch {
            throw AdapterError.serverError(
                statusCode: -1,
                bodySnippet: sanitize(error.localizedDescription, secretsToRedact: secretsToRedact)
            )
        }
    }

    static func extractErrorDetail(from data: Data, secretsToRedact: [String]) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var parts: [String] = []
            for key in ["error", "message", "toast", "detail", "title"] {
                if let value = json[key] as? String {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty, !parts.contains(trimmed) {
                        parts.append(trimmed)
                    }
                }
            }
            if !parts.isEmpty {
                return sanitize(parts.joined(separator: ": "), secretsToRedact: secretsToRedact)
            }
        }
        return sanitizeRawBody(data, secretsToRedact: secretsToRedact)
    }

    static func sanitizeRawBody(_ data: Data, secretsToRedact: [String]) -> String {
        guard !data.isEmpty else { return "" }
        let raw = String(decoding: data.prefix(8192), as: UTF8.self)
        return sanitize(raw, secretsToRedact: secretsToRedact)
    }

    static func sanitize(_ text: String, secretsToRedact: [String]) -> String {
        var sanitized = text
        var targets: [String] = []

        for secret in secretsToRedact {
            let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            targets.append(trimmed)
        }

        for target in Set(targets).sorted(by: { $0.count > $1.count }) {
            sanitized = sanitized.replacingOccurrences(of: target, with: redactedPlaceholder)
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
