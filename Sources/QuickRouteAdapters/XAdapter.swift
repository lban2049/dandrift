import CryptoKit
import Foundation
import QuickRouteCore

/// PKCE（Proof Key for Code Exchange）Code Verifier 与 Code Challenge 配对模型。
public struct XPKCEPair: Equatable, Sendable {
    /// 供后续授权码换取 Token 使用的高熵随机 `code_verifier`。
    public let codeVerifier: String

    /// 基于 `S256`（SHA-256 + Base64URL 无填充）生成的 `code_challenge`。
    public let codeChallenge: String

    /// 创建一个 PKCE 参数对。
    public init(codeVerifier: String, codeChallenge: String) {
        self.codeVerifier = codeVerifier
        self.codeChallenge = codeChallenge
    }
}

/// X OAuth 2.0 Token 端点返回结构。
public struct XOAuthTokenResponse: Codable, Equatable, Sendable {
    /// Token 类型（通常为 `bearer`）。
    public let tokenType: String?

    /// Access Token 有效期（秒）。
    public let expiresIn: Int?

    /// OAuth 2.0 Bearer Access Token。
    public let accessToken: String

    /// 实际授予的权限作用域字符串。
    public let scope: String?

    /// 用于无感续期的 Refresh Token（申请 `offline.access` 时返回）。
    public let refreshToken: String?

    private enum CodingKeys: String, CodingKey {
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case accessToken = "access_token"
        case scope
        case refreshToken = "refresh_token"
    }

    /// 创建一个 OAuth 2.0 Token 响应模型。
    public init(
        tokenType: String? = nil,
        expiresIn: Int? = nil,
        accessToken: String,
        scope: String? = nil,
        refreshToken: String? = nil
    ) {
        self.tokenType = tokenType
        self.expiresIn = expiresIn
        self.accessToken = accessToken
        self.scope = scope
        self.refreshToken = refreshToken
    }
}

/// Typefully API v2 返回的可用 Social Set 账号选项。
public struct TypefullySocialSetOption: Identifiable, Equatable, Hashable, Sendable {
    /// Social Set 唯一标识。
    public let id: String

    /// 关联 X 账号用户名（不含 `@`）。
    public let username: String?

    /// 展示名称。
    public let name: String?

    /// 创建一个 Typefully Social Set 选项。
    public init(id: String, username: String? = nil, name: String? = nil) {
        self.id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUsername = username?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.username = (trimmedUsername?.isEmpty == false) ? trimmedUsername : nil
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = (trimmedName?.isEmpty == false) ? trimmedName : nil
    }

    /// 可读展示名称（如 `Dandrift (@dandrift)`），无名称与用户名时回退 `ID <id>`。
    public var displayLabel: String {
        switch (name, username) {
        case let (name?, username?):
            return "\(name) (@\(username))"
        case let (nil, username?):
            return "@\(username)"
        case let (name?, nil):
            return name
        case (nil, nil):
            return "ID \(id)"
        }
    }

    /// 设置页下拉选择器展示文案（包含名称 / `@username` 与 ID）。
    public var pickerTitle: String {
        switch (name, username) {
        case let (name?, username?):
            return "\(name) (@\(username)) · \(id)"
        case let (nil, username?):
            return "@\(username) · \(id)"
        case let (name?, nil):
            return "\(name) · \(id)"
        case (nil, nil):
            return "Social Set · \(id)"
        }
    }
}

/// Buffer GraphQL API 返回的可用发布渠道选项。
public struct BufferChannelOption: Identifiable, Equatable, Hashable, Sendable {
    /// Buffer Channel 唯一标识。
    public let id: String

    /// 渠道名或 Handle（如 `@dandrift_x`）。
    public let name: String?

    /// 渠道展示名称（如 `Dandrift X`）。
    public let displayName: String?

    /// 平台标识（如 `twitter`、`linkedin`）。
    public let service: String?

    /// 所属组织名称（可选）。
    public let organizationName: String?

    /// 创建一个 Buffer 渠道选项。
    public init(
        id: String,
        name: String? = nil,
        displayName: String? = nil,
        service: String? = nil,
        organizationName: String? = nil
    ) {
        self.id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = (trimmedName?.isEmpty == false) ? trimmedName : nil
        let trimmedDisplay = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.displayName = (trimmedDisplay?.isEmpty == false) ? trimmedDisplay : nil
        let trimmedService = service?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.service = (trimmedService?.isEmpty == false) ? trimmedService : nil
        let trimmedOrg = organizationName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.organizationName = (trimmedOrg?.isEmpty == false) ? trimmedOrg : nil
    }

    /// 是否为 X（Buffer 返回 `twitter` 或 `x`）渠道。
    public var isXChannel: Bool {
        guard let normalized = service?.lowercased() else {
            return false
        }
        return normalized == "twitter" || normalized == "x"
    }

    /// 首选展示名称（优先 `displayName`，其次 `name`，回退 `id`）。
    public var primaryLabel: String {
        displayName ?? name ?? id
    }

    /// 平台展示标识（X 渠道统一标记为 `X`）。
    public var platformBadge: String? {
        guard let service else {
            return nil
        }
        return isXChannel ? "X" : service
    }

    /// 设置页下拉选择器展示文案（包含渠道名、平台标识与 ID）。
    public var pickerTitle: String {
        let base: String
        if let platformBadge {
            base = "\(primaryLabel) [\(platformBadge)]"
        } else {
            base = primaryLabel
        }
        if let organizationName {
            return "\(base) · \(organizationName) · \(id)"
        }
        return "\(base) · \(id)"
    }
}

/// X OAuth 2.0 PKCE 授权辅助工具（供设置页 `ASWebAuthenticationSession` 与适配器共用）。
public enum XOAuthPKCE: Sendable {
    /// X OAuth 2.0 网页授权端点。
    public static let authorizationEndpoint = URL(string: "https://x.com/i/oauth2/authorize")!

    /// X OAuth 2.0 Token 交换与刷新端点。
    public static let tokenEndpoint = URL(string: "https://api.x.com/2/oauth2/token")!

    /// X 发帖、用户信息校验、媒体上传与离线刷新所需默认 Scopes。
    public static let defaultScopes: [String] = [
        "tweet.write",
        "users.read",
        "media.write",
        "offline.access"
    ]

    /// Keychain 中保存 X Access Token 的默认键名。
    public static let defaultAccessTokenKeychainKey = "quickroute.x.oauth2.access_token"

    /// Keychain 中保存 X Refresh Token 的默认键名。
    public static let defaultRefreshTokenKeychainKey = "quickroute.x.oauth2.refresh_token"

    /// 生成符合 RFC 7636 `S256` 规范的 PKCE `code_verifier` 与 `code_challenge`。
    public static func generatePair() -> XPKCEPair {
        let key = SymmetricKey(size: .bits256)
        let verifierData = key.withUnsafeBytes { Data($0) }
        let verifier = base64URLEncode(verifierData)
        let challenge = codeChallenge(for: verifier)
        return XPKCEPair(codeVerifier: verifier, codeChallenge: challenge)
    }

    /// 根据给定的 `code_verifier` 计算 `S256` `code_challenge`。
    public static func codeChallenge(for codeVerifier: String) -> String {
        let digest = SHA256.hash(data: Data(codeVerifier.utf8))
        return base64URLEncode(Data(digest))
    }

    /// 构造用于 `ASWebAuthenticationSession` 的 X OAuth 2.0 PKCE 授权 URL。
    public static func buildAuthorizationURL(
        clientID: String,
        redirectURI: String,
        state: String,
        codeChallenge: String,
        scopes: [String] = defaultScopes
    ) throws -> URL {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientID.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "X OAuth 2.0 Client ID 不能为空。")
        }

        let trimmedRedirect = redirectURI.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidRedirectURI(trimmedRedirect) else {
            throw AdapterError.invalidConfiguration(reason: "X OAuth 回调 URI 格式无效。")
        }

        let trimmedState = state.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedState.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "OAuth state 参数不能为空。")
        }

        let trimmedChallenge = codeChallenge.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedChallenge.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "PKCE code_challenge 不能为空。")
        }

        let effectiveScopes = scopes.isEmpty ? defaultScopes : scopes
        var components = URLComponents(url: authorizationEndpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: trimmedClientID),
            URLQueryItem(name: "redirect_uri", value: trimmedRedirect),
            URLQueryItem(name: "scope", value: effectiveScopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: trimmedState),
            URLQueryItem(name: "code_challenge", value: trimmedChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]

        guard let url = components?.url else {
            throw AdapterError.encodingError(reason: "无法构造 X OAuth 2.0 授权 URL。")
        }
        return url
    }

    /// 使用授权回调获取的 `code` 换取 Access/Refresh Token，并自动持久化到 Keychain。
    @discardableResult
    public static func exchangeAuthorizationCode(
        _ code: String,
        clientID: String,
        redirectURI: String,
        codeVerifier: String,
        httpTransport: any HTTPTransport,
        keychain: any KeychainStoring,
        accessTokenKeychainKey: String = defaultAccessTokenKeychainKey,
        refreshTokenKeychainKey: String = defaultRefreshTokenKeychainKey
    ) async throws -> XOAuthTokenResponse {
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRedirect = redirectURI.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedVerifier = codeVerifier.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedCode.isEmpty,
              !trimmedClientID.isEmpty,
              isValidRedirectURI(trimmedRedirect),
              !trimmedVerifier.isEmpty
        else {
            throw AdapterError.invalidConfiguration(reason: "换取 X OAuth Token 所需参数不完整。")
        }

        let request = buildFormTokenRequest(parameters: [
            ("grant_type", "authorization_code"),
            ("code", trimmedCode),
            ("client_id", trimmedClientID),
            ("redirect_uri", trimmedRedirect),
            ("code_verifier", trimmedVerifier)
        ])

        let response = try await XHTTPHelpers.send(
            request,
            via: httpTransport,
            secretsToRedact: [trimmedCode, trimmedVerifier]
        )

        guard (200...299).contains(response.statusCode) else {
            let detail = XHTTPHelpers.extractErrorDetail(
                from: response.body,
                secretsToRedact: [trimmedCode, trimmedVerifier]
            )
            if response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 {
                throw AdapterError.unauthorized(message: detail.isEmpty ? "X OAuth 授权码换取 Token 失败。" : detail)
            }
            throw AdapterError.serverError(statusCode: response.statusCode, bodySnippet: detail)
        }

        let tokenResponse = try decodeAndPersistTokens(
            from: response.body,
            keychain: keychain,
            accessTokenKeychainKey: accessTokenKeychainKey,
            refreshTokenKeychainKey: refreshTokenKeychainKey,
            secretsToRedact: [trimmedCode, trimmedVerifier]
        )
        return tokenResponse
    }

    /// 从 Keychain 中清除已保存的 X Access Token 与 Refresh Token。
    public static func clearTokens(
        keychain: any KeychainStoring,
        accessTokenKeychainKey: String = defaultAccessTokenKeychainKey,
        refreshTokenKeychainKey: String = defaultRefreshTokenKeychainKey
    ) throws {
        try keychain.delete(forKey: accessTokenKeychainKey)
        try keychain.delete(forKey: refreshTokenKeychainKey)
    }

    static func decodeAndPersistTokens(
        from data: Data,
        keychain: any KeychainStoring,
        accessTokenKeychainKey: String,
        refreshTokenKeychainKey: String,
        secretsToRedact: [String]
    ) throws -> XOAuthTokenResponse {
        let decoded: XOAuthTokenResponse
        do {
            decoded = try JSONDecoder().decode(XOAuthTokenResponse.self, from: data)
        } catch {
            let snippet = XHTTPHelpers.sanitizeRawBody(data, secretsToRedact: secretsToRedact)
            throw AdapterError.unauthorized(
                message: snippet.isEmpty ? "X OAuth Token 响应解析失败。" : snippet
            )
        }

        let accessToken = decoded.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accessToken.isEmpty else {
            throw AdapterError.unauthorized(message: "X OAuth 响应未返回有效 Access Token。")
        }

        do {
            try keychain.set(accessToken, forKey: accessTokenKeychainKey)
            if let refresh = decoded.refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines),
               !refresh.isEmpty {
                try keychain.set(refresh, forKey: refreshTokenKeychainKey)
            }
        } catch {
            throw AdapterError.fileSystemError(reason: "写入 X Keychain 凭据失败：\(error.localizedDescription)")
        }

        return XOAuthTokenResponse(
            tokenType: decoded.tokenType,
            expiresIn: decoded.expiresIn,
            accessToken: accessToken,
            scope: decoded.scope,
            refreshToken: decoded.refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    static func buildFormTokenRequest(parameters: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let encoded = parameters
            .map { "\(formURLEncode($0.0))=\(formURLEncode($0.1))" }
            .joined(separator: "&")
        request.httpBody = Data(encoded.utf8)
        return request
    }

    static func isValidRedirectURI(_ uri: String) -> Bool {
        guard !uri.isEmpty,
              let components = URLComponents(string: uri),
              let scheme = components.scheme?.trimmingCharacters(in: .whitespacesAndNewlines),
              !scheme.isEmpty
        else {
            return false
        }
        let hasHostOrPath = !(components.host ?? "").isEmpty || !components.path.isEmpty
        return hasHostOrPath
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formURLEncode(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

/// X OAuth 2.0 Token 并发刷新防重入协调器。
///
/// 当多个并发请求同时收到 `401 Unauthorized` 时，合并为一个单飞刷新任务（Single-Flight），
/// 并在 Keychain 已被先前刷新更新时直接复用新 Token，确保最多仅发起一次 `refresh_token` 请求。
public actor XTokenRefreshCoordinator {
    private var inFlightTask: Task<String, Error>?

    /// 创建一个 Token 刷新协调器。
    public init() {}

    /// 刷新失效的 X Access Token 并写入 Keychain；并发调用会自动合并为单次刷新请求。
    public func refreshAccessToken(
        failedToken: String,
        clientID: String,
        keychain: any KeychainStoring,
        httpTransport: any HTTPTransport,
        accessTokenKeychainKey: String = XOAuthPKCE.defaultAccessTokenKeychainKey,
        refreshTokenKeychainKey: String = XOAuthPKCE.defaultRefreshTokenKeychainKey
    ) async throws -> String {
        if let inFlightTask {
            return try await inFlightTask.value
        }

        if let currentToken = try keychain.get(forKey: accessTokenKeychainKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !currentToken.isEmpty,
           currentToken != failedToken {
            return currentToken
        }

        let task = Task<String, Error> {
            try await Self.performRefresh(
                failedToken: failedToken,
                clientID: clientID,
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
        clientID: String,
        keychain: any KeychainStoring,
        httpTransport: any HTTPTransport,
        accessTokenKeychainKey: String,
        refreshTokenKeychainKey: String
    ) async throws -> String {
        let refreshToken = try keychain.get(forKey: refreshTokenKeychainKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !refreshToken.isEmpty else {
            throw AdapterError.unauthorized(message: "Access Token 已过期且缺少 Refresh Token，请重新登录 X。")
        }

        let secrets = [failedToken, refreshToken]
        let request = XOAuthPKCE.buildFormTokenRequest(parameters: [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", clientID)
        ])

        let response: HTTPResponseData
        do {
            response = try await XHTTPHelpers.send(request, via: httpTransport, secretsToRedact: secrets)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AdapterError {
            throw mapRefreshFailure(error, secretsToRedact: secrets)
        } catch {
            let reason = XHTTPHelpers.sanitize(error.localizedDescription, secretsToRedact: secrets)
            throw AdapterError.unauthorized(message: reason.isEmpty ? "X Token 刷新失败。" : reason)
        }

        guard (200...299).contains(response.statusCode) else {
            let detail = XHTTPHelpers.extractErrorDetail(from: response.body, secretsToRedact: secrets)
            let message = detail.isEmpty
                ? "X Token 刷新失败（HTTP \(response.statusCode)）。"
                : detail
            throw AdapterError.unauthorized(message: message)
        }

        let updated = try XOAuthPKCE.decodeAndPersistTokens(
            from: response.body,
            keychain: keychain,
            accessTokenKeychainKey: accessTokenKeychainKey,
            refreshTokenKeychainKey: refreshTokenKeychainKey,
            secretsToRedact: secrets
        )
        return updated.accessToken
    }

    private static func mapRefreshFailure(_ error: AdapterError, secretsToRedact: [String]) -> AdapterError {
        switch error {
        case let .unauthorized(message):
            return .unauthorized(message: XHTTPHelpers.sanitize(message, secretsToRedact: secretsToRedact))
        case let .serverError(statusCode, bodySnippet):
            let detail = XHTTPHelpers.sanitize(bodySnippet, secretsToRedact: secretsToRedact)
            return .unauthorized(
                message: detail.isEmpty ? "X Token 刷新失败（HTTP \(statusCode)）。" : detail
            )
        case .networkTimeout:
            return .unauthorized(message: "X Token 刷新请求超时，请重新授权或稍后重试。")
        default:
            let detail = XHTTPHelpers.sanitize(error.localizedDescription, secretsToRedact: secretsToRedact)
            return .unauthorized(message: detail)
        }
    }
}

/// X 平台分发适配器，支持 BYOK（OAuth 2.0 PKCE + X API v2）、Typefully API v2、Buffer GraphQL API 与网页 Intent 兜底。
public struct XAdapter: DestinationAdapter, Sendable {
    private static let usersMeURL = URL(string: "https://api.x.com/2/users/me")!
    private static let mediaUploadURL = URL(string: "https://api.x.com/2/media/upload")!
    private static let tweetsURL = URL(string: "https://api.x.com/2/tweets")!
    private static let typefullyAPIBaseURL = URL(string: "https://api.typefully.com/v2")!
    private static let bufferGraphQLURL = URL(string: "https://api.buffer.com")!
    private static let webIntentBaseURL = "https://x.com/intent/post"

    private enum ResolvedMode: Sendable {
        case oauth2PKCE(
            clientID: String,
            redirectURI: String,
            accessToken: String,
            longPostStrategy: XDestinationSettings.LongPostStrategy
        )
        case typefullyAPI(
            socialSetID: String,
            publishMode: XDestinationSettings.TypefullyPublishMode,
            apiKey: String,
            longPostStrategy: XDestinationSettings.LongPostStrategy
        )
        case bufferAPI(
            channelID: String,
            publishMode: XDestinationSettings.BufferPublishMode,
            apiKey: String,
            longPostStrategy: XDestinationSettings.LongPostStrategy
        )
        case webIntent
    }

    private struct TweetCreateBody: Encodable, Sendable {
        struct Media: Encodable, Sendable {
            let mediaIDs: [String]

            private enum CodingKeys: String, CodingKey {
                case mediaIDs = "media_ids"
            }
        }

        struct Reply: Encodable, Sendable {
            let inReplyToTweetID: String

            private enum CodingKeys: String, CodingKey {
                case inReplyToTweetID = "in_reply_to_tweet_id"
            }
        }

        let text: String?
        let media: Media?
        let reply: Reply?
    }

    private struct TweetCreateResponse: Decodable, Sendable {
        struct TweetData: Decodable, Sendable {
            let id: String
        }

        let data: TweetData?
    }

    private struct UserMeResponse: Decodable, Sendable {
        struct UserData: Decodable, Sendable {
            let id: String?
            let name: String?
            let username: String?
        }

        let data: UserData?
    }

    // MARK: - Typefully v2 Models

    private struct TypefullySocialSetsResponse: Decodable, Sendable {
        struct SocialSet: Decodable, Sendable {
            let id: String
            let username: String?
            let name: String?

            private enum CodingKeys: String, CodingKey {
                case id, username, name
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                if let strID = try? container.decode(String.self, forKey: .id) {
                    self.id = strID
                } else if let intID = try? container.decode(Int64.self, forKey: .id) {
                    self.id = String(intID)
                } else if let uintID = try? container.decode(UInt64.self, forKey: .id) {
                    self.id = String(uintID)
                } else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .id,
                        in: container,
                        debugDescription: "SocialSet id 必须是字符串或整数"
                    )
                }
                self.username = try container.decodeIfPresent(String.self, forKey: .username)
                self.name = try container.decodeIfPresent(String.self, forKey: .name)
            }
        }

        let results: [SocialSet]?
        let next: String?
    }

    private struct TypefullyMediaUploadInitRequest: Encodable, Sendable {
        let fileName: String

        private enum CodingKeys: String, CodingKey {
            case fileName = "file_name"
        }
    }

    private struct TypefullyMediaUploadInitResponse: Decodable, Sendable {
        let mediaID: String
        let uploadURL: String

        private enum CodingKeys: String, CodingKey {
            case mediaID = "media_id"
            case uploadURL = "upload_url"
        }
    }

    private struct TypefullyDraftCreateRequest: Encodable, Sendable {
        struct Platforms: Encodable, Sendable {
            struct XPlatform: Encodable, Sendable {
                struct Post: Encodable, Sendable {
                    let text: String
                    let mediaIDs: [String]?

                    private enum CodingKeys: String, CodingKey {
                        case text
                        case mediaIDs = "media_ids"
                    }
                }

                let enabled: Bool
                let posts: [Post]
            }

            let x: XPlatform
        }

        let platforms: Platforms
        let publishAt: String?

        private enum CodingKeys: String, CodingKey {
            case platforms
            case publishAt = "publish_at"
        }
    }

    private struct TypefullyDraftCreateResponse: Decodable, Sendable {
        let id: String?
        let shareURL: String?
        let privateURL: String?
        let xPublishedURL: String?

        private enum CodingKeys: String, CodingKey {
            case id
            case shareURL = "share_url"
            case privateURL = "private_url"
            case xPublishedURL = "x_published_url"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let strID = try? container.decodeIfPresent(String.self, forKey: .id) {
                self.id = strID
            } else if let intID = try? container.decodeIfPresent(Int64.self, forKey: .id) {
                self.id = String(intID)
            } else {
                self.id = nil
            }
            self.shareURL = try container.decodeIfPresent(String.self, forKey: .shareURL)
            self.privateURL = try container.decodeIfPresent(String.self, forKey: .privateURL)
            self.xPublishedURL = try container.decodeIfPresent(String.self, forKey: .xPublishedURL)
        }
    }

    // MARK: - Buffer GraphQL Models

    private struct BufferGraphQLErrorItem: Decodable, Sendable {
        struct Extensions: Decodable, Sendable {
            let code: String?
        }

        let message: String?
        let extensions: Extensions?
    }

    private struct BufferChannel: Decodable, Sendable {
        let id: String
        let name: String?
        let displayName: String?
        let service: String?
    }

    private struct BufferOrganizationsResponse: Decodable, Sendable {
        struct DataPayload: Decodable, Sendable {
            struct Account: Decodable, Sendable {
                struct Organization: Decodable, Sendable {
                    let id: String
                    let name: String?
                    let channels: [BufferChannel]?
                }

                let id: String?
                let organizations: [Organization]?
            }

            let account: Account?
        }

        let data: DataPayload?
        let errors: [BufferGraphQLErrorItem]?
    }

    private struct BufferChannelsResponse: Decodable, Sendable {
        struct DataPayload: Decodable, Sendable {
            let channels: [BufferChannel]?
        }

        let data: DataPayload?
        let errors: [BufferGraphQLErrorItem]?
    }

    private struct BufferCreatePostResponse: Decodable, Sendable {
        struct DataPayload: Decodable, Sendable {
            struct CreatePostPayload: Decodable, Sendable {
                struct Post: Decodable, Sendable {
                    let id: String
                    let status: String?
                }

                let typename: String?
                let post: Post?
                let message: String?

                private enum CodingKeys: String, CodingKey {
                    case typename = "__typename"
                    case post
                    case message
                }
            }

            let createPost: CreatePostPayload?
        }

        let data: DataPayload?
        let errors: [BufferGraphQLErrorItem]?
    }

    /// 对应 `DestinationConfig` 实例。
    public let config: DestinationConfig

    private let keychain: any KeychainStoring
    private let httpTransport: any HTTPTransport
    private let clipboard: any ClipboardServicing
    private let workspace: any WorkspaceOpening
    private let mediaHost: any MediaHosting
    private let dateProvider: any DateProviding
    private let tokenRefreshCoordinator: XTokenRefreshCoordinator
    private let accessTokenKeychainKey: String
    private let refreshTokenKeychainKey: String

    /// 对应 `DestinationConfig` 实例的唯一标识。
    public var id: UUID {
        config.id
    }

    /// 出口类型（固定为 `.x`）。
    public var kind: DestinationKind {
        .x
    }

    /// 用户可见出口名称。
    public var displayName: String {
        config.name
    }

    /// 是否属于公域社交出口。
    public var isPublicChannel: Bool {
        config.isPublicChannel
    }

    /// 当前配置是否支持图片附件（OAuth/Typefully 支持多图直传，Buffer 需 `MediaHosting` 就绪，网页 Intent 支持首图写入剪贴板）。
    public var supportsImages: Bool {
        guard config.kind == .x, case let .x(settings) = config.settings else {
            return false
        }
        switch settings.mode {
        case .oauth2PKCE, .typefullyAPI, .webIntent:
            return true
        case .bufferAPI:
            return mediaHost.isConfigured
        }
    }

    /// 创建一个 X 出口适配器实例。
    /// - Parameters:
    ///   - config: 目标出口配置（`kind` 需为 `.x`）。
    ///   - keychain: Keychain 凭据存取服务。
    ///   - httpTransport: HTTP 请求传输层。
    ///   - clipboard: 剪贴板写入服务（网页 Intent 兜底时写入首图）。
    ///   - workspace: 外部浏览器打开服务（网页 Intent 兜底）。
    ///   - mediaHost: 可选外部图床上传服务（Buffer 带图发送时使用），默认注入 `NoopMediaHost`。
    ///   - dateProvider: 时间提供者，默认注入 `SystemDateProvider`。
    ///   - tokenRefreshCoordinator: 并发 401 刷新防重入协调器。
    ///   - accessTokenKeychainKey: Access Token 在 Keychain 中的键名。
    ///   - refreshTokenKeychainKey: Refresh Token 在 Keychain 中的键名。
    public init(
        config: DestinationConfig,
        keychain: any KeychainStoring,
        httpTransport: any HTTPTransport,
        clipboard: any ClipboardServicing,
        workspace: any WorkspaceOpening,
        mediaHost: any MediaHosting = NoopMediaHost(),
        dateProvider: any DateProviding = SystemDateProvider(),
        tokenRefreshCoordinator: XTokenRefreshCoordinator = XTokenRefreshCoordinator(),
        accessTokenKeychainKey: String = XOAuthPKCE.defaultAccessTokenKeychainKey,
        refreshTokenKeychainKey: String = XOAuthPKCE.defaultRefreshTokenKeychainKey
    ) {
        self.config = config
        self.keychain = keychain
        self.httpTransport = httpTransport
        self.clipboard = clipboard
        self.workspace = workspace
        self.mediaHost = mediaHost
        self.dateProvider = dateProvider
        self.tokenRefreshCoordinator = tokenRefreshCoordinator
        self.accessTokenKeychainKey = accessTokenKeychainKey
        self.refreshTokenKeychainKey = refreshTokenKeychainKey
    }

    /// 使用 `AdapterDependencies` 从 `DestinationConfig` 构造适配器；当类型不匹配时返回 `nil`。
    public init?(
        config: DestinationConfig,
        dependencies: AdapterDependencies,
        tokenRefreshCoordinator: XTokenRefreshCoordinator = XTokenRefreshCoordinator()
    ) {
        guard config.kind == .x, case .x = config.settings else {
            return nil
        }
        self.init(
            config: config,
            keychain: dependencies.keychain,
            httpTransport: dependencies.httpTransport,
            clipboard: dependencies.clipboard,
            workspace: dependencies.workspace,
            mediaHost: dependencies.mediaHost,
            dateProvider: dependencies.dateProvider,
            tokenRefreshCoordinator: tokenRefreshCoordinator
        )
    }

    /// 校验当前 X 模式与凭据完整性；`.webIntent` 模式无需密钥即可通过。
    public func validateConfiguration() throws {
        _ = try resolveConfiguration()
    }

    /// 执行轻量连接或配置可用性检查，并返回状态说明文本。
    public func testConnection() async throws -> String {
        switch try resolveConfiguration() {
        case .webIntent:
            return "X 网页 Intent 兜底模式已就绪（无需 API 密钥）。"
        case let .oauth2PKCE(clientID, _, accessToken, _):
            var request = URLRequest(url: Self.usersMeURL)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")

            let (response, secrets) = try await performAuthorizedRequest(
                request,
                initialToken: accessToken,
                clientID: clientID
            )
            try validateAPIResponse(response, secretsToRedact: secrets)

            if let userResponse = try? JSONDecoder().decode(UserMeResponse.self, from: response.body),
               let username = userResponse.data?.username?.trimmingCharacters(in: .whitespacesAndNewlines),
               !username.isEmpty {
                return "X OAuth 连接成功（@\(username)）。"
            }
            return "X OAuth 连接成功。"
        case let .typefullyAPI(socialSetID, _, apiKey, _):
            return try await testTypefullyConnection(socialSetID: socialSetID, apiKey: apiKey)
        case let .bufferAPI(channelID, _, apiKey, _):
            return try await testBufferConnection(channelID: channelID, apiKey: apiKey)
        }
    }

    /// 将捕捉载荷发送到 X（BYOK / Typefully / Buffer / 网页 Intent 兜底）并返回回执。
    public func send(payload: CapturePayload) async throws -> PublishReceipt {
        guard payload.hasContent else {
            throw AdapterError.emptyPayload
        }

        switch try resolveConfiguration() {
        case let .oauth2PKCE(clientID, _, accessToken, longPostStrategy):
            return try await sendViaBYOK(
                payload: payload,
                clientID: clientID,
                initialToken: accessToken,
                longPostStrategy: longPostStrategy
            )
        case let .typefullyAPI(socialSetID, publishMode, apiKey, longPostStrategy):
            return try await sendViaTypefully(
                payload: payload,
                socialSetID: socialSetID,
                publishMode: publishMode,
                apiKey: apiKey,
                longPostStrategy: longPostStrategy
            )
        case let .bufferAPI(channelID, publishMode, apiKey, longPostStrategy):
            return try await sendViaBuffer(
                payload: payload,
                channelID: channelID,
                publishMode: publishMode,
                apiKey: apiKey,
                longPostStrategy: longPostStrategy
            )
        case .webIntent:
            return try sendViaWebIntent(payload: payload)
        }
    }

    // MARK: - Configuration

    private func resolveConfiguration() throws -> ResolvedMode {
        guard config.kind == .x, case let .x(settings) = config.settings else {
            throw AdapterError.invalidConfiguration(reason: "出口配置类型与 X 适配器不匹配。")
        }

        switch settings.mode {
        case .webIntent:
            return .webIntent
        case .oauth2PKCE:
            let clientID = settings.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clientID.isEmpty else {
                throw AdapterError.invalidConfiguration(reason: "X OAuth 2.0 Client ID 不能为空。")
            }

            let redirectURI = settings.oauthRedirectURI.trimmingCharacters(in: .whitespacesAndNewlines)
            guard XOAuthPKCE.isValidRedirectURI(redirectURI) else {
                throw AdapterError.invalidConfiguration(reason: "X OAuth 回调 URI 格式无效。")
            }

            let storedToken = try keychain.get(forKey: accessTokenKeychainKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !storedToken.isEmpty else {
                throw AdapterError.missingCredential(key: accessTokenKeychainKey)
            }

            return .oauth2PKCE(
                clientID: clientID,
                redirectURI: redirectURI,
                accessToken: storedToken,
                longPostStrategy: settings.longPostStrategy
            )
        case .typefullyAPI:
            let socialSetID = settings.typefullySocialSetID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !socialSetID.isEmpty else {
                throw AdapterError.invalidConfiguration(reason: "Typefully Social Set ID 不能为空。")
            }

            let keychainKey = settings.typefullyAPIKeyKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keychainKey.isEmpty else {
                throw AdapterError.invalidConfiguration(reason: "Typefully API Key Keychain 键名不能为空。")
            }

            let apiKey = try keychain.get(forKey: keychainKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !apiKey.isEmpty else {
                throw AdapterError.missingCredential(key: keychainKey)
            }

            return .typefullyAPI(
                socialSetID: socialSetID,
                publishMode: settings.typefullyPublishMode,
                apiKey: apiKey,
                longPostStrategy: settings.longPostStrategy
            )
        case .bufferAPI:
            let channelID = settings.bufferChannelID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !channelID.isEmpty else {
                throw AdapterError.invalidConfiguration(reason: "Buffer Channel ID 不能为空。")
            }

            let keychainKey = settings.bufferAPIKeyKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keychainKey.isEmpty else {
                throw AdapterError.invalidConfiguration(reason: "Buffer API Key Keychain 键名不能为空。")
            }

            let apiKey = try keychain.get(forKey: keychainKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !apiKey.isEmpty else {
                throw AdapterError.missingCredential(key: keychainKey)
            }

            return .bufferAPI(
                channelID: channelID,
                publishMode: settings.bufferPublishMode,
                apiKey: apiKey,
                longPostStrategy: settings.longPostStrategy
            )
        }
    }

    // MARK: - Mode A: BYOK (OAuth 2.0 PKCE + X API v2)

    private func sendViaBYOK(
        payload: CapturePayload,
        clientID: String,
        initialToken: String,
        longPostStrategy: XDestinationSettings.LongPostStrategy
    ) async throws -> PublishReceipt {
        var currentToken = initialToken
        var mediaIDs: [String] = []
        if !payload.images.isEmpty {
            mediaIDs.reserveCapacity(payload.images.count)
            for image in payload.images {
                let (mediaID, updatedToken) = try await uploadMedia(
                    image,
                    clientID: clientID,
                    accessToken: currentToken
                )
                currentToken = updatedToken
                mediaIDs.append(mediaID)
            }
        }

        let segments = Self.threadSegments(for: payload.text)
        guard segments.count > 1 else {
            let singleText = segments.isEmpty ? [payload.text] : segments
            return try await publishBYOKTweets(
                tweetTexts: singleText,
                mediaIDs: mediaIDs,
                clientID: clientID,
                initialToken: currentToken,
                detail: nil
            )
        }

        switch longPostStrategy {
        case .autoSplitThread:
            return try await publishBYOKTweets(
                tweetTexts: segments,
                mediaIDs: mediaIDs,
                clientID: clientID,
                initialToken: currentToken,
                detail: Self.threadDetail(segmentCount: segments.count, isFallback: false)
            )
        case .singlePostOnly:
            return try await publishBYOKTweets(
                tweetTexts: [payload.text],
                mediaIDs: mediaIDs,
                clientID: clientID,
                initialToken: currentToken,
                detail: Self.singleLongPostDetail
            )
        case .singlePostWithThreadFallback:
            let singleRequest = try buildTweetCreateRequest(
                text: payload.text,
                mediaIDs: mediaIDs,
                replyToTweetID: nil
            )
            let (response, secrets, updatedToken) = try await performAuthorizedRequestWithToken(
                singleRequest,
                initialToken: currentToken,
                clientID: clientID
            )
            currentToken = updatedToken

            if (200...299).contains(response.statusCode) {
                let tweetID = try extractBYOKTweetID(from: response, secretsToRedact: secrets)
                return buildBYOKReceipt(rootTweetID: tweetID, detail: Self.singleLongPostDetail)
            }

            if Self.isLongPostLimitHTTPResponse(response, secretsToRedact: secrets) {
                return try await publishBYOKTweets(
                    tweetTexts: segments,
                    mediaIDs: mediaIDs,
                    clientID: clientID,
                    initialToken: currentToken,
                    detail: Self.threadDetail(segmentCount: segments.count, isFallback: true)
                )
            }

            try validateAPIResponse(response, secretsToRedact: secrets)
            return buildBYOKReceipt(rootTweetID: "", detail: Self.singleLongPostDetail)
        }
    }

    private func publishBYOKTweets(
        tweetTexts: [String],
        mediaIDs: [String],
        clientID: String,
        initialToken: String,
        detail: String?
    ) async throws -> PublishReceipt {
        var currentToken = initialToken
        var rootTweetID: String?
        var previousTweetID: String?

        for (index, segmentText) in tweetTexts.enumerated() {
            let stepMediaIDs = (index == 0) ? mediaIDs : []
            let tweetRequest = try buildTweetCreateRequest(
                text: segmentText,
                mediaIDs: stepMediaIDs,
                replyToTweetID: previousTweetID
            )

            let response: HTTPResponseData
            let secrets: [String]
            let updatedToken: String
            do {
                (response, secrets, updatedToken) = try await performAuthorizedRequestWithToken(
                    tweetRequest,
                    initialToken: currentToken,
                    clientID: clientID
                )
                currentToken = updatedToken
                try validateAPIResponse(response, secretsToRedact: secrets)
            } catch let adapterError as AdapterError where index > 0 {
                throw Self.annotateThreadStepFailure(
                    adapterError,
                    failedStep: index + 1,
                    totalSteps: tweetTexts.count,
                    secretsToRedact: [currentToken]
                )
            }

            let tweetID: String
            do {
                tweetID = try extractBYOKTweetID(from: response, secretsToRedact: secrets)
            } catch let baseError as AdapterError where index > 0 {
                throw Self.annotateThreadStepFailure(
                    baseError,
                    failedStep: index + 1,
                    totalSteps: tweetTexts.count,
                    secretsToRedact: secrets
                )
            }

            if rootTweetID == nil {
                rootTweetID = tweetID
            }
            previousTweetID = tweetID
        }

        return buildBYOKReceipt(rootTweetID: rootTweetID ?? "", detail: detail)
    }

    private func extractBYOKTweetID(from response: HTTPResponseData, secretsToRedact: [String]) throws -> String {
        guard let decoded = try? JSONDecoder().decode(TweetCreateResponse.self, from: response.body),
              let tweetID = decoded.data?.id.trimmingCharacters(in: .whitespacesAndNewlines),
              !tweetID.isEmpty
        else {
            let snippet = XHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: secretsToRedact)
            throw AdapterError.serverError(
                statusCode: response.statusCode,
                bodySnippet: snippet.isEmpty ? "X 发帖响应缺少 data.id 字段。" : snippet
            )
        }
        return tweetID
    }

    private func buildBYOKReceipt(rootTweetID: String, detail: String?) -> PublishReceipt {
        let encodedID = rootTweetID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rootTweetID
        let remoteURL = URL(string: "https://x.com/i/web/status/\(encodedID)")
        return PublishReceipt(
            destinationID: id,
            status: .published(remoteURL: remoteURL),
            finishedAt: dateProvider.now,
            detail: detail
        )
    }

    private func uploadMedia(
        _ image: AttachmentImage,
        clientID: String,
        accessToken: String
    ) async throws -> (mediaID: String, latestToken: String) {
        let fileData: Data
        do {
            fileData = try Data(contentsOf: image.localURL)
        } catch {
            throw AdapterError.mediaUploadFailed(
                reason: "无法读取图片文件 '\(image.localURL.lastPathComponent)'：\(error.localizedDescription)"
            )
        }

        let boundary = "QuickRouteXBoundary-\(UUID().uuidString)"
        let fileName = image.localURL.lastPathComponent.isEmpty ? "image.png" : image.localURL.lastPathComponent
        let mimeType = image.mimeType.isEmpty ? "application/octet-stream" : image.mimeType
        let bodyData = Self.buildMultipartMediaBody(
            boundary: boundary,
            fileName: fileName,
            mimeType: mimeType,
            fileData: fileData
        )

        var request = URLRequest(url: Self.mediaUploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = bodyData

        let response: HTTPResponseData
        let secrets: [String]
        let latestToken: String
        do {
            (response, secrets, latestToken) = try await performAuthorizedRequestWithToken(
                request,
                initialToken: accessToken,
                clientID: clientID
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AdapterError {
            if case .unauthorized = error {
                throw error
            }
            if case .mediaUploadFailed = error {
                throw error
            }
            throw AdapterError.mediaUploadFailed(
                reason: XHTTPHelpers.sanitize(
                    error.errorDescription ?? error.localizedDescription,
                    secretsToRedact: [accessToken]
                )
            )
        } catch {
            throw AdapterError.mediaUploadFailed(
                reason: XHTTPHelpers.sanitize(error.localizedDescription, secretsToRedact: [accessToken])
            )
        }

        guard (200...299).contains(response.statusCode) else {
            let detail = XHTTPHelpers.extractErrorDetail(from: response.body, secretsToRedact: secrets)
            let reason = detail.isEmpty
                ? "X 媒体上传失败（HTTP \(response.statusCode)）。"
                : detail
            throw AdapterError.mediaUploadFailed(reason: reason)
        }

        let mediaID = try Self.extractMediaID(from: response.body, secretsToRedact: secrets)
        return (mediaID, latestToken)
    }

    private func buildTweetCreateRequest(
        text: String,
        mediaIDs: [String],
        replyToTweetID: String? = nil
    ) throws -> URLRequest {
        var request = URLRequest(url: Self.tweetsURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let textPayload = text.isEmpty && !mediaIDs.isEmpty ? nil : text
        let mediaPayload = mediaIDs.isEmpty ? nil : TweetCreateBody.Media(mediaIDs: mediaIDs)
        let replyPayload = replyToTweetID.map { TweetCreateBody.Reply(inReplyToTweetID: $0) }
        let body = TweetCreateBody(text: textPayload, media: mediaPayload, reply: replyPayload)

        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw AdapterError.encodingError(reason: "X 发帖请求 JSON 编码失败：\(error.localizedDescription)")
        }
        return request
    }

    private func performAuthorizedRequest(
        _ baseRequest: URLRequest,
        initialToken: String,
        clientID: String
    ) async throws -> (response: HTTPResponseData, secrets: [String]) {
        let (response, secrets, _) = try await performAuthorizedRequestWithToken(
            baseRequest,
            initialToken: initialToken,
            clientID: clientID
        )
        return (response, secrets)
    }

    private func performAuthorizedRequestWithToken(
        _ baseRequest: URLRequest,
        initialToken: String,
        clientID: String
    ) async throws -> (response: HTTPResponseData, secrets: [String], effectiveToken: String) {
        var secrets = [initialToken]
        var request = baseRequest
        request.setValue("Bearer \(initialToken)", forHTTPHeaderField: "Authorization")

        let firstResponse = try await XHTTPHelpers.send(
            request,
            via: httpTransport,
            secretsToRedact: secrets
        )

        guard firstResponse.statusCode == 401 else {
            return (firstResponse, secrets, initialToken)
        }

        let newToken = try await tokenRefreshCoordinator.refreshAccessToken(
            failedToken: initialToken,
            clientID: clientID,
            keychain: keychain,
            httpTransport: httpTransport,
            accessTokenKeychainKey: accessTokenKeychainKey,
            refreshTokenKeychainKey: refreshTokenKeychainKey
        )
        secrets.append(newToken)

        var retryRequest = baseRequest
        retryRequest.setValue("Bearer \(newToken)", forHTTPHeaderField: "Authorization")
        let retryResponse = try await XHTTPHelpers.send(
            retryRequest,
            via: httpTransport,
            secretsToRedact: secrets
        )

        if retryResponse.statusCode == 401 {
            let detail = XHTTPHelpers.extractErrorDetail(from: retryResponse.body, secretsToRedact: secrets)
            throw AdapterError.unauthorized(
                message: detail.isEmpty ? "刷新 Token 后鉴权仍然失败，请重新授权。" : detail
            )
        }

        return (retryResponse, secrets, newToken)
    }

    private func validateAPIResponse(_ response: HTTPResponseData, secretsToRedact: [String]) throws {
        guard !(200...299).contains(response.statusCode) else {
            return
        }

        let detail = XHTTPHelpers.extractErrorDetail(from: response.body, secretsToRedact: secretsToRedact)

        if response.statusCode == 401 {
            throw AdapterError.unauthorized(
                message: detail.isEmpty ? "X 身份鉴权失败或 Token 已失效。" : detail
            )
        }

        if response.statusCode == 429 {
            let retryAfter = Self.parseRetryAfterSeconds(from: response.headers)
            let message = detail.isEmpty ? "触发 X API 速率限制。" : detail
            throw AdapterError.rateLimited(retryAfterSeconds: retryAfter, message: message)
        }

        throw AdapterError.serverError(statusCode: response.statusCode, bodySnippet: detail)
    }

    // MARK: - Mode C: Typefully API v2

    /// 分页拉取 Typefully API v2 可用 Social Set 列表（使用配置中 Keychain 键对应的 API Key）。
    public func fetchTypefullySocialSets() async throws -> [TypefullySocialSetOption] {
        guard config.kind == .x, case let .x(settings) = config.settings else {
            throw AdapterError.invalidConfiguration(reason: "出口配置类型与 X 适配器不匹配。")
        }

        let keychainKey = settings.typefullyAPIKeyKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keychainKey.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "Typefully API Key Keychain 键名不能为空。")
        }

        let apiKey = try keychain.get(forKey: keychainKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !apiKey.isEmpty else {
            throw AdapterError.missingCredential(key: keychainKey)
        }

        return try await Self.fetchTypefullySocialSets(apiKey: apiKey, httpTransport: httpTransport)
    }

    /// 使用指定 API Key 分页拉取 Typefully API v2 可用 Social Set 列表（自动沿 `next` 翻页并去重）。
    public static func fetchTypefullySocialSets(
        apiKey: String,
        httpTransport: any HTTPTransport
    ) async throws -> [TypefullySocialSetOption] {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw AdapterError.missingCredential(key: XDestinationSettings.defaultTypefullyAPIKeyKeychainKey)
        }

        let maxPages = 50
        var nextURL: URL? = typefullyAPIBaseURL.appendingPathComponent("social-sets")
        var visitedURLs = Set<String>()
        var seenIDs = Set<String>()
        var collected: [TypefullySocialSetOption] = []

        for _ in 0..<maxPages {
            guard let currentURL = nextURL else {
                break
            }
            if !visitedURLs.insert(currentURL.absoluteString).inserted {
                break
            }

            var request = URLRequest(url: currentURL)
            request.httpMethod = "GET"
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")

            let response = try await XHTTPHelpers.send(request, via: httpTransport, secretsToRedact: [trimmedKey])
            try validateBearerAPIResponse(response, providerName: "Typefully", secretsToRedact: [trimmedKey])

            guard let decoded = try? JSONDecoder().decode(TypefullySocialSetsResponse.self, from: response.body) else {
                let snippet = XHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: [trimmedKey])
                throw AdapterError.serverError(
                    statusCode: response.statusCode,
                    bodySnippet: snippet.isEmpty ? "Typefully Social Sets 响应解析失败。" : snippet
                )
            }

            for item in decoded.results ?? [] {
                let option = TypefullySocialSetOption(
                    id: item.id,
                    username: item.username,
                    name: item.name
                )
                guard !option.id.isEmpty, seenIDs.insert(option.id).inserted else {
                    continue
                }
                collected.append(option)
            }

            nextURL = try resolveTypefullyNextURL(
                decoded.next,
                currentURL: currentURL,
                statusCode: response.statusCode
            )
        }

        return collected
    }

    /// 当仅存在唯一可用 Typefully Social Set 时返回应自动选中的 ID。
    public static func preferredAutoSelectedSocialSetID(
        from options: [TypefullySocialSetOption],
        currentID: String,
        replaceUnmatched: Bool = false
    ) -> String? {
        guard options.count == 1 else {
            return nil
        }
        let candidateID = options[0].id
        let trimmedCurrent = currentID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedCurrent.isEmpty {
            return candidateID
        }
        if replaceUnmatched && !options.contains(where: { $0.id == trimmedCurrent }) {
            return candidateID
        }
        return nil
    }

    private static func resolveTypefullyNextURL(
        _ rawNext: String?,
        currentURL: URL,
        statusCode: Int
    ) throws -> URL? {
        guard let trimmed = rawNext?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }

        guard let resolved = URL(string: trimmed, relativeTo: currentURL)?.absoluteURL,
              let scheme = resolved.scheme?.lowercased(),
              scheme == "https" || scheme == "http"
        else {
            throw AdapterError.serverError(
                statusCode: statusCode,
                bodySnippet: "Typefully 分页链接格式无效。"
            )
        }

        let expectedHost = typefullyAPIBaseURL.host?.lowercased()
        guard resolved.host?.lowercased() == expectedHost else {
            throw AdapterError.serverError(
                statusCode: statusCode,
                bodySnippet: "Typefully 分页链接指向非受信任域名，已中止后续请求。"
            )
        }
        return resolved
    }

    private func testTypefullyConnection(socialSetID: String, apiKey: String) async throws -> String {
        let options = try await Self.fetchTypefullySocialSets(apiKey: apiKey, httpTransport: httpTransport)
        if let matched = options.first(where: { $0.id == socialSetID }) {
            return "Typefully 连接成功（Social Set: \(matched.displayLabel)）。"
        }

        throw AdapterError.invalidConfiguration(
            reason: "未在当前 Typefully 账号下找到 Social Set ID：\(socialSetID)，请检查 ID 是否正确。"
        )
    }

    private func sendViaTypefully(
        payload: CapturePayload,
        socialSetID: String,
        publishMode: XDestinationSettings.TypefullyPublishMode,
        apiKey: String,
        longPostStrategy: XDestinationSettings.LongPostStrategy
    ) async throws -> PublishReceipt {
        var mediaIDs: [String] = []
        if !payload.images.isEmpty {
            mediaIDs.reserveCapacity(payload.images.count)
            for (index, image) in payload.images.enumerated() {
                let mediaID = try await uploadTypefullyMedia(
                    image,
                    index: index,
                    socialSetID: socialSetID,
                    apiKey: apiKey
                )
                mediaIDs.append(mediaID)
            }
        }

        let segments = Self.threadSegments(for: payload.text)
        guard segments.count > 1 else {
            let singleText = segments.isEmpty ? [payload.text] : segments
            let response = try await sendTypefullyDraftRequest(
                postTexts: singleText,
                mediaIDs: mediaIDs,
                socialSetID: socialSetID,
                publishMode: publishMode,
                apiKey: apiKey
            )
            try Self.validateBearerAPIResponse(response, providerName: "Typefully", secretsToRedact: [apiKey])
            return try parseTypefullyDraftReceipt(from: response, apiKey: apiKey, detail: nil)
        }

        switch longPostStrategy {
        case .autoSplitThread:
            let response = try await sendTypefullyDraftRequest(
                postTexts: segments,
                mediaIDs: mediaIDs,
                socialSetID: socialSetID,
                publishMode: publishMode,
                apiKey: apiKey
            )
            try Self.validateBearerAPIResponse(response, providerName: "Typefully", secretsToRedact: [apiKey])
            return try parseTypefullyDraftReceipt(
                from: response,
                apiKey: apiKey,
                detail: Self.threadDetail(segmentCount: segments.count, isFallback: false)
            )
        case .singlePostOnly:
            let response = try await sendTypefullyDraftRequest(
                postTexts: [payload.text],
                mediaIDs: mediaIDs,
                socialSetID: socialSetID,
                publishMode: publishMode,
                apiKey: apiKey
            )
            try Self.validateBearerAPIResponse(response, providerName: "Typefully", secretsToRedact: [apiKey])
            return try parseTypefullyDraftReceipt(
                from: response,
                apiKey: apiKey,
                detail: Self.singleLongPostDetail
            )
        case .singlePostWithThreadFallback:
            let singleResponse = try await sendTypefullyDraftRequest(
                postTexts: [payload.text],
                mediaIDs: mediaIDs,
                socialSetID: socialSetID,
                publishMode: publishMode,
                apiKey: apiKey
            )
            if (200...299).contains(singleResponse.statusCode) {
                return try parseTypefullyDraftReceipt(
                    from: singleResponse,
                    apiKey: apiKey,
                    detail: Self.singleLongPostDetail
                )
            }
            if Self.isLongPostLimitHTTPResponse(singleResponse, secretsToRedact: [apiKey]) {
                let fallbackResponse = try await sendTypefullyDraftRequest(
                    postTexts: segments,
                    mediaIDs: mediaIDs,
                    socialSetID: socialSetID,
                    publishMode: publishMode,
                    apiKey: apiKey
                )
                try Self.validateBearerAPIResponse(fallbackResponse, providerName: "Typefully", secretsToRedact: [apiKey])
                return try parseTypefullyDraftReceipt(
                    from: fallbackResponse,
                    apiKey: apiKey,
                    detail: Self.threadDetail(segmentCount: segments.count, isFallback: true)
                )
            }
            try Self.validateBearerAPIResponse(singleResponse, providerName: "Typefully", secretsToRedact: [apiKey])
            return try parseTypefullyDraftReceipt(from: singleResponse, apiKey: apiKey, detail: Self.singleLongPostDetail)
        }
    }

    private func sendTypefullyDraftRequest(
        postTexts: [String],
        mediaIDs: [String],
        socialSetID: String,
        publishMode: XDestinationSettings.TypefullyPublishMode,
        apiKey: String
    ) async throws -> HTTPResponseData {
        let draftURL = try typefullySocialSetURL(socialSetID: socialSetID, trailingPathComponents: ["drafts"])
        var request = URLRequest(url: draftURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let publishAtValue: String? = switch publishMode {
        case .now:
            "now"
        case .nextFreeSlot:
            "next-free-slot"
        case .draft:
            nil
        }

        let posts = postTexts.enumerated().map { index, postText in
            TypefullyDraftCreateRequest.Platforms.XPlatform.Post(
                text: postText,
                mediaIDs: (index == 0 && !mediaIDs.isEmpty) ? mediaIDs : nil
            )
        }

        let body = TypefullyDraftCreateRequest(
            platforms: .init(
                x: .init(
                    enabled: true,
                    posts: posts
                )
            ),
            publishAt: publishAtValue
        )

        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw AdapterError.encodingError(reason: "Typefully 发帖请求 JSON 编码失败：\(error.localizedDescription)")
        }

        return try await XHTTPHelpers.send(request, via: httpTransport, secretsToRedact: [apiKey])
    }

    private func parseTypefullyDraftReceipt(
        from response: HTTPResponseData,
        apiKey: String,
        detail: String?
    ) throws -> PublishReceipt {
        guard let decoded = try? JSONDecoder().decode(TypefullyDraftCreateResponse.self, from: response.body),
              decoded.id != nil || decoded.xPublishedURL != nil || decoded.shareURL != nil || decoded.privateURL != nil
        else {
            let snippet = XHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: [apiKey])
            throw AdapterError.serverError(
                statusCode: response.statusCode,
                bodySnippet: snippet.isEmpty ? "Typefully 发帖响应格式无效。" : snippet
            )
        }

        let remoteURL = [decoded.xPublishedURL, decoded.shareURL, decoded.privateURL]
            .compactMap { candidate -> URL? in
                guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !trimmed.isEmpty
                else {
                    return nil
                }
                return URL(string: trimmed)
            }
            .first

        return PublishReceipt(
            destinationID: id,
            status: .published(remoteURL: remoteURL),
            finishedAt: dateProvider.now,
            detail: detail
        )
    }

    private func uploadTypefullyMedia(
        _ image: AttachmentImage,
        index: Int,
        socialSetID: String,
        apiKey: String
    ) async throws -> String {
        let fileData: Data
        do {
            fileData = try Data(contentsOf: image.localURL)
        } catch {
            throw AdapterError.mediaUploadFailed(
                reason: "无法读取图片文件 '\(image.localURL.lastPathComponent)'：\(error.localizedDescription)"
            )
        }

        let initURL = try typefullySocialSetURL(
            socialSetID: socialSetID,
            trailingPathComponents: ["media", "upload"]
        )
        var initRequest = URLRequest(url: initURL)
        initRequest.httpMethod = "POST"
        initRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        initRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        initRequest.setValue("application/json", forHTTPHeaderField: "Accept")

        let safeFileName = Self.typefullySafeFileName(for: image.localURL, index: index, mimeType: image.mimeType)
        do {
            initRequest.httpBody = try JSONEncoder().encode(TypefullyMediaUploadInitRequest(fileName: safeFileName))
        } catch {
            throw AdapterError.encodingError(reason: "Typefully 媒体上传初始化编码失败：\(error.localizedDescription)")
        }

        let initResponse = try await sendTypefullyMediaStep(initRequest, apiKey: apiKey)
        if initResponse.statusCode == 401 || initResponse.statusCode == 403 {
            let detail = XHTTPHelpers.extractErrorDetail(from: initResponse.body, secretsToRedact: [apiKey])
            throw AdapterError.unauthorized(
                message: detail.isEmpty ? "Typefully API Key 无效或权限不足。" : detail
            )
        }
        guard (200...299).contains(initResponse.statusCode) else {
            let detail = XHTTPHelpers.extractErrorDetail(from: initResponse.body, secretsToRedact: [apiKey])
            throw AdapterError.mediaUploadFailed(
                reason: detail.isEmpty ? "Typefully 初始化媒体上传失败（HTTP \(initResponse.statusCode)）。" : detail
            )
        }

        guard let initPayload = try? JSONDecoder().decode(TypefullyMediaUploadInitResponse.self, from: initResponse.body),
              !initPayload.mediaID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let presignedURL = URL(string: initPayload.uploadURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = presignedURL.scheme?.lowercased(),
              scheme == "https" || scheme == "http"
        else {
            let snippet = XHTTPHelpers.sanitizeRawBody(initResponse.body, secretsToRedact: [apiKey])
            throw AdapterError.mediaUploadFailed(
                reason: snippet.isEmpty ? "Typefully 媒体上传响应缺少 media_id 或 upload_url。" : snippet
            )
        }

        // Pre-signed S3 PUT must NOT include Authorization or extra Content-Type headers.
        var putRequest = URLRequest(url: presignedURL)
        putRequest.httpMethod = "PUT"
        putRequest.httpBody = fileData

        let putResponse = try await sendTypefullyMediaStep(putRequest, apiKey: apiKey)
        guard (200...299).contains(putResponse.statusCode) else {
            let detail = XHTTPHelpers.extractErrorDetail(from: putResponse.body, secretsToRedact: [apiKey])
            throw AdapterError.mediaUploadFailed(
                reason: detail.isEmpty ? "Typefully 图片文件 PUT 上传失败（HTTP \(putResponse.statusCode)）。" : detail
            )
        }

        return initPayload.mediaID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func sendTypefullyMediaStep(_ request: URLRequest, apiKey: String) async throws -> HTTPResponseData {
        do {
            return try await XHTTPHelpers.send(request, via: httpTransport, secretsToRedact: [apiKey])
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AdapterError {
            if case .unauthorized = error {
                throw error
            }
            if case .mediaUploadFailed = error {
                throw error
            }
            if case .networkTimeout = error {
                throw error
            }
            throw AdapterError.mediaUploadFailed(
                reason: XHTTPHelpers.sanitize(error.errorDescription ?? error.localizedDescription, secretsToRedact: [apiKey])
            )
        } catch {
            throw AdapterError.mediaUploadFailed(
                reason: XHTTPHelpers.sanitize(error.localizedDescription, secretsToRedact: [apiKey])
            )
        }
    }

    private func typefullySocialSetURL(socialSetID: String, trailingPathComponents: [String]) throws -> URL {
        let trimmed = socialSetID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encodedID = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        else {
            throw AdapterError.invalidConfiguration(reason: "Typefully Social Set ID 无效。")
        }
        var url = Self.typefullyAPIBaseURL
            .appendingPathComponent("social-sets")
            .appendingPathComponent(encodedID)
        for component in trailingPathComponents {
            url = url.appendingPathComponent(component)
        }
        return url
    }

    private static func typefullySafeFileName(for fileURL: URL, index: Int, mimeType: String) -> String {
        let ext = fileURL.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let resolvedExt: String
        if ext.range(of: "^[a-z0-9]{2,5}$", options: .regularExpression) != nil {
            resolvedExt = ext
        } else if mimeType.lowercased().contains("jpeg") || mimeType.lowercased().contains("jpg") {
            resolvedExt = "jpg"
        } else if mimeType.lowercased().contains("webp") {
            resolvedExt = "webp"
        } else if mimeType.lowercased().contains("gif") {
            resolvedExt = "gif"
        } else {
            resolvedExt = "png"
        }

        let base = fileURL.deletingPathExtension().lastPathComponent
        let asciiBase = base.map { ch -> Character in
            if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-") {
                return ch
            }
            return "-"
        }
        let cleaned = String(asciiBase)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let finalBase = cleaned.isEmpty ? "image-\(index + 1)" : cleaned
        return "\(finalBase).\(resolvedExt)"
    }

    // MARK: - Mode D: Buffer GraphQL API

    /// 拉取 Buffer 账号下所有组织及其可用渠道列表（自动去重并置顶 X/`twitter` 渠道）。
    public func fetchBufferChannels() async throws -> [BufferChannelOption] {
        guard config.kind == .x, case let .x(settings) = config.settings else {
            throw AdapterError.invalidConfiguration(reason: "出口配置类型与 X 适配器不匹配。")
        }

        let keychainKey = settings.bufferAPIKeyKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keychainKey.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "Buffer API Key Keychain 键名不能为空。")
        }

        let apiKey = try keychain.get(forKey: keychainKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !apiKey.isEmpty else {
            throw AdapterError.missingCredential(key: keychainKey)
        }

        return try await Self.fetchBufferChannels(apiKey: apiKey, httpTransport: httpTransport)
    }

    /// 使用指定 API Key 查询 Buffer 组织与渠道列表，自动去重并将 X（`twitter`/`x`）渠道置顶排序。
    public static func fetchBufferChannels(
        apiKey: String,
        httpTransport: any HTTPTransport
    ) async throws -> [BufferChannelOption] {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw AdapterError.missingCredential(key: XDestinationSettings.defaultBufferAPIKeyKeychainKey)
        }

        let orgsQuery = """
        query QuickRouteBufferOrganizations {
          account {
            id
            organizations {
              id
              name
            }
          }
        }
        """
        let orgResponse = try await sendBufferGraphQL(
            query: orgsQuery,
            variables: nil,
            apiKey: trimmedKey,
            via: httpTransport
        )

        guard let decodedOrgs = try? JSONDecoder().decode(BufferOrganizationsResponse.self, from: orgResponse.body) else {
            let snippet = XHTTPHelpers.sanitizeRawBody(orgResponse.body, secretsToRedact: [trimmedKey])
            throw AdapterError.serverError(
                statusCode: orgResponse.statusCode,
                bodySnippet: snippet.isEmpty ? "Buffer 组织列表响应解析失败。" : snippet
            )
        }
        if let errors = decodedOrgs.errors, !errors.isEmpty {
            throw mapBufferGraphQLErrors(errors, statusCode: orgResponse.statusCode, apiKey: trimmedKey)
        }

        let organizations = decodedOrgs.data?.account?.organizations ?? []
        var seenChannelIDs = Set<String>()
        var collected: [BufferChannelOption] = []

        for org in organizations {
            let orgChannels: [BufferChannel]
            if let inlineChannels = org.channels {
                orgChannels = inlineChannels
            } else {
                let channelsQuery = """
                query QuickRouteBufferChannels($organizationId: OrganizationId!) {
                  channels(input: { organizationId: $organizationId }) {
                    id
                    name
                    displayName
                    service
                  }
                }
                """
                let chResponse = try await sendBufferGraphQL(
                    query: channelsQuery,
                    variables: ["organizationId": org.id],
                    apiKey: trimmedKey,
                    via: httpTransport
                )
                guard let decodedChannels = try? JSONDecoder().decode(BufferChannelsResponse.self, from: chResponse.body) else {
                    let snippet = XHTTPHelpers.sanitizeRawBody(chResponse.body, secretsToRedact: [trimmedKey])
                    throw AdapterError.serverError(
                        statusCode: chResponse.statusCode,
                        bodySnippet: snippet.isEmpty ? "Buffer 通道列表响应解析失败。" : snippet
                    )
                }
                if let errors = decodedChannels.errors, !errors.isEmpty {
                    throw mapBufferGraphQLErrors(errors, statusCode: chResponse.statusCode, apiKey: trimmedKey)
                }
                orgChannels = decodedChannels.data?.channels ?? []
            }

            for channel in orgChannels {
                let option = BufferChannelOption(
                    id: channel.id,
                    name: channel.name,
                    displayName: channel.displayName,
                    service: channel.service,
                    organizationName: org.name
                )
                guard !option.id.isEmpty, seenChannelIDs.insert(option.id).inserted else {
                    continue
                }
                collected.append(option)
            }
        }

        // Stable partition: pin X (`twitter` / `x`) channels before other platforms.
        let xChannels = collected.filter(\.isXChannel)
        let otherChannels = collected.filter { !$0.isXChannel }
        return xChannels + otherChannels
    }

    /// 当仅存在唯一可用渠道或唯一可用 X 渠道时返回应自动选中的 ID。
    public static func preferredAutoSelectedBufferChannelID(
        from options: [BufferChannelOption],
        currentID: String,
        replaceUnmatched: Bool = false
    ) -> String? {
        let candidateID: String?
        if options.count == 1 {
            candidateID = options[0].id
        } else {
            let xChannels = options.filter(\.isXChannel)
            candidateID = (xChannels.count == 1) ? xChannels[0].id : nil
        }

        guard let candidateID else {
            return nil
        }

        let trimmedCurrent = currentID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedCurrent.isEmpty {
            return candidateID
        }
        if replaceUnmatched && !options.contains(where: { $0.id == trimmedCurrent }) {
            return candidateID
        }
        return nil
    }

    private func testBufferConnection(channelID: String, apiKey: String) async throws -> String {
        let allChannels = try await Self.fetchBufferChannels(apiKey: apiKey, httpTransport: httpTransport)

        if let matched = allChannels.first(where: { $0.id == channelID }) {
            let service = matched.service ?? ""
            if service.isEmpty {
                return "Buffer 连接成功（通道：\(matched.primaryLabel)）。"
            }
            return "Buffer 连接成功（通道：\(matched.primaryLabel)，平台：\(service)）。"
        }

        throw AdapterError.invalidConfiguration(
            reason: "未在当前 Buffer 账号下找到 Channel ID：\(channelID)，请检查 Channel ID 是否正确。"
        )
    }

    private func sendViaBuffer(
        payload: CapturePayload,
        channelID: String,
        publishMode: XDestinationSettings.BufferPublishMode,
        apiKey: String,
        longPostStrategy: XDestinationSettings.LongPostStrategy
    ) async throws -> PublishReceipt {
        var assetInputs: [[String: [String: String]]] = []
        var warningMessage: String?

        if !payload.images.isEmpty {
            if mediaHost.isConfigured {
                assetInputs.reserveCapacity(payload.images.count)
                for image in payload.images {
                    let remoteURL: URL
                    do {
                        remoteURL = try await mediaHost.uploadImage(at: image.localURL, mimeType: image.mimeType)
                    } catch let error as AdapterError {
                        throw error
                    } catch {
                        throw AdapterError.mediaUploadFailed(
                            reason: XHTTPHelpers.sanitize(error.localizedDescription, secretsToRedact: [apiKey])
                        )
                    }
                    guard remoteURL.scheme?.lowercased() == "https" else {
                        throw AdapterError.mediaUploadFailed(
                            reason: "Buffer API 仅支持公开 HTTPS 图片 URL（图床返回：\(remoteURL.scheme ?? "unknown")）。"
                        )
                    }
                    assetInputs.append(["image": ["url": remoteURL.absoluteString]])
                }
            } else {
                let hasText = !payload.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                guard hasText else {
                    throw AdapterError.mediaUploadFailed(
                        reason: "Buffer API 仅支持公开 HTTPS 图片 URL，纯图片内容在未配置可用图床时无法发送，请补充文字说明或配置外部图床。"
                    )
                }
                warningMessage = "Buffer 暂不支持直接上传本地图片（且外部图床未配置），已仅发送文字内容（\(payload.images.count) 张图片未上传）。"
            }
        }

        let segments = Self.threadSegments(for: payload.text)
        guard segments.count > 1 else {
            let response = try await sendBufferCreatePostRequest(
                fullText: payload.text,
                threadSegments: nil,
                assetInputs: assetInputs,
                channelID: channelID,
                publishMode: publishMode,
                apiKey: apiKey
            )
            return try handleBufferCreatePostResponse(
                response,
                apiKey: apiKey,
                allowLongPostFallback: false,
                warningMessage: warningMessage,
                detail: nil
            )!
        }

        switch longPostStrategy {
        case .autoSplitThread:
            let response = try await sendBufferCreatePostRequest(
                fullText: payload.text,
                threadSegments: segments,
                assetInputs: assetInputs,
                channelID: channelID,
                publishMode: publishMode,
                apiKey: apiKey
            )
            return try handleBufferCreatePostResponse(
                response,
                apiKey: apiKey,
                allowLongPostFallback: false,
                warningMessage: warningMessage,
                detail: Self.threadDetail(segmentCount: segments.count, isFallback: false)
            )!
        case .singlePostOnly:
            let response = try await sendBufferCreatePostRequest(
                fullText: payload.text,
                threadSegments: nil,
                assetInputs: assetInputs,
                channelID: channelID,
                publishMode: publishMode,
                apiKey: apiKey
            )
            return try handleBufferCreatePostResponse(
                response,
                apiKey: apiKey,
                allowLongPostFallback: false,
                warningMessage: warningMessage,
                detail: Self.singleLongPostDetail
            )!
        case .singlePostWithThreadFallback:
            let singleResponse = try await sendBufferCreatePostRequest(
                fullText: payload.text,
                threadSegments: nil,
                assetInputs: assetInputs,
                channelID: channelID,
                publishMode: publishMode,
                apiKey: apiKey
            )
            if let receipt = try handleBufferCreatePostResponse(
                singleResponse,
                apiKey: apiKey,
                allowLongPostFallback: true,
                warningMessage: warningMessage,
                detail: Self.singleLongPostDetail
            ) {
                return receipt
            }

            let fallbackResponse = try await sendBufferCreatePostRequest(
                fullText: payload.text,
                threadSegments: segments,
                assetInputs: assetInputs,
                channelID: channelID,
                publishMode: publishMode,
                apiKey: apiKey
            )
            return try handleBufferCreatePostResponse(
                fallbackResponse,
                apiKey: apiKey,
                allowLongPostFallback: false,
                warningMessage: warningMessage,
                detail: Self.threadDetail(segmentCount: segments.count, isFallback: true)
            )!
        }
    }

    private func sendBufferCreatePostRequest(
        fullText: String,
        threadSegments: [String]?,
        assetInputs: [[String: [String: String]]],
        channelID: String,
        publishMode: XDestinationSettings.BufferPublishMode,
        apiKey: String
    ) async throws -> HTTPResponseData {
        let mutation = """
        mutation QuickRouteCreatePost($input: CreatePostInput!) {
          createPost(input: $input) {
            __typename
            ... on PostActionSuccess {
              post {
                id
                status
              }
            }
            ... on MutationError {
              message
            }
          }
        }
        """

        var input: [String: Any] = [
            "channelId": channelID,
            "schedulingType": "automatic",
            "mode": publishMode.rawValue
        ]
        if let threadSegments, threadSegments.count > 1 {
            let threadItems: [[String: Any]] = threadSegments.enumerated().map { index, segmentText in
                var item: [String: Any] = ["text": segmentText]
                if index == 0, !assetInputs.isEmpty {
                    item["assets"] = assetInputs
                }
                return item
            }
            // Buffer GraphQL API requires top-level `text` to match the first item in `metadata.twitter.thread`.
            input["text"] = threadSegments[0]
            input["metadata"] = [
                "twitter": [
                    "thread": threadItems
                ]
            ]
        } else {
            if !(fullText.isEmpty && !assetInputs.isEmpty) {
                input["text"] = fullText
            }
            if !assetInputs.isEmpty {
                input["assets"] = assetInputs
            }
        }

        return try await Self.sendBufferGraphQLRaw(
            query: mutation,
            variables: ["input": input],
            apiKey: apiKey,
            via: httpTransport
        )
    }

    private func handleBufferCreatePostResponse(
        _ response: HTTPResponseData,
        apiKey: String,
        allowLongPostFallback: Bool,
        warningMessage: String?,
        detail: String?
    ) throws -> PublishReceipt? {
        if !(200...299).contains(response.statusCode) {
            if allowLongPostFallback && Self.isLongPostLimitHTTPResponse(response, secretsToRedact: [apiKey]) {
                return nil
            }
            try Self.validateBearerAPIResponse(response, providerName: "Buffer", secretsToRedact: [apiKey])
        }

        guard let decoded = try? JSONDecoder().decode(BufferCreatePostResponse.self, from: response.body) else {
            let snippet = XHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: [apiKey])
            throw AdapterError.serverError(
                statusCode: response.statusCode,
                bodySnippet: snippet.isEmpty ? "Buffer 发帖响应无法解析。" : snippet
            )
        }

        if let errors = decoded.errors, !errors.isEmpty {
            if allowLongPostFallback && !Self.isBufferAuthGraphQLError(errors) {
                let combinedErrors = errors
                    .compactMap { $0.message?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .joined(separator: "; ")
                if Self.isLongPostLimitMessage(combinedErrors) {
                    return nil
                }
            }
            throw Self.mapBufferGraphQLErrors(errors, statusCode: response.statusCode, apiKey: apiKey)
        }

        guard let createPost = decoded.data?.createPost else {
            let snippet = XHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: [apiKey])
            throw AdapterError.serverError(
                statusCode: response.statusCode,
                bodySnippet: snippet.isEmpty ? "Buffer 响应缺少 data.createPost。" : snippet
            )
        }

        if createPost.typename == "MutationError" || (createPost.post == nil && createPost.message != nil) {
            let rawMsg = createPost.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if allowLongPostFallback && Self.isLongPostLimitMessage(rawMsg) {
                return nil
            }
            let sanitized = XHTTPHelpers.sanitize(
                rawMsg.isEmpty ? "Buffer 创建帖子失败。" : rawMsg,
                secretsToRedact: [apiKey]
            )
            throw AdapterError.serverError(statusCode: response.statusCode, bodySnippet: sanitized)
        }

        guard let post = createPost.post,
              !post.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            let snippet = XHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: [apiKey])
            throw AdapterError.serverError(
                statusCode: response.statusCode,
                bodySnippet: snippet.isEmpty ? "Buffer 发帖未返回有效 post.id。" : snippet
            )
        }

        let status: PublishStatus = warningMessage.map { .warning(message: $0) } ?? .published(remoteURL: nil)
        return PublishReceipt(
            destinationID: id,
            status: status,
            finishedAt: dateProvider.now,
            detail: detail
        )
    }

    private static let singleLongPostDetail = "已以单条长文发布"

    private static func threadDetail(segmentCount: Int, isFallback: Bool) -> String {
        if isFallback {
            return "单条长文超出账号限制，已自动降级拆分为 \(segmentCount) 条 Thread 发布"
        }
        return "已自动拆分为 \(segmentCount) 条 Thread 发布"
    }

    private static func isLongPostLimitHTTPResponse(
        _ response: HTTPResponseData,
        secretsToRedact: [String]
    ) -> Bool {
        guard response.statusCode == 400 || response.statusCode == 403 || response.statusCode == 422 else {
            return false
        }
        let detail = XHTTPHelpers.extractErrorDetail(from: response.body, secretsToRedact: secretsToRedact)
        let raw = XHTTPHelpers.sanitizeRawBody(response.body, secretsToRedact: secretsToRedact)
        return isLongPostLimitMessage("\(detail)\n\(raw)")
    }

    private static func isLongPostLimitMessage(_ rawText: String) -> Bool {
        let lower = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else {
            return false
        }
        if lower.contains("duplicate content") || lower.contains("invalid api key") {
            return false
        }

        let has280Limit = lower.contains("280") && (
            lower.contains("char")
                || lower.contains("limit")
                || lower.contains("exceed")
                || lower.contains("long")
                || lower.contains("max")
                || lower.contains("length")
                || lower.contains("字符")
                || lower.contains("字数")
        )
        if has280Limit {
            return true
        }

        let explicitPhrases = [
            "too long",
            "character limit",
            "characters limit",
            "char limit",
            "text length",
            "tweet length",
            "post length",
            "max length",
            "maximum length",
            "exceeds the limit",
            "exceeded the limit",
            "exceeds maximum",
            "exceeded maximum",
            "must be at most",
            "longer tweets",
            "longer posts",
            "超出字数",
            "字数超限",
            "长度超限",
            "内容过长"
        ]
        if explicitPhrases.contains(where: { lower.contains($0) }) {
            return true
        }

        let mentionsPremium = lower.contains("x premium") || lower.contains("twitter blue") || lower.contains("premium")
        let mentionsLength = lower.contains("long") || lower.contains("char") || lower.contains("length") || lower.contains("limit")
        return mentionsPremium && mentionsLength
    }

    private static func isBufferAuthGraphQLError(_ errors: [BufferGraphQLErrorItem]) -> Bool {
        errors.contains { item in
            let code = item.extensions?.code?.uppercased() ?? ""
            if code == "UNAUTHENTICATED" || code == "UNAUTHORIZED" || code == "FORBIDDEN" {
                return true
            }
            let lowerMsg = item.message?.lowercased() ?? ""
            return lowerMsg.contains("unauthorized")
                || lowerMsg.contains("unauthenticated")
                || lowerMsg.contains("invalid token")
        }
    }

    private static func threadSegments(for text: String) -> [String] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        return XThreadSplitter.split(text)
    }

    private static func annotateThreadStepFailure(
        _ error: AdapterError,
        failedStep: Int,
        totalSteps: Int,
        secretsToRedact: [String]
    ) -> AdapterError {
        let prefix = "Thread 第 \(failedStep)/\(totalSteps) 条发送失败（前 \(failedStep - 1) 条已发布）："
        switch error {
        case let .unauthorized(message):
            return .unauthorized(message: XHTTPHelpers.sanitize(prefix + message, secretsToRedact: secretsToRedact))
        case let .rateLimited(retryAfterSeconds, message):
            return .rateLimited(
                retryAfterSeconds: retryAfterSeconds,
                message: XHTTPHelpers.sanitize(prefix + message, secretsToRedact: secretsToRedact)
            )
        case let .serverError(statusCode, bodySnippet):
            let detail = bodySnippet.isEmpty ? "HTTP \(statusCode)" : bodySnippet
            return .serverError(
                statusCode: statusCode,
                bodySnippet: XHTTPHelpers.sanitize(prefix + detail, secretsToRedact: secretsToRedact)
            )
        case .networkTimeout:
            return .serverError(statusCode: -1, bodySnippet: "\(prefix)网络请求超时。")
        default:
            let detail = error.errorDescription ?? error.localizedDescription
            return .serverError(
                statusCode: -1,
                bodySnippet: XHTTPHelpers.sanitize(prefix + detail, secretsToRedact: secretsToRedact)
            )
        }
    }

    private static func sendBufferGraphQL(
        query: String,
        variables: [String: Any]?,
        apiKey: String,
        via httpTransport: any HTTPTransport
    ) async throws -> HTTPResponseData {
        let response = try await sendBufferGraphQLRaw(
            query: query,
            variables: variables,
            apiKey: apiKey,
            via: httpTransport
        )
        try validateBearerAPIResponse(response, providerName: "Buffer", secretsToRedact: [apiKey])
        return response
    }

    private static func sendBufferGraphQLRaw(
        query: String,
        variables: [String: Any]?,
        apiKey: String,
        via httpTransport: any HTTPTransport
    ) async throws -> HTTPResponseData {
        var request = URLRequest(url: Self.bufferGraphQLURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        var payload: [String: Any] = ["query": query]
        if let variables {
            payload["variables"] = variables
        }
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        } catch {
            throw AdapterError.encodingError(reason: "Buffer GraphQL 请求 JSON 编码失败：\(error.localizedDescription)")
        }

        return try await XHTTPHelpers.send(request, via: httpTransport, secretsToRedact: [apiKey])
    }

    private static func mapBufferGraphQLErrors(
        _ errors: [BufferGraphQLErrorItem],
        statusCode: Int,
        apiKey: String
    ) -> AdapterError {
        let messages = errors
            .compactMap { $0.message?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let combined = XHTTPHelpers.sanitize(
            messages.isEmpty ? "Buffer GraphQL 返回错误。" : messages.joined(separator: "; "),
            secretsToRedact: [apiKey]
        )

        if isBufferAuthGraphQLError(errors) {
            return .unauthorized(message: combined)
        }
        return .serverError(statusCode: statusCode, bodySnippet: combined)
    }

    private static func validateBearerAPIResponse(
        _ response: HTTPResponseData,
        providerName: String,
        secretsToRedact: [String]
    ) throws {
        guard !(200...299).contains(response.statusCode) else {
            return
        }

        let detail = XHTTPHelpers.extractErrorDetail(from: response.body, secretsToRedact: secretsToRedact)

        if response.statusCode == 401 || response.statusCode == 403 {
            throw AdapterError.unauthorized(
                message: detail.isEmpty ? "\(providerName) API Key 无效或权限不足。" : detail
            )
        }

        if response.statusCode == 429 {
            let retryAfter = Self.parseRetryAfterSeconds(from: response.headers)
            let message = detail.isEmpty ? "触发 \(providerName) API 速率限制。" : detail
            throw AdapterError.rateLimited(retryAfterSeconds: retryAfter, message: message)
        }

        throw AdapterError.serverError(statusCode: response.statusCode, bodySnippet: detail)
    }

    // MARK: - Mode B: Web Intent Fallback

    private func sendViaWebIntent(payload: CapturePayload) throws -> PublishReceipt {
        let intentURL = try Self.buildWebIntentURL(text: payload.text)

        if let firstImage = payload.images.first {
            do {
                try clipboard.writeImage(at: firstImage.localURL)
            } catch let error as AdapterError {
                throw error
            } catch {
                throw AdapterError.handoffFailed(
                    reason: "无法将图片写入剪贴板：\(error.localizedDescription)"
                )
            }
        }

        guard workspace.open(intentURL) else {
            throw AdapterError.handoffFailed(reason: "无法打开默认浏览器以访问 X 网页发帖页面。")
        }

        let message: String
        if payload.images.isEmpty {
            message = "已打开 X 网页发帖框并预填正文。"
        } else if payload.images.count == 1 {
            message = "已将图片复制到剪贴板并打开 X 发帖页面，请在网页中粘贴（Cmd+V）图片。"
        } else {
            message = "已将首图复制到剪贴板并打开 X 发帖页面，请在网页中粘贴（共 \(payload.images.count) 张，网页 Intent 仅自动复制首图）。"
        }

        return PublishReceipt(
            destinationID: id,
            status: .handedOff(message: message),
            finishedAt: dateProvider.now
        )
    }

    static func buildWebIntentURL(text: String) throws -> URL {
        guard var components = URLComponents(string: webIntentBaseURL) else {
            throw AdapterError.encodingError(reason: "无法初始化 X Web Intent URL。")
        }
        if !text.isEmpty {
            components.queryItems = [URLQueryItem(name: "text", value: text)]
            if let encodedQuery = components.percentEncodedQuery {
                components.percentEncodedQuery = encodedQuery.replacingOccurrences(of: "+", with: "%2B")
            }
        }
        guard let url = components.url else {
            throw AdapterError.encodingError(reason: "无法构造编码后的 X Web Intent URL。")
        }
        return url
    }

    // MARK: - Multipart & Response Helpers

    private static func buildMultipartMediaBody(
        boundary: String,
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
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(
            Data("Content-Disposition: form-data; name=\"media\"; filename=\"\(safeFileName)\"\r\n".utf8)
        )
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(fileData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    private static func extractMediaID(from data: Data, secretsToRedact: [String]) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let snippet = XHTTPHelpers.sanitizeRawBody(data, secretsToRedact: secretsToRedact)
            throw AdapterError.mediaUploadFailed(
                reason: snippet.isEmpty ? "X 媒体上传返回了无法解析的响应。" : snippet
            )
        }

        if let dataDict = json["data"] as? [String: Any] {
            if let id = stringIdentifier(from: dataDict["id"]) {
                return id
            }
            if let id = stringIdentifier(from: dataDict["media_id"]) {
                return id
            }
        }

        if let id = stringIdentifier(from: json["media_id_string"]) {
            return id
        }
        if let id = stringIdentifier(from: json["media_id"]) {
            return id
        }

        let snippet = XHTTPHelpers.sanitizeRawBody(data, secretsToRedact: secretsToRedact)
        throw AdapterError.mediaUploadFailed(
            reason: snippet.isEmpty ? "X 媒体上传响应缺少 media_id。" : snippet
        )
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
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return Int(trimmed)
    }
}

// MARK: - Shared HTTP & Sanitization Helpers

private enum XHTTPHelpers {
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
            for key in ["title", "detail", "error", "error_description", "message"] {
                if let value = json[key] as? String {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty, !parts.contains(trimmed) {
                        parts.append(trimmed)
                    }
                }
            }
            if parts.isEmpty, let errors = json["errors"] as? [[String: Any]], let first = errors.first {
                for key in ["message", "detail", "title"] {
                    if let value = first[key] as? String {
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            parts.append(trimmed)
                        }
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
            targets.append("Bearer \(trimmed)")
        }

        for target in targets.sorted(by: { $0.count > $1.count }) {
            sanitized = sanitized.replacingOccurrences(of: target, with: redactedPlaceholder)
        }

        if let bearerRegex = try? NSRegularExpression(pattern: #"(?i)\bBearer\s+[A-Za-z0-9._~+/=-]+"#) {
            let range = NSRange(sanitized.startIndex..<sanitized.endIndex, in: sanitized)
            sanitized = bearerRegex.stringByReplacingMatches(
                in: sanitized,
                range: range,
                withTemplate: "Bearer \(redactedPlaceholder)"
            )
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
