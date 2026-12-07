import CryptoKit
import Foundation
import QuickRouteAdapters
import QuickRouteCore
import Testing

@Suite("XAdapter Tests")
struct XAdapterTests {
    private static let sampleClientID = "test-x-client-id"
    private static let sampleRedirectURI = "quickroute://oauth/x"
    private static let sampleAccessToken = "x-access-token-secret-12345"
    private static let sampleRefreshToken = "x-refresh-token-secret-67890"
    private static let refreshedAccessToken = "x-access-token-refreshed-99999"
    private static let refreshedRefreshToken = "x-refresh-token-refreshed-88888"
    private static let sampleTypefullyAPIKey = "typ_test_secret_api_key_abcdef"
    private static let sampleTypefullySocialSetID = "12345"
    private static let sampleBufferAPIKey = "buf_test_secret_api_key_xyz789"
    private static let sampleBufferChannelID = "65f1a2b3c4d5e6f708091011"

    // MARK: - Helpers

    private func makeConfig(
        id: UUID = UUID(),
        name: String = "X",
        kind: DestinationKind = .x,
        mode: XDestinationSettings.Mode = .oauth2PKCE,
        clientID: String = XAdapterTests.sampleClientID,
        oauthRedirectURI: String = XAdapterTests.sampleRedirectURI,
        typefullySocialSetID: String = XAdapterTests.sampleTypefullySocialSetID,
        typefullyPublishMode: XDestinationSettings.TypefullyPublishMode = .now,
        typefullyAPIKeyKeychainKey: String = XDestinationSettings.defaultTypefullyAPIKeyKeychainKey,
        bufferChannelID: String = XAdapterTests.sampleBufferChannelID,
        bufferPublishMode: XDestinationSettings.BufferPublishMode = .shareNow,
        bufferAPIKeyKeychainKey: String = XDestinationSettings.defaultBufferAPIKeyKeychainKey,
        longPostStrategy: XDestinationSettings.LongPostStrategy = .autoSplitThread
    ) -> DestinationConfig {
        DestinationConfig(
            id: id,
            kind: kind,
            name: name,
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 0,
            settings: .x(
                XDestinationSettings(
                    clientID: clientID,
                    mode: mode,
                    oauthRedirectURI: oauthRedirectURI,
                    typefullySocialSetID: typefullySocialSetID,
                    typefullyPublishMode: typefullyPublishMode,
                    typefullyAPIKeyKeychainKey: typefullyAPIKeyKeychainKey,
                    bufferChannelID: bufferChannelID,
                    bufferPublishMode: bufferPublishMode,
                    bufferAPIKeyKeychainKey: bufferAPIKeyKeychainKey,
                    longPostStrategy: longPostStrategy
                )
            )
        )
    }

    private func makeAdapter(
        config: DestinationConfig? = nil,
        mode: XDestinationSettings.Mode = .oauth2PKCE,
        clientID: String = XAdapterTests.sampleClientID,
        oauthRedirectURI: String = XAdapterTests.sampleRedirectURI,
        accessToken: String? = XAdapterTests.sampleAccessToken,
        refreshToken: String? = XAdapterTests.sampleRefreshToken,
        typefullySocialSetID: String = XAdapterTests.sampleTypefullySocialSetID,
        typefullyPublishMode: XDestinationSettings.TypefullyPublishMode = .now,
        typefullyAPIKeyKeychainKey: String = XDestinationSettings.defaultTypefullyAPIKeyKeychainKey,
        typefullyAPIKey: String? = XAdapterTests.sampleTypefullyAPIKey,
        bufferChannelID: String = XAdapterTests.sampleBufferChannelID,
        bufferPublishMode: XDestinationSettings.BufferPublishMode = .shareNow,
        bufferAPIKeyKeychainKey: String = XDestinationSettings.defaultBufferAPIKeyKeychainKey,
        bufferAPIKey: String? = XAdapterTests.sampleBufferAPIKey,
        longPostStrategy: XDestinationSettings.LongPostStrategy = .autoSplitThread,
        transport: MockHTTPTransport = MockHTTPTransport(),
        clipboard: MockClipboardService = MockClipboardService(),
        workspace: MockWorkspaceOpener = MockWorkspaceOpener(),
        mediaHost: MockMediaHost = MockMediaHost(isConfigured: false),
        dateProvider: FixedDateProvider = FixedDateProvider(),
        tokenRefreshCoordinator: XTokenRefreshCoordinator = XTokenRefreshCoordinator()
    ) throws -> (
        adapter: XAdapter,
        config: DestinationConfig,
        keychain: InMemoryKeychainStore,
        transport: MockHTTPTransport,
        clipboard: MockClipboardService,
        workspace: MockWorkspaceOpener,
        mediaHost: MockMediaHost,
        dateProvider: FixedDateProvider
    ) {
        let resolvedConfig = config ?? makeConfig(
            mode: mode,
            clientID: clientID,
            oauthRedirectURI: oauthRedirectURI,
            typefullySocialSetID: typefullySocialSetID,
            typefullyPublishMode: typefullyPublishMode,
            typefullyAPIKeyKeychainKey: typefullyAPIKeyKeychainKey,
            bufferChannelID: bufferChannelID,
            bufferPublishMode: bufferPublishMode,
            bufferAPIKeyKeychainKey: bufferAPIKeyKeychainKey,
            longPostStrategy: longPostStrategy
        )
        let keychain = InMemoryKeychainStore()
        if let accessToken {
            try keychain.set(accessToken, forKey: XOAuthPKCE.defaultAccessTokenKeychainKey)
        }
        if let refreshToken {
            try keychain.set(refreshToken, forKey: XOAuthPKCE.defaultRefreshTokenKeychainKey)
        }
        if let typefullyAPIKey, !typefullyAPIKeyKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try keychain.set(typefullyAPIKey, forKey: typefullyAPIKeyKeychainKey)
        }
        if let bufferAPIKey, !bufferAPIKeyKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try keychain.set(bufferAPIKey, forKey: bufferAPIKeyKeychainKey)
        }

        let adapter = XAdapter(
            config: resolvedConfig,
            keychain: keychain,
            httpTransport: transport,
            clipboard: clipboard,
            workspace: workspace,
            mediaHost: mediaHost,
            dateProvider: dateProvider,
            tokenRefreshCoordinator: tokenRefreshCoordinator
        )
        return (adapter, resolvedConfig, keychain, transport, clipboard, workspace, mediaHost, dateProvider)
    }

    private func decodeJSONObject(from request: URLRequest) throws -> [String: Any] {
        let bodyData = try #require(request.httpBody)
        let object = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        return try #require(object)
    }

    private func formParameters(from request: URLRequest) throws -> [String: String] {
        let bodyData = try #require(request.httpBody)
        let raw = try #require(String(data: bodyData, encoding: .utf8))
        var components = URLComponents()
        components.percentEncodedQuery = raw
        var result: [String: String] = [:]
        for item in components.queryItems ?? [] {
            result[item.name] = item.value ?? ""
        }
        return result
    }

    private func createTempImage(in dir: TestTempDirectory, name: String, bytes: [UInt8]) throws -> AttachmentImage {
        let fileURL = dir.fileURL(named: name)
        try Data(bytes).write(to: fileURL)
        return AttachmentImage(localURL: fileURL, mimeType: "image/png")
    }

    // MARK: - TC-X-01: 配置校验

    @Test("TC-X-01: Validates BYOK credentials and allows Web Intent without credentials")
    func validateConfiguration() throws {
        // 1. BYOK missing clientID -> invalidConfiguration
        let missingClientID = try makeAdapter(
            mode: .oauth2PKCE,
            clientID: "   "
        )
        do {
            try missingClientID.adapter.validateConfiguration()
            Issue.record("Expected invalidConfiguration when clientID is empty")
        } catch let error as AdapterError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
        }

        // 2. BYOK missing Access Token in Keychain -> missingCredential
        let missingToken = try makeAdapter(
            mode: .oauth2PKCE,
            accessToken: nil
        )
        #expect(throws: AdapterError.missingCredential(key: XOAuthPKCE.defaultAccessTokenKeychainKey)) {
            try missingToken.adapter.validateConfiguration()
        }

        // 3. BYOK empty Access Token -> missingCredential
        let emptyToken = try makeAdapter(
            mode: .oauth2PKCE,
            accessToken: "  \n "
        )
        #expect(throws: AdapterError.missingCredential(key: XOAuthPKCE.defaultAccessTokenKeychainKey)) {
            try emptyToken.adapter.validateConfiguration()
        }

        // 4. BYOK invalid redirect URI -> invalidConfiguration
        let invalidRedirect = try makeAdapter(
            mode: .oauth2PKCE,
            oauthRedirectURI: "not a valid uri"
        )
        do {
            try invalidRedirect.adapter.validateConfiguration()
            Issue.record("Expected invalidConfiguration for invalid redirect URI")
        } catch let error as AdapterError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
        }

        // 5. Mismatched DestinationSettings type -> invalidConfiguration
        let mismatchedConfig = DestinationConfig(
            kind: .x,
            name: "Broken X",
            isPublicChannel: true,
            settings: .jike(JikeDestinationSettings())
        )
        let mismatched = try makeAdapter(config: mismatchedConfig)
        do {
            try mismatched.adapter.validateConfiguration()
            Issue.record("Expected invalidConfiguration for mismatched settings")
        } catch let error as AdapterError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
        }

        // 6. Valid BYOK configuration passes
        let validBYOK = try makeAdapter(mode: .oauth2PKCE)
        try validBYOK.adapter.validateConfiguration()

        // 7. Web Intent requires zero credentials or clientID
        let webIntent = try makeAdapter(
            mode: .webIntent,
            clientID: "",
            oauthRedirectURI: "",
            accessToken: nil,
            refreshToken: nil
        )
        try webIntent.adapter.validateConfiguration()
    }

    // MARK: - TC-X-02: BYOK 纯文本发帖

    @Test("TC-X-02: BYOK plain text tweet sends Bearer JSON request and parses tweet URL")
    func byokPlainTextPublish() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_732_510_000)
        let env = try makeAdapter(
            mode: .oauth2PKCE,
            dateProvider: FixedDateProvider(now: fixedNow)
        )
        env.transport.enqueue(
            statusCode: 201,
            headers: ["Content-Type": "application/json"],
            bodyString: #"{"data":{"id":"12345","text":"Hello X from QuickRoute!"}}"#
        )

        let payload = CapturePayload(text: "Hello X from QuickRoute! #QuickRoute")
        let receipt = try await env.adapter.send(payload: payload)

        #expect(receipt.destinationID == env.config.id)
        #expect(receipt.finishedAt == fixedNow)
        #expect(receipt.status == .published(remoteURL: URL(string: "https://x.com/i/web/status/12345")))

        let requests = env.transport.recordedRequests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.x.com/2/tweets")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.sampleAccessToken)")
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.contains("application/json") == true)

        let json = try decodeJSONObject(from: request)
        #expect(json["text"] as? String == "Hello X from QuickRoute! #QuickRoute")
        #expect(json["media"] == nil)
    }

    @Test("BYOK testConnection queries /2/users/me and Web Intent reports ready")
    func testConnectionModes() async throws {
        let byok = try makeAdapter(mode: .oauth2PKCE)
        byok.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"id":"42","name":"QuickRoute","username":"quickroute_app"}}"#
        )
        let byokStatus = try await byok.adapter.testConnection()
        #expect(byokStatus.contains("quickroute_app"))
        #expect(byok.transport.recordedRequests.first?.url?.absoluteString == "https://api.x.com/2/users/me")
        #expect(byok.transport.recordedRequests.first?.httpMethod == "GET")
        #expect(
            byok.transport.recordedRequests.first?.value(forHTTPHeaderField: "Authorization")
                == "Bearer \(Self.sampleAccessToken)"
        )

        let intent = try makeAdapter(mode: .webIntent, clientID: "", accessToken: nil, refreshToken: nil)
        let intentStatus = try await intent.adapter.testConnection()
        #expect(!intentStatus.isEmpty)
        #expect(intent.transport.recordedRequests.isEmpty)
    }

    // MARK: - TC-X-03: BYOK 带图两步发布

    @Test("TC-X-03: BYOK uploads 2 images sequentially via multipart then creates tweet with media_ids")
    func byokTwoStepImageUploadAndTweet() async throws {
        let tempDir = try TestTempDirectory(prefix: "x-media-ok")
        let img1 = try createTempImage(in: tempDir, name: "shot-1.png", bytes: [0x89, 0x50, 0x4E, 0x47, 0x01])
        let img2 = try createTempImage(in: tempDir, name: "shot-2.png", bytes: [0x89, 0x50, 0x4E, 0x47, 0x02])

        let env = try makeAdapter(mode: .oauth2PKCE)
        env.transport.enqueue(statusCode: 200, bodyString: #"{"data":{"id":"media-101"}}"#)
        env.transport.enqueue(statusCode: 200, bodyString: #"{"data":{"id":"media-202"}}"#)
        env.transport.enqueue(statusCode: 201, bodyString: #"{"data":{"id":"987654"}}"#)

        let payload = CapturePayload(text: "Two screenshots", images: [img1, img2])
        let receipt = try await env.adapter.send(payload: payload)

        #expect(receipt.status == .published(remoteURL: URL(string: "https://x.com/i/web/status/987654")))

        let requests = env.transport.recordedRequests
        #expect(requests.count == 3)

        // First two requests: multipart/form-data to /2/media/upload
        for index in 0..<2 {
            let uploadReq = requests[index]
            #expect(uploadReq.httpMethod == "POST")
            #expect(uploadReq.url?.absoluteString == "https://api.x.com/2/media/upload")
            #expect(uploadReq.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.sampleAccessToken)")
            let contentType = try #require(uploadReq.value(forHTTPHeaderField: "Content-Type"))
            #expect(contentType.hasPrefix("multipart/form-data; boundary="))
            let bodyString = String(decoding: try #require(uploadReq.httpBody), as: UTF8.self)
            #expect(bodyString.contains("shot-\(index + 1).png"))
            #expect(bodyString.contains("image/png"))
        }

        // Third request: JSON tweet with media.media_ids
        let tweetReq = requests[2]
        #expect(tweetReq.httpMethod == "POST")
        #expect(tweetReq.url?.absoluteString == "https://api.x.com/2/tweets")
        let tweetJSON = try decodeJSONObject(from: tweetReq)
        #expect(tweetJSON["text"] as? String == "Two screenshots")
        let mediaDict = try #require(tweetJSON["media"] as? [String: Any])
        #expect(mediaDict["media_ids"] as? [String] == ["media-101", "media-202"])
    }

    @Test("TC-X-03: Aborts tweet creation and throws mediaUploadFailed when any image upload fails")
    func byokAbortsTweetWhenMediaUploadFails() async throws {
        let tempDir = try TestTempDirectory(prefix: "x-media-fail")
        let img1 = try createTempImage(in: tempDir, name: "ok.png", bytes: [0x01, 0x02])
        let img2 = try createTempImage(in: tempDir, name: "bad.png", bytes: [0x03, 0x04])

        let env = try makeAdapter(mode: .oauth2PKCE)
        env.transport.enqueue(statusCode: 200, bodyString: #"{"data":{"id":"media-101"}}"#)
        env.transport.enqueue(
            statusCode: 400,
            bodyString: #"{"detail":"Unsupported media format for \#(Self.sampleAccessToken)"}"#
        )

        let payload = CapturePayload(text: "Should abort", images: [img1, img2])

        do {
            _ = try await env.adapter.send(payload: payload)
            Issue.record("Expected AdapterError.mediaUploadFailed")
        } catch let error as AdapterError {
            guard case let .mediaUploadFailed(reason) = error else {
                Issue.record("Expected mediaUploadFailed, got \(error)")
                return
            }
            #expect(!reason.contains(Self.sampleAccessToken))
            #expect(reason.contains("Unsupported media format"))
        }

        // Must NOT call /2/tweets
        #expect(env.transport.recordedRequests.count == 2)
        #expect(env.transport.recordedRequests.allSatisfy { $0.url?.absoluteString == "https://api.x.com/2/media/upload" })
    }

    // MARK: - TC-X-04: Token 过期自动刷新

    @Test("TC-X-04: Refreshes token on 401, updates Keychain, and retries tweet once")
    func byokAutoRefreshesTokenOn401() async throws {
        let env = try makeAdapter(mode: .oauth2PKCE)
        // 1. Initial tweet returns 401
        env.transport.enqueue(statusCode: 401, bodyString: #"{"title":"Unauthorized","detail":"Token expired"}"#)
        // 2. Refresh token endpoint succeeds
        env.transport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "token_type": "bearer",
              "expires_in": 7200,
              "access_token": "\(Self.refreshedAccessToken)",
              "scope": "tweet.write users.read media.write offline.access",
              "refresh_token": "\(Self.refreshedRefreshToken)"
            }
            """
        )
        // 3. Retried tweet succeeds
        env.transport.enqueue(statusCode: 201, bodyString: #"{"data":{"id":"55555"}}"#)

        let receipt = try await env.adapter.send(payload: CapturePayload(text: "Retry after refresh"))

        #expect(receipt.status == .published(remoteURL: URL(string: "https://x.com/i/web/status/55555")))

        let requests = env.transport.recordedRequests
        #expect(requests.count == 3)
        #expect(requests[0].url?.absoluteString == "https://api.x.com/2/tweets")
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.sampleAccessToken)")

        let refreshReq = requests[1]
        #expect(refreshReq.httpMethod == "POST")
        #expect(refreshReq.url?.absoluteString == "https://api.x.com/2/oauth2/token")
        #expect(refreshReq.value(forHTTPHeaderField: "Content-Type")?.contains("application/x-www-form-urlencoded") == true)
        let params = try formParameters(from: refreshReq)
        #expect(params["grant_type"] == "refresh_token")
        #expect(params["refresh_token"] == Self.sampleRefreshToken)
        #expect(params["client_id"] == Self.sampleClientID)

        #expect(requests[2].url?.absoluteString == "https://api.x.com/2/tweets")
        #expect(requests[2].value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.refreshedAccessToken)")

        // Keychain updated with both tokens
        #expect(try env.keychain.get(forKey: XOAuthPKCE.defaultAccessTokenKeychainKey) == Self.refreshedAccessToken)
        #expect(try env.keychain.get(forKey: XOAuthPKCE.defaultRefreshTokenKeychainKey) == Self.refreshedRefreshToken)
    }

    @Test("TC-X-04: Throws AdapterError.unauthorized when token refresh fails")
    func byokThrowsUnauthorizedWhenRefreshFails() async throws {
        let env = try makeAdapter(mode: .oauth2PKCE)
        env.transport.enqueue(statusCode: 401, bodyString: #"{"title":"Unauthorized"}"#)
        env.transport.enqueue(
            statusCode: 400,
            bodyString: #"{"error":"invalid_grant","error_description":"refresh token \#(Self.sampleRefreshToken) revoked"}"#
        )

        do {
            _ = try await env.adapter.send(payload: CapturePayload(text: "Refresh will fail"))
            Issue.record("Expected AdapterError.unauthorized")
        } catch let error as AdapterError {
            guard case let .unauthorized(message) = error else {
                Issue.record("Expected unauthorized, got \(error)")
                return
            }
            #expect(!message.contains(Self.sampleRefreshToken))
            #expect(!message.contains(Self.sampleAccessToken))
        }

        // Only initial tweet + refresh attempt (no retry)
        #expect(env.transport.recordedRequests.count == 2)
    }

    // MARK: - TC-X-05: 限流 / 服务端异常

    @Test("TC-X-05: Maps 429 with Retry-After to rateLimited and 500 to sanitized serverError")
    func rateLimitAndServerErrorMapping() async throws {
        // 1. 429 Too Many Requests with Retry-After
        let rateLimitEnv = try makeAdapter(mode: .oauth2PKCE)
        rateLimitEnv.transport.enqueue(
            statusCode: 429,
            headers: ["Retry-After": "45"],
            bodyString: #"{"title":"Too Many Requests","detail":"Rate limit exceeded for Bearer \#(Self.sampleAccessToken)"}"#
        )

        do {
            _ = try await rateLimitEnv.adapter.send(payload: CapturePayload(text: "Hit rate limit"))
            Issue.record("Expected AdapterError.rateLimited")
        } catch let error as AdapterError {
            #expect(error.isRetryable == true)
            guard case let .rateLimited(retryAfterSeconds, message) = error else {
                Issue.record("Expected rateLimited, got \(error)")
                return
            }
            #expect(retryAfterSeconds == 45)
            #expect(message.contains("Rate limit exceeded"))
            #expect(!message.contains(Self.sampleAccessToken))
        }

        // 2. 500 Internal Server Error -> sanitized serverError
        let serverErrEnv = try makeAdapter(mode: .oauth2PKCE)
        serverErrEnv.transport.enqueue(
            statusCode: 500,
            bodyString: #"{"detail":"Upstream crash echoing Bearer \#(Self.sampleAccessToken)"}"#
        )

        do {
            _ = try await serverErrEnv.adapter.send(payload: CapturePayload(text: "Server down"))
            Issue.record("Expected AdapterError.serverError")
        } catch let error as AdapterError {
            #expect(error.isRetryable == true)
            guard case let .serverError(statusCode, bodySnippet) = error else {
                Issue.record("Expected serverError, got \(error)")
                return
            }
            #expect(statusCode == 500)
            #expect(!bodySnippet.contains(Self.sampleAccessToken))
            #expect(bodySnippet.contains("[REDACTED]"))
        }
    }

    // MARK: - TC-X-06: 网页 Intent 兜底

    @Test("TC-X-06: Web Intent encodes Chinese and newlines, copies first image, and handles open failure")
    func webIntentHandoffAndFailure() async throws {
        let tempDir = try TestTempDirectory(prefix: "x-intent")
        let img1 = try createTempImage(in: tempDir, name: "first.png", bytes: [0x01, 0x02])
        let img2 = try createTempImage(in: tempDir, name: "second.png", bytes: [0x03, 0x04])
        let fixedNow = Date(timeIntervalSince1970: 1_732_520_000)

        let text = "中文测试第一行\n第二行 + C++ & #QuickRoute"
        let env = try makeAdapter(
            mode: .webIntent,
            clientID: "",
            accessToken: nil,
            refreshToken: nil,
            dateProvider: FixedDateProvider(now: fixedNow)
        )

        let receipt = try await env.adapter.send(payload: CapturePayload(text: text, images: [img1, img2]))
        #expect(receipt.destinationID == env.config.id)
        #expect(receipt.finishedAt == fixedNow)
        guard case let .handedOff(message) = receipt.status else {
            Issue.record("Expected .handedOff status, got \(receipt.status)")
            return
        }
        #expect(!message.isEmpty)

        // First image copied to clipboard; no HTTP request made
        #expect(env.clipboard.writtenImageURLs == [img1.localURL])
        #expect(env.transport.recordedRequests.isEmpty)

        // URL properly constructed & encoded
        let openedURL = try #require(env.workspace.openedURLs.first)
        #expect(openedURL.scheme == "https")
        #expect(openedURL.host == "x.com")
        #expect(openedURL.path == "/intent/post")
        #expect(openedURL.absoluteString.contains("%0A"))
        #expect(openedURL.absoluteString.contains("%2B"))
        let parsedComponents = try #require(URLComponents(url: openedURL, resolvingAgainstBaseURL: false))
        let decodedText = parsedComponents.queryItems?.first(where: { $0.name == "text" })?.value
        #expect(decodedText == text)

        // Failure when WorkspaceOpening.open returns false -> handoffFailed
        let failingEnv = try makeAdapter(
            mode: .webIntent,
            clientID: "",
            accessToken: nil,
            refreshToken: nil,
            workspace: MockWorkspaceOpener(shouldSucceed: false)
        )
        do {
            _ = try await failingEnv.adapter.send(payload: CapturePayload(text: "Open fails"))
            Issue.record("Expected AdapterError.handoffFailed")
        } catch let error as AdapterError {
            guard case .handoffFailed = error else {
                Issue.record("Expected handoffFailed, got \(error)")
                return
            }
        }
    }

    // MARK: - TC-X-07: PKCE 授权参数与并发刷新防重入

    @Test("TC-X-07: Generates PKCE S256 pair, builds valid authorization URL, and exchanges code into Keychain")
    func pkceGenerationAuthorizationURLAndTokenExchange() async throws {
        let pair = XOAuthPKCE.generatePair()
        #expect(pair.codeVerifier.count >= 43)
        #expect(pair.codeVerifier.count <= 128)
        #expect(!pair.codeChallenge.contains("="))
        #expect(!pair.codeChallenge.contains("+"))
        #expect(!pair.codeChallenge.contains("/"))

        let expectedDigest = SHA256.hash(data: Data(pair.codeVerifier.utf8))
        let expectedChallenge = Data(expectedDigest)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        #expect(pair.codeChallenge == expectedChallenge)

        let authURL = try XOAuthPKCE.buildAuthorizationURL(
            clientID: Self.sampleClientID,
            redirectURI: Self.sampleRedirectURI,
            state: "state-xyz-123",
            codeChallenge: pair.codeChallenge
        )
        let components = try #require(URLComponents(url: authURL, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "https")
        #expect(components.host == "x.com")
        #expect(components.path == "/i/oauth2/authorize")

        let queryMap = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        )
        #expect(queryMap["response_type"] == "code")
        #expect(queryMap["client_id"] == Self.sampleClientID)
        #expect(queryMap["redirect_uri"] == Self.sampleRedirectURI)
        #expect(queryMap["state"] == "state-xyz-123")
        #expect(queryMap["code_challenge"] == pair.codeChallenge)
        #expect(queryMap["code_challenge_method"] == "S256")

        let scopes = Set((queryMap["scope"] ?? "").split(separator: " ").map(String.init))
        #expect(scopes.contains("tweet.write"))
        #expect(scopes.contains("users.read"))
        #expect(scopes.contains("media.write"))
        #expect(scopes.contains("offline.access"))

        // Exchange authorization code for tokens and persist into Keychain
        let transport = MockHTTPTransport()
        let keychain = InMemoryKeychainStore()
        transport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "token_type": "bearer",
              "expires_in": 7200,
              "access_token": "\(Self.sampleAccessToken)",
              "scope": "tweet.write users.read media.write offline.access",
              "refresh_token": "\(Self.sampleRefreshToken)"
            }
            """
        )

        let tokenResponse = try await XOAuthPKCE.exchangeAuthorizationCode(
            "auth-code-999",
            clientID: Self.sampleClientID,
            redirectURI: Self.sampleRedirectURI,
            codeVerifier: pair.codeVerifier,
            httpTransport: transport,
            keychain: keychain
        )
        #expect(tokenResponse.accessToken == Self.sampleAccessToken)
        #expect(tokenResponse.refreshToken == Self.sampleRefreshToken)
        #expect(try keychain.get(forKey: XOAuthPKCE.defaultAccessTokenKeychainKey) == Self.sampleAccessToken)
        #expect(try keychain.get(forKey: XOAuthPKCE.defaultRefreshTokenKeychainKey) == Self.sampleRefreshToken)

        let tokenReq = try #require(transport.recordedRequests.first)
        #expect(tokenReq.httpMethod == "POST")
        #expect(tokenReq.url?.absoluteString == "https://api.x.com/2/oauth2/token")
        let tokenParams = try formParameters(from: tokenReq)
        #expect(tokenParams["grant_type"] == "authorization_code")
        #expect(tokenParams["code"] == "auth-code-999")
        #expect(tokenParams["client_id"] == Self.sampleClientID)
        #expect(tokenParams["redirect_uri"] == Self.sampleRedirectURI)
        #expect(tokenParams["code_verifier"] == pair.codeVerifier)

        try XOAuthPKCE.clearTokens(keychain: keychain)
        #expect(try keychain.get(forKey: XOAuthPKCE.defaultAccessTokenKeychainKey) == nil)
        #expect(try keychain.get(forKey: XOAuthPKCE.defaultRefreshTokenKeychainKey) == nil)
    }

    @Test("TC-X-07: Concurrent 401 responses trigger exactly one token refresh and both tweets succeed")
    func concurrent401TriggersSingleRefresh() async throws {
        let counter = ConcurrentRefreshProbe()
        let transport = MockHTTPTransport { request in
            let url = request.url?.absoluteString ?? ""
            if url == "https://api.x.com/2/oauth2/token" {
                let count = counter.incrementRefreshCount()
                // Yield briefly so both concurrent callers overlap while refresh is in-flight.
                try await Task.sleep(for: .milliseconds(40))
                return HTTPResponseData(
                    statusCode: 200,
                    body: Data("""
                    {
                      "token_type": "bearer",
                      "expires_in": 7200,
                      "access_token": "\(Self.refreshedAccessToken)",
                      "refresh_token": "\(Self.refreshedRefreshToken)-\(count)"
                    }
                    """.utf8)
                )
            }

            if url == "https://api.x.com/2/tweets" {
                let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
                if auth == "Bearer \(Self.sampleAccessToken)" {
                    // Wait slightly until both initial requests have sent with the old token.
                    _ = counter.recordInitial401()
                    try await Task.sleep(for: .milliseconds(20))
                    return HTTPResponseData(
                        statusCode: 401,
                        body: Data(#"{"title":"Unauthorized"}"#.utf8)
                    )
                }
                if auth == "Bearer \(Self.refreshedAccessToken)" {
                    let tweetIndex = counter.incrementSuccessTweetCount()
                    return HTTPResponseData(
                        statusCode: 201,
                        body: Data(#"{"data":{"id":"tweet-\#(tweetIndex)"}}"#.utf8)
                    )
                }
            }

            return HTTPResponseData(statusCode: 500, body: Data("Unexpected request".utf8))
        }

        let env = try makeAdapter(mode: .oauth2PKCE, transport: transport)

        async let firstSend = env.adapter.send(payload: CapturePayload(text: "Concurrent tweet 1"))
        async let secondSend = env.adapter.send(payload: CapturePayload(text: "Concurrent tweet 2"))
        let receipts = try await [firstSend, secondSend]

        #expect(receipts.count == 2)
        for receipt in receipts {
            guard case let .published(remoteURL) = receipt.status else {
                Issue.record("Expected .published receipt, got \(receipt.status)")
                continue
            }
            #expect(remoteURL?.absoluteString.hasPrefix("https://x.com/i/web/status/tweet-") == true)
        }

        #expect(counter.refreshCount == 1)
        #expect(counter.initial401Count == 2)
        #expect(counter.successTweetCount == 2)

        let refreshRequests = env.transport.recordedRequests.filter {
            $0.url?.absoluteString == "https://api.x.com/2/oauth2/token"
        }
        #expect(refreshRequests.count == 1)
        #expect(try env.keychain.get(forKey: XOAuthPKCE.defaultAccessTokenKeychainKey) == Self.refreshedAccessToken)
    }

    // MARK: - Additional Boundary Checks & >4 Images Support

    @Test("Rejects empty payload and uploads >4 images without client-side cap in BYOK mode")
    func rejectsEmptyPayloadAndUploadsOverFourImages() async throws {
        let env = try makeAdapter(mode: .oauth2PKCE)
        await #expect(throws: AdapterError.emptyPayload) {
            _ = try await env.adapter.send(payload: CapturePayload(text: "   \n  "))
        }

        let tempDir = try TestTempDirectory(prefix: "x-over-four-images")
        defer { tempDir.cleanup() }
        let images = try (1...5).map { index in
            try createTempImage(in: tempDir, name: "img-\(index).png", bytes: [UInt8(index)])
        }

        for index in 1...5 {
            env.transport.enqueue(statusCode: 200, bodyString: #"{"data":{"id":"media-\#(index)"}}"#)
        }
        env.transport.enqueue(statusCode: 201, bodyString: #"{"data":{"id":"tweet-5-imgs"}}"#)

        let receipt = try await env.adapter.send(payload: CapturePayload(text: "Five images", images: images))
        #expect(receipt.status == .published(remoteURL: URL(string: "https://x.com/i/web/status/tweet-5-imgs")))
        #expect(env.transport.recordedRequests.count == 6)

        let tweetReq = try #require(env.transport.recordedRequests.last)
        let tweetJSON = try decodeJSONObject(from: tweetReq)
        let mediaObj = try #require(tweetJSON["media"] as? [String: Any])
        #expect(mediaObj["media_ids"] as? [String] == ["media-1", "media-2", "media-3", "media-4", "media-5"])
    }

    // MARK: - TC-X-09: Typefully 配置校验与连接测试

    @Test("TC-X-09: Typefully validates Social Set ID and Keychain API Key, and verifies /v2/social-sets")
    func typefullyValidationAndTestConnection() async throws {
        // 1. Missing Social Set ID -> invalidConfiguration
        let missingSet = try makeAdapter(mode: .typefullyAPI, typefullySocialSetID: "  \n ")
        do {
            try missingSet.adapter.validateConfiguration()
            Issue.record("Expected invalidConfiguration when typefullySocialSetID is empty")
        } catch let error as AdapterError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
        }

        // 2. Missing API Key in Keychain -> missingCredential
        let missingKey = try makeAdapter(mode: .typefullyAPI, typefullyAPIKey: nil)
        #expect(throws: AdapterError.missingCredential(key: XDestinationSettings.defaultTypefullyAPIKeyKeychainKey)) {
            try missingKey.adapter.validateConfiguration()
        }

        // 3. Valid configuration passes
        let env = try makeAdapter(mode: .typefullyAPI)
        try env.adapter.validateConfiguration()
        #expect(env.adapter.supportsImages == true)

        // 4. testConnection matches Social Set and returns descriptive summary
        env.transport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "results": [
                { "id": 12345, "username": "dandrift_app", "name": "Dandrift Official" }
              ],
              "count": 1,
              "next": null
            }
            """
        )
        let status = try await env.adapter.testConnection()
        #expect(status.contains("dandrift_app") || status.contains("Dandrift Official"))
        let req = try #require(env.transport.recordedRequests.first)
        #expect(req.httpMethod == "GET")
        #expect(req.url?.absoluteString == "https://api.typefully.com/v2/social-sets")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.sampleTypefullyAPIKey)")

        // 5. testConnection throws invalidConfiguration when Social Set ID is absent from results (next == null)
        let unmatchedEnv = try makeAdapter(mode: .typefullyAPI, typefullySocialSetID: "99999")
        unmatchedEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"results":[{"id":12345,"username":"other","name":"Other"}],"next":null}"#
        )
        do {
            _ = try await unmatchedEnv.adapter.testConnection()
            Issue.record("Expected invalidConfiguration when social_set_id is not found")
        } catch let error as AdapterError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
        }

        // 6. 401/403 maps to .unauthorized and redacts API key
        let authFailEnv = try makeAdapter(mode: .typefullyAPI)
        authFailEnv.transport.enqueue(
            statusCode: 403,
            bodyString: #"{"detail":"Invalid token \#(Self.sampleTypefullyAPIKey)"}"#
        )
        do {
            _ = try await authFailEnv.adapter.testConnection()
            Issue.record("Expected AdapterError.unauthorized")
        } catch let error as AdapterError {
            guard case let .unauthorized(message) = error else {
                Issue.record("Expected unauthorized, got \(error)")
                return
            }
            #expect(!message.contains(Self.sampleTypefullyAPIKey))
        }
    }

    // MARK: - TC-X-10: Typefully 纯文本与多发布策略

    @Test("TC-X-10: Typefully sends plain text across now / next-free-slot / draft modes and parses receipt URL")
    func typefullyPlainTextAndPublishModes() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_732_530_000)

        // 1. Mode .now -> publish_at: "now", prefers x_published_url -> share_url -> private_url
        let nowEnv = try makeAdapter(
            mode: .typefullyAPI,
            typefullyPublishMode: .now,
            dateProvider: FixedDateProvider(now: fixedNow)
        )
        nowEnv.transport.enqueue(
            statusCode: 201,
            bodyString: """
            {
              "id": "draft-1",
              "share_url": "https://typefully.com/share/abc",
              "private_url": "https://typefully.com/?d=1&a=2",
              "x_published_url": "https://x.com/dandrift_app/status/777888"
            }
            """
        )
        let nowReceipt = try await nowEnv.adapter.send(payload: CapturePayload(text: "Hello Typefully \"now\"!\nLine 2"))
        #expect(nowReceipt.destinationID == nowEnv.config.id)
        #expect(nowReceipt.finishedAt == fixedNow)
        #expect(nowReceipt.status == .published(remoteURL: URL(string: "https://x.com/dandrift_app/status/777888")))

        let nowReq = try #require(nowEnv.transport.recordedRequests.first)
        #expect(nowReq.httpMethod == "POST")
        #expect(nowReq.url?.absoluteString == "https://api.typefully.com/v2/social-sets/12345/drafts")
        #expect(nowReq.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.sampleTypefullyAPIKey)")
        let nowJSON = try decodeJSONObject(from: nowReq)
        #expect(nowJSON["publish_at"] as? String == "now")
        let nowPlatforms = try #require(nowJSON["platforms"] as? [String: Any])
        let nowX = try #require(nowPlatforms["x"] as? [String: Any])
        #expect(nowX["enabled"] as? Bool == true)
        let nowPosts = try #require(nowX["posts"] as? [[String: Any]])
        #expect(nowPosts.first?["text"] as? String == "Hello Typefully \"now\"!\nLine 2")

        // 2. Mode .nextFreeSlot -> publish_at: "next-free-slot", falls back to share_url
        let queueEnv = try makeAdapter(mode: .typefullyAPI, typefullyPublishMode: .nextFreeSlot)
        queueEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"id":"draft-2","share_url":"https://typefully.com/share/queued","private_url":"https://typefully.com/?d=2"}"#
        )
        let queueReceipt = try await queueEnv.adapter.send(payload: CapturePayload(text: "Queued post"))
        #expect(queueReceipt.status == .published(remoteURL: URL(string: "https://typefully.com/share/queued")))
        let queueJSON = try decodeJSONObject(from: try #require(queueEnv.transport.recordedRequests.first))
        #expect(queueJSON["publish_at"] as? String == "next-free-slot")

        // 3. Mode .draft -> omits publish_at, falls back to private_url
        let draftEnv = try makeAdapter(mode: .typefullyAPI, typefullyPublishMode: .draft)
        draftEnv.transport.enqueue(
            statusCode: 201,
            bodyString: #"{"id":"draft-3","private_url":"https://typefully.com/?d=3"}"#
        )
        let draftReceipt = try await draftEnv.adapter.send(payload: CapturePayload(text: "Save as draft"))
        #expect(draftReceipt.status == .published(remoteURL: URL(string: "https://typefully.com/?d=3")))
        let draftJSON = try decodeJSONObject(from: try #require(draftEnv.transport.recordedRequests.first))
        #expect(draftJSON["publish_at"] == nil)
    }

    // MARK: - TC-X-11: Typefully 预签名两步传图与异常脱敏

    @Test("TC-X-11: Typefully uploads >4 images via presigned PUT without Authorization header and attaches media_ids")
    func typefullyPresignedImageUploadAndErrors() async throws {
        let tempDir = try TestTempDirectory(prefix: "typefully-media")
        defer { tempDir.cleanup() }
        let img1 = try createTempImage(in: tempDir, name: "截屏 1.png", bytes: [0x89, 0x50, 0x4E, 0x47, 0x11])
        let img2 = try createTempImage(in: tempDir, name: "shot-2.png", bytes: [0x89, 0x50, 0x4E, 0x47, 0x22])

        let env = try makeAdapter(mode: .typefullyAPI, typefullyPublishMode: .now)
        // Image 1: POST /media/upload -> PUT presigned S3
        env.transport.enqueue(
            statusCode: 201,
            bodyString: #"{"media_id":"med-uuid-1","upload_url":"https://uploads.example.com/s3/one?sig=xyz"}"#
        )
        env.transport.enqueue(statusCode: 200, bodyString: "")
        // Image 2: POST /media/upload -> PUT presigned S3
        env.transport.enqueue(
            statusCode: 201,
            bodyString: #"{"media_id":"med-uuid-2","upload_url":"https://uploads.example.com/s3/two?sig=abc"}"#
        )
        env.transport.enqueue(statusCode: 204, bodyString: "")
        // Draft creation
        env.transport.enqueue(
            statusCode: 201,
            bodyString: #"{"id":"draft-media","share_url":"https://typefully.com/share/media-ok"}"#
        )

        let receipt = try await env.adapter.send(payload: CapturePayload(text: "With 2 images", images: [img1, img2]))
        #expect(receipt.status == .published(remoteURL: URL(string: "https://typefully.com/share/media-ok")))

        let requests = env.transport.recordedRequests
        #expect(requests.count == 5)

        // Verify init upload 1 (ASCII sanitized file_name + Bearer auth)
        #expect(requests[0].httpMethod == "POST")
        #expect(requests[0].url?.absoluteString == "https://api.typefully.com/v2/social-sets/12345/media/upload")
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.sampleTypefullyAPIKey)")
        let init1JSON = try decodeJSONObject(from: requests[0])
        let fileName1 = try #require(init1JSON["file_name"] as? String)
        #expect(fileName1.hasSuffix(".png"))
        #expect(!fileName1.contains(" "))

        // Verify PUT 1: raw bytes and NO Authorization header
        #expect(requests[1].httpMethod == "PUT")
        #expect(requests[1].url?.absoluteString == "https://uploads.example.com/s3/one?sig=xyz")
        #expect(requests[1].value(forHTTPHeaderField: "Authorization") == nil)
        #expect(requests[1].value(forHTTPHeaderField: "Content-Type") == nil)
        #expect(requests[1].httpBody == Data([0x89, 0x50, 0x4E, 0x47, 0x11]))

        // Verify PUT 2: raw bytes and NO Authorization header
        #expect(requests[3].httpMethod == "PUT")
        #expect(requests[3].url?.absoluteString == "https://uploads.example.com/s3/two?sig=abc")
        #expect(requests[3].value(forHTTPHeaderField: "Authorization") == nil)
        #expect(requests[3].httpBody == Data([0x89, 0x50, 0x4E, 0x47, 0x22]))

        // Verify draft request carries media_ids
        let draftReq = requests[4]
        #expect(draftReq.url?.absoluteString == "https://api.typefully.com/v2/social-sets/12345/drafts")
        let draftJSON = try decodeJSONObject(from: draftReq)
        let platforms = try #require(draftJSON["platforms"] as? [String: Any])
        let xObj = try #require(platforms["x"] as? [String: Any])
        let posts = try #require(xObj["posts"] as? [[String: Any]])
        #expect(posts.first?["media_ids"] as? [String] == ["med-uuid-1", "med-uuid-2"])

        // Upload >4 images (5 images) without client-side interception
        let fiveImages = try (1...5).map { idx in
            try createTempImage(in: tempDir, name: "extra-\(idx).png", bytes: [UInt8(idx)])
        }
        let multiEnv = try makeAdapter(mode: .typefullyAPI, typefullyPublishMode: .now)
        for idx in 1...5 {
            multiEnv.transport.enqueue(
                statusCode: 201,
                bodyString: #"{"media_id":"med-multi-\#(idx)","upload_url":"https://uploads.example.com/s3/multi-\#(idx)"}"#
            )
            multiEnv.transport.enqueue(statusCode: 200, bodyString: "")
        }
        multiEnv.transport.enqueue(
            statusCode: 201,
            bodyString: #"{"id":"draft-5","share_url":"https://typefully.com/share/five-ok"}"#
        )
        let fiveReceipt = try await multiEnv.adapter.send(payload: CapturePayload(text: "5 images", images: fiveImages))
        #expect(fiveReceipt.status == .published(remoteURL: URL(string: "https://typefully.com/share/five-ok")))
        #expect(multiEnv.transport.recordedRequests.count == 11)
        let multiDraftJSON = try decodeJSONObject(from: try #require(multiEnv.transport.recordedRequests.last))
        let multiPlatforms = try #require(multiDraftJSON["platforms"] as? [String: Any])
        let multiXObj = try #require(multiPlatforms["x"] as? [String: Any])
        let multiPosts = try #require(multiXObj["posts"] as? [[String: Any]])
        #expect(multiPosts.first?["media_ids"] as? [String] == [
            "med-multi-1", "med-multi-2", "med-multi-3", "med-multi-4", "med-multi-5"
        ])

        // Presigned PUT failure aborts draft creation and throws mediaUploadFailed
        let putFailEnv = try makeAdapter(mode: .typefullyAPI)
        putFailEnv.transport.enqueue(
            statusCode: 201,
            bodyString: #"{"media_id":"med-1","upload_url":"https://uploads.example.com/s3/fail"}"#
        )
        putFailEnv.transport.enqueue(statusCode: 403, bodyString: "SignatureDoesNotMatch")
        do {
            _ = try await putFailEnv.adapter.send(payload: CapturePayload(text: "Abort draft", images: [img1]))
            Issue.record("Expected mediaUploadFailed when presigned PUT returns 403")
        } catch let error as AdapterError {
            guard case .mediaUploadFailed = error else {
                Issue.record("Expected mediaUploadFailed, got \(error)")
                return
            }
        }
        #expect(putFailEnv.transport.recordedRequests.count == 2)

        // Timeout, 500 with leaked key, and invalid JSON response
        let timeoutTransport = MockHTTPTransport { _ in throw URLError(.timedOut) }
        let timeoutEnv = try makeAdapter(mode: .typefullyAPI, transport: timeoutTransport)
        await #expect(throws: AdapterError.networkTimeout) {
            _ = try await timeoutEnv.adapter.send(payload: CapturePayload(text: "Timeout"))
        }

        let serverErrEnv = try makeAdapter(mode: .typefullyAPI)
        serverErrEnv.transport.enqueue(
            statusCode: 500,
            bodyString: #"{"error":"Upstream crash with Bearer \#(Self.sampleTypefullyAPIKey)"}"#
        )
        do {
            _ = try await serverErrEnv.adapter.send(payload: CapturePayload(text: "500 err"))
            Issue.record("Expected serverError")
        } catch let error as AdapterError {
            guard case let .serverError(statusCode, bodySnippet) = error else {
                Issue.record("Expected serverError, got \(error)")
                return
            }
            #expect(statusCode == 500)
            #expect(!bodySnippet.contains(Self.sampleTypefullyAPIKey))
            #expect(bodySnippet.contains("[REDACTED]"))
        }

        let badJSONEnv = try makeAdapter(mode: .typefullyAPI)
        badJSONEnv.transport.enqueue(statusCode: 201, bodyString: "not-json-\(Self.sampleTypefullyAPIKey)")
        do {
            _ = try await badJSONEnv.adapter.send(payload: CapturePayload(text: "Bad JSON"))
            Issue.record("Expected serverError for unparseable draft response")
        } catch let error as AdapterError {
            guard case let .serverError(_, bodySnippet) = error else {
                Issue.record("Expected serverError, got \(error)")
                return
            }
            #expect(!bodySnippet.contains(Self.sampleTypefullyAPIKey))
        }
    }

    // MARK: - TC-X-12: Buffer 配置校验与连接测试

    @Test("TC-X-12: Buffer validates Channel ID and Keychain API Key, and verifies channel via GraphQL")
    func bufferValidationAndTestConnection() async throws {
        // 1. Missing channelID -> invalidConfiguration
        let missingChannel = try makeAdapter(mode: .bufferAPI, bufferChannelID: "   ")
        do {
            try missingChannel.adapter.validateConfiguration()
            Issue.record("Expected invalidConfiguration when bufferChannelID is empty")
        } catch let error as AdapterError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
        }

        // 2. Missing API Key -> missingCredential
        let missingKey = try makeAdapter(mode: .bufferAPI, bufferAPIKey: nil)
        #expect(throws: AdapterError.missingCredential(key: XDestinationSettings.defaultBufferAPIKeyKeychainKey)) {
            try missingKey.adapter.validateConfiguration()
        }

        // 3. Valid configuration passes
        let env = try makeAdapter(mode: .bufferAPI)
        try env.adapter.validateConfiguration()

        // 4. testConnection queries organizations then channels and matches bufferChannelID
        env.transport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "data": {
                "account": {
                  "id": "acc-1",
                  "organizations": [
                    { "id": "org-1", "name": "Personal" }
                  ]
                }
              }
            }
            """
        )
        env.transport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "data": {
                "channels": [
                  {
                    "id": "\(Self.sampleBufferChannelID)",
                    "name": "@dandrift_x",
                    "displayName": "Dandrift X",
                    "service": "twitter"
                  }
                ]
              }
            }
            """
        )
        let summary = try await env.adapter.testConnection()
        #expect(summary.contains("Dandrift X") || summary.contains("@dandrift_x"))
        #expect(env.transport.recordedRequests.count == 2)
        for req in env.transport.recordedRequests {
            #expect(req.httpMethod == "POST")
            #expect(req.url?.absoluteString == "https://api.buffer.com")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.sampleBufferAPIKey)")
        }

        // 5. Missing target channel throws invalidConfiguration
        let notFoundEnv = try makeAdapter(mode: .bufferAPI, bufferChannelID: "missing-ch-id")
        notFoundEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"account":{"id":"acc-1","organizations":[{"id":"org-1","name":"Org"}]}}}"#
        )
        notFoundEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"channels":[{"id":"other-ch","name":"Other","service":"twitter"}]}}"#
        )
        do {
            _ = try await notFoundEnv.adapter.testConnection()
            Issue.record("Expected invalidConfiguration when channelID is missing")
        } catch let error as AdapterError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
        }
    }

    // MARK: - TC-X-13: Buffer 纯文本、发布模式与 GraphQL 错误映射

    @Test("TC-X-13: Buffer sends createPost GraphQL mutation across modes and maps GraphQL/HTTP errors safely")
    func bufferPlainTextPublishAndErrors() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_732_540_000)

        for (publishMode, expectedRawMode) in [
            (XDestinationSettings.BufferPublishMode.shareNow, "shareNow"),
            (.addToQueue, "addToQueue"),
            (.shareNext, "shareNext")
        ] {
            let env = try makeAdapter(
                mode: .bufferAPI,
                bufferPublishMode: publishMode,
                dateProvider: FixedDateProvider(now: fixedNow)
            )
            env.transport.enqueue(
                statusCode: 200,
                bodyString: """
                {
                  "data": {
                    "createPost": {
                      "__typename": "PostActionSuccess",
                      "post": {
                        "id": "buf-post-101",
                        "status": "scheduled",
                        "text": "Buffer test"
                      }
                    }
                  }
                }
                """
            )

            let receipt = try await env.adapter.send(payload: CapturePayload(text: "Buffer \"hello\"\n#QuickRoute"))
            #expect(receipt.destinationID == env.config.id)
            #expect(receipt.finishedAt == fixedNow)
            #expect(receipt.status == .published(remoteURL: nil))

            let req = try #require(env.transport.recordedRequests.first)
            #expect(req.httpMethod == "POST")
            #expect(req.url?.absoluteString == "https://api.buffer.com")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.sampleBufferAPIKey)")

            let bodyJSON = try decodeJSONObject(from: req)
            let query = try #require(bodyJSON["query"] as? String)
            #expect(query.contains("createPost"))
            let variables = try #require(bodyJSON["variables"] as? [String: Any])
            let input = try #require(variables["input"] as? [String: Any])
            #expect(input["channelId"] as? String == Self.sampleBufferChannelID)
            #expect(input["text"] as? String == "Buffer \"hello\"\n#QuickRoute")
            #expect(input["schedulingType"] as? String == "automatic")
            #expect(input["mode"] as? String == expectedRawMode)
            #expect(input["assets"] == nil)
        }

        // HTTP 401 -> .unauthorized with redacted key
        let unauthEnv = try makeAdapter(mode: .bufferAPI)
        unauthEnv.transport.enqueue(
            statusCode: 401,
            bodyString: #"{"error":"Unauthorized key \#(Self.sampleBufferAPIKey)"}"#
        )
        do {
            _ = try await unauthEnv.adapter.send(payload: CapturePayload(text: "Auth fail"))
            Issue.record("Expected unauthorized")
        } catch let error as AdapterError {
            guard case let .unauthorized(message) = error else {
                Issue.record("Expected unauthorized, got \(error)")
                return
            }
            #expect(!message.contains(Self.sampleBufferAPIKey))
        }

        // GraphQL MutationError union -> .serverError with sanitized message
        let mutationErrEnv = try makeAdapter(mode: .bufferAPI)
        mutationErrEnv.transport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "data": {
                "createPost": {
                  "__typename": "MutationError",
                  "message": "Text exceeds 280 characters for Bearer \(Self.sampleBufferAPIKey)"
                }
              }
            }
            """
        )
        do {
            _ = try await mutationErrEnv.adapter.send(payload: CapturePayload(text: "Too long"))
            Issue.record("Expected serverError for MutationError")
        } catch let error as AdapterError {
            guard case let .serverError(_, bodySnippet) = error else {
                Issue.record("Expected serverError, got \(error)")
                return
            }
            #expect(bodySnippet.contains("Text exceeds 280 characters"))
            #expect(!bodySnippet.contains(Self.sampleBufferAPIKey))
        }

        // GraphQL top-level errors with UNAUTHENTICATED -> .unauthorized
        let gqlAuthErrEnv = try makeAdapter(mode: .bufferAPI)
        gqlAuthErrEnv.transport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "errors": [
                {
                  "message": "Invalid API token \(Self.sampleBufferAPIKey)",
                  "extensions": { "code": "UNAUTHENTICATED" }
                }
              ]
            }
            """
        )
        do {
            _ = try await gqlAuthErrEnv.adapter.send(payload: CapturePayload(text: "GQL unauth"))
            Issue.record("Expected unauthorized for UNAUTHENTICATED GraphQL error")
        } catch let error as AdapterError {
            guard case let .unauthorized(message) = error else {
                Issue.record("Expected unauthorized, got \(error)")
                return
            }
            #expect(!message.contains(Self.sampleBufferAPIKey))
        }
    }

    // MARK: - TC-X-14: Buffer 带图图床转链、无图床降级警告与纯图拦截

    @Test("TC-X-14: Buffer uploads via MediaHosting when configured, warns when unconfigured with text, and blocks image-only without MediaHosting")
    func bufferImageHandlingAndConcurrentIsolation() async throws {
        let tempDir = try TestTempDirectory(prefix: "buffer-media")
        defer { tempDir.cleanup() }
        let img1 = try createTempImage(in: tempDir, name: "buf-1.png", bytes: [0x01, 0x02])
        let img2 = try createTempImage(in: tempDir, name: "buf-2.png", bytes: [0x03, 0x04])

        // 1. MediaHosting configured -> uploads images and sends assets
        let mediaHost = MockMediaHost(isConfigured: true)
        mediaHost.enqueue(url: URL(string: "https://cdn.example.com/a.png")!)
        mediaHost.enqueue(url: URL(string: "https://cdn.example.com/b.png")!)
        let configuredEnv = try makeAdapter(mode: .bufferAPI, mediaHost: mediaHost)
        #expect(configuredEnv.adapter.supportsImages == true)
        configuredEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"createPost":{"__typename":"PostActionSuccess","post":{"id":"buf-img-1"}}}}"#
        )

        let mediaReceipt = try await configuredEnv.adapter.send(
            payload: CapturePayload(text: "Buffer with images", images: [img1, img2])
        )
        #expect(mediaReceipt.status == .published(remoteURL: nil))
        #expect(mediaHost.uploadedFiles.count == 2)

        let bodyJSON = try decodeJSONObject(from: try #require(configuredEnv.transport.recordedRequests.first))
        let variables = try #require(bodyJSON["variables"] as? [String: Any])
        let input = try #require(variables["input"] as? [String: Any])
        let assets = try #require(input["assets"] as? [[String: Any]])
        #expect(assets.count == 2)
        #expect((assets[0]["image"] as? [String: Any])?["url"] as? String == "https://cdn.example.com/a.png")
        #expect((assets[1]["image"] as? [String: Any])?["url"] as? String == "https://cdn.example.com/b.png")

        // 1b. MediaHosting configured + >4 images (5 images) -> uploads all without client-side cap
        let fiveMediaHost = MockMediaHost(isConfigured: true)
        let fiveImages = try (1...5).map { idx in
            fiveMediaHost.enqueue(url: URL(string: "https://cdn.example.com/buf-\(idx).png")!)
            return try createTempImage(in: tempDir, name: "buf-multi-\(idx).png", bytes: [UInt8(idx)])
        }
        let fiveBufferEnv = try makeAdapter(mode: .bufferAPI, mediaHost: fiveMediaHost)
        fiveBufferEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"createPost":{"__typename":"PostActionSuccess","post":{"id":"buf-img-5"}}}}"#
        )
        let fiveBufferReceipt = try await fiveBufferEnv.adapter.send(
            payload: CapturePayload(text: "Buffer with 5 images", images: fiveImages)
        )
        #expect(fiveBufferReceipt.status == .published(remoteURL: nil))
        #expect(fiveMediaHost.uploadedFiles.count == 5)
        let fiveBodyJSON = try decodeJSONObject(from: try #require(fiveBufferEnv.transport.recordedRequests.first))
        let fiveVars = try #require(fiveBodyJSON["variables"] as? [String: Any])
        let fiveInput = try #require(fiveVars["input"] as? [String: Any])
        let fiveAssets = try #require(fiveInput["assets"] as? [[String: Any]])
        #expect(fiveAssets.count == 5)

        // 2. MediaHosting NOT configured + text + images -> degrades to text-only with .warning
        let unconfiguredEnv = try makeAdapter(
            mode: .bufferAPI,
            mediaHost: MockMediaHost(isConfigured: false)
        )
        #expect(unconfiguredEnv.adapter.supportsImages == false)
        unconfiguredEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"createPost":{"__typename":"PostActionSuccess","post":{"id":"buf-warn-1"}}}}"#
        )

        let warnReceipt = try await unconfiguredEnv.adapter.send(
            payload: CapturePayload(text: "Text still goes out", images: [img1])
        )
        guard case let .warning(warningMessage) = warnReceipt.status else {
            Issue.record("Expected .warning receipt when MediaHosting is unconfigured, got \(warnReceipt.status)")
            return
        }
        #expect(!warningMessage.isEmpty)
        let degradedJSON = try decodeJSONObject(from: try #require(unconfiguredEnv.transport.recordedRequests.first))
        let degradedVars = try #require(degradedJSON["variables"] as? [String: Any])
        let degradedInput = try #require(degradedVars["input"] as? [String: Any])
        #expect(degradedInput["text"] as? String == "Text still goes out")
        #expect(degradedInput["assets"] == nil)

        // 3. MediaHosting NOT configured + image-only -> throws mediaUploadFailed without HTTP request
        let imageOnlyEnv = try makeAdapter(
            mode: .bufferAPI,
            mediaHost: MockMediaHost(isConfigured: false)
        )
        do {
            _ = try await imageOnlyEnv.adapter.send(payload: CapturePayload(text: "  ", images: [img1]))
            Issue.record("Expected AdapterError.mediaUploadFailed for image-only without MediaHosting")
        } catch let error as AdapterError {
            guard case .mediaUploadFailed = error else {
                Issue.record("Expected mediaUploadFailed, got \(error)")
                return
            }
        }
        #expect(imageOnlyEnv.transport.recordedRequests.isEmpty)

        // 4. Multi-destination concurrent isolation with PublishCoordinator:
        //    Typefully succeeds while Buffer fails -> only Buffer stays in RetryQueueStore
        let rootDir = try TestTempDirectory(prefix: "coord-x-isolation")
        defer { rootDir.cleanup() }
        let retryStore = RetryQueueStore(directoryURL: try rootDir.subdirectory("app-support"))
        let tempMediaStore = TempMediaStore(
            tmpDirectory: try rootDir.subdirectory("tmp-media"),
            retryDirectory: try rootDir.subdirectory("retry-media")
        )
        let coordinator = PublishCoordinator(retryQueueStore: retryStore, tempMediaStore: tempMediaStore)

        let typefullyDest = makeConfig(name: "X-Typefully", mode: .typefullyAPI)
        let bufferDest = makeConfig(name: "X-Buffer", mode: .bufferAPI)
        let sharedTransport = MockHTTPTransport { request in
            if request.url?.host == "api.typefully.com" {
                return HTTPResponseData(
                    statusCode: 201,
                    body: Data(#"{"id":"d1","share_url":"https://typefully.com/share/ok"}"#.utf8)
                )
            }
            return HTTPResponseData(
                statusCode: 500,
                body: Data(#"{"error":"Buffer temporary failure"}"#.utf8)
            )
        }
        let sharedKeychain = InMemoryKeychainStore()
        try sharedKeychain.set(Self.sampleTypefullyAPIKey, forKey: XDestinationSettings.defaultTypefullyAPIKeyKeychainKey)
        try sharedKeychain.set(Self.sampleBufferAPIKey, forKey: XDestinationSettings.defaultBufferAPIKeyKeychainKey)

        let registry = AdapterRegistry(
            dependencies: AdapterDependencies(
                keychain: sharedKeychain,
                httpTransport: sharedTransport,
                clipboard: MockClipboardService(),
                workspace: MockWorkspaceOpener(),
                mediaHost: mediaHost
            )
        )
        let typefullyAdapter = try #require(registry.makeAdapter(for: typefullyDest))
        let bufferAdapter = try #require(registry.makeAdapter(for: bufferDest))
        #expect(bufferAdapter.supportsImages == true)
        await coordinator.replaceAdapters([typefullyAdapter, bufferAdapter])

        let summary = try await coordinator.publish(
            payload: CapturePayload(text: "Concurrent dispatch test"),
            destinationIDs: [typefullyDest.id, bufferDest.id]
        )
        if case .success = summary.results[typefullyDest.id] {
            // Expected
        } else {
            Issue.record("Expected Typefully destination to succeed, got \(String(describing: summary.results[typefullyDest.id]))")
        }
        if case .failure = summary.results[bufferDest.id] {
            // Expected
        } else {
            Issue.record("Expected Buffer destination to fail, got \(String(describing: summary.results[bufferDest.id]))")
        }
        let pending = try #require(summary.pendingRetryItem)
        #expect(pending.failedDestinations.map(\.destinationID) == [bufferDest.id])
    }

    // MARK: - TC-X-15: Typefully 账号列表分页拉取与单账号自动选中策略

    @Test("TC-X-15: Typefully fetches paginated social sets, handles auto-select policy, empty list, untrusted next host, and redacts errors")
    func typefullyFetchSocialSetsAndAutoSelectPolicy() async throws {
        // 1. Paginated fetch across 2 pages (dedupes overlapping IDs, preserves order, verifies Bearer header)
        let pagedEnv = try makeAdapter(mode: .typefullyAPI, typefullySocialSetID: "")
        pagedEnv.transport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "results": [
                { "id": 101, "username": "dandrift_app", "name": "Dandrift Official" },
                { "id": "102", "username": "personal_x", "name": null }
              ],
              "next": "https://api.typefully.com/v2/social-sets?offset=2&limit=2"
            }
            """
        )
        pagedEnv.transport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "results": [
                { "id": "102", "username": "personal_x", "name": null },
                { "id": 103, "username": null, "name": "Studio Account" }
              ],
              "next": null
            }
            """
        )

        let pagedOptions = try await pagedEnv.adapter.fetchTypefullySocialSets()
        #expect(pagedOptions.count == 3)
        #expect(pagedOptions.map(\.id) == ["101", "102", "103"])
        #expect(pagedOptions[0].displayLabel == "Dandrift Official (@dandrift_app)")
        #expect(pagedOptions[0].pickerTitle.contains("Dandrift Official"))
        #expect(pagedOptions[0].pickerTitle.contains("@dandrift_app"))
        #expect(pagedOptions[0].pickerTitle.contains("101"))
        #expect(pagedOptions[1].displayLabel == "@personal_x")
        #expect(pagedOptions[2].displayLabel == "Studio Account")

        #expect(pagedEnv.transport.recordedRequests.count == 2)
        #expect(pagedEnv.transport.recordedRequests[0].url?.absoluteString == "https://api.typefully.com/v2/social-sets")
        #expect(pagedEnv.transport.recordedRequests[1].url?.absoluteString == "https://api.typefully.com/v2/social-sets?offset=2&limit=2")
        for req in pagedEnv.transport.recordedRequests {
            #expect(req.httpMethod == "GET")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.sampleTypefullyAPIKey)")
        }

        // 2. testConnection also matches Social Set found on page 2
        let page2ConnEnv = try makeAdapter(mode: .typefullyAPI, typefullySocialSetID: "103")
        page2ConnEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"results":[{"id":101,"username":"first","name":"First"}],"next":"https://api.typefully.com/v2/social-sets?offset=1"}"#
        )
        page2ConnEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"results":[{"id":103,"username":"second_x","name":"Second X"}],"next":null}"#
        )
        let page2Status = try await page2ConnEnv.adapter.testConnection()
        #expect(page2Status.contains("Second X"))
        #expect(page2Status.contains("@second_x"))

        // 3. Single account vs multi-account auto-select policy
        let singleOption = [TypefullySocialSetOption(id: "555", username: "solo", name: "Solo")]
        #expect(XAdapter.preferredAutoSelectedSocialSetID(from: singleOption, currentID: "") == "555")
        #expect(XAdapter.preferredAutoSelectedSocialSetID(from: singleOption, currentID: "  ") == "555")
        #expect(XAdapter.preferredAutoSelectedSocialSetID(from: singleOption, currentID: "999", replaceUnmatched: false) == nil)
        #expect(XAdapter.preferredAutoSelectedSocialSetID(from: singleOption, currentID: "999", replaceUnmatched: true) == "555")
        #expect(XAdapter.preferredAutoSelectedSocialSetID(from: singleOption, currentID: "555", replaceUnmatched: true) == nil)
        #expect(XAdapter.preferredAutoSelectedSocialSetID(from: pagedOptions, currentID: "") == nil)
        #expect(XAdapter.preferredAutoSelectedSocialSetID(from: [], currentID: "") == nil)

        // 4. Empty list returns []
        let emptyEnv = try makeAdapter(mode: .typefullyAPI, typefullySocialSetID: "")
        emptyEnv.transport.enqueue(statusCode: 200, bodyString: #"{"results":[],"next":null}"#)
        let emptyOptions = try await emptyEnv.adapter.fetchTypefullySocialSets()
        #expect(emptyOptions.isEmpty)

        // 5. Missing API Key throws missingCredential without HTTP request
        let missingKeyEnv = try makeAdapter(mode: .typefullyAPI, typefullySocialSetID: "", typefullyAPIKey: nil)
        await #expect(throws: AdapterError.missingCredential(key: XDestinationSettings.defaultTypefullyAPIKeyKeychainKey)) {
            _ = try await missingKeyEnv.adapter.fetchTypefullySocialSets()
        }
        #expect(missingKeyEnv.transport.recordedRequests.isEmpty)

        // 6. Untrusted foreign next URL must NOT send Bearer token to external host
        let foreignNextEnv = try makeAdapter(mode: .typefullyAPI, typefullySocialSetID: "")
        foreignNextEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"results":[{"id":101,"username":"ok","name":"OK"}],"next":"https://evil.example.com/v2/social-sets?p=2"}"#
        )
        do {
            _ = try await foreignNextEnv.adapter.fetchTypefullySocialSets()
            Issue.record("Expected error when next URL points to untrusted host")
        } catch let error as AdapterError {
            guard case .serverError = error else {
                Issue.record("Expected serverError for untrusted next host, got \(error)")
                return
            }
        }
        #expect(foreignNextEnv.transport.recordedRequests.count == 1)

        // 7. 401/403 maps to .unauthorized & 500 maps to .serverError, both redacting API key
        let unauthTransport = MockHTTPTransport()
        unauthTransport.enqueue(
            statusCode: 401,
            bodyString: #"{"detail":"Invalid token Bearer \#(Self.sampleTypefullyAPIKey)"}"#
        )
        do {
            _ = try await XAdapter.fetchTypefullySocialSets(
                apiKey: Self.sampleTypefullyAPIKey,
                httpTransport: unauthTransport
            )
            Issue.record("Expected unauthorized for 401")
        } catch let error as AdapterError {
            guard case let .unauthorized(message) = error else {
                Issue.record("Expected unauthorized, got \(error)")
                return
            }
            #expect(!message.contains(Self.sampleTypefullyAPIKey))
            #expect(message.contains("[REDACTED]"))
        }

        let serverErrTransport = MockHTTPTransport()
        serverErrTransport.enqueue(
            statusCode: 500,
            bodyString: #"{"error":"Crash with key \#(Self.sampleTypefullyAPIKey)"}"#
        )
        do {
            _ = try await XAdapter.fetchTypefullySocialSets(
                apiKey: Self.sampleTypefullyAPIKey,
                httpTransport: serverErrTransport
            )
            Issue.record("Expected serverError for 500")
        } catch let error as AdapterError {
            guard case let .serverError(statusCode, bodySnippet) = error else {
                Issue.record("Expected serverError, got \(error)")
                return
            }
            #expect(statusCode == 500)
            #expect(!bodySnippet.contains(Self.sampleTypefullyAPIKey))
        }
    }

    // MARK: - TC-X-16: Buffer 渠道列表拉取、X 渠道置顶与单账号自动选中策略

    @Test("TC-X-16: Buffer fetches channels across organizations, pins X channels first, handles auto-select policy, empty list, and redacts errors")
    func bufferFetchChannelsAndAutoSelectPolicy() async throws {
        // 1. Multi-org fetch (1 org with GraphQL channels query, 1 org with inline channels, deduped, X pinned first)
        let env = try makeAdapter(mode: .bufferAPI, bufferChannelID: "")
        env.transport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "data": {
                "account": {
                  "id": "acc-1",
                  "organizations": [
                    { "id": "org-1", "name": "Personal" },
                    {
                      "id": "org-2",
                      "name": "Team",
                      "channels": [
                        { "id": "ch-x-2", "name": "@team_x", "displayName": "Team X", "service": "twitter" },
                        { "id": "ch-li-1", "name": "Dup LI", "displayName": "Dup LI", "service": "linkedin" }
                      ]
                    }
                  ]
                }
              }
            }
            """
        )
        env.transport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "data": {
                "channels": [
                  { "id": "ch-li-1", "name": "My LinkedIn", "displayName": "My LinkedIn", "service": "linkedin" },
                  { "id": "ch-x-1", "name": "@personal_x", "displayName": "Personal X", "service": "twitter" },
                  { "id": "ch-th-1", "name": "My Threads", "displayName": null, "service": "threads" }
                ]
              }
            }
            """
        )

        let channels = try await env.adapter.fetchBufferChannels()
        #expect(channels.map(\.id) == ["ch-x-1", "ch-x-2", "ch-li-1", "ch-th-1"])
        #expect(channels[0].isXChannel == true)
        #expect(channels[1].isXChannel == true)
        #expect(channels[2].isXChannel == false)
        #expect(channels[3].isXChannel == false)
        #expect(channels[0].platformBadge == "X")
        #expect(channels[0].pickerTitle.contains("Personal X"))
        #expect(channels[0].pickerTitle.contains("[X]"))
        #expect(channels[0].pickerTitle.contains("ch-x-1"))
        #expect(channels[2].platformBadge == "linkedin")
        #expect(channels[2].pickerTitle.contains("[linkedin]"))
        #expect(env.transport.recordedRequests.count == 2)

        // 2. Auto-select policy:
        //    - single total channel -> auto-select
        //    - 1 X channel + non-X channels -> auto-select that X channel
        //    - multiple X channels -> nil
        let singleNonX = [BufferChannelOption(id: "ch-li-only", name: "LI", service: "linkedin")]
        #expect(XAdapter.preferredAutoSelectedBufferChannelID(from: singleNonX, currentID: "") == "ch-li-only")

        let oneXPlusOther = [
            BufferChannelOption(id: "ch-x-only", name: "@solo_x", displayName: "Solo X", service: "twitter"),
            BufferChannelOption(id: "ch-li-1", name: "LI", service: "linkedin")
        ]
        #expect(XAdapter.preferredAutoSelectedBufferChannelID(from: oneXPlusOther, currentID: "") == "ch-x-only")
        #expect(XAdapter.preferredAutoSelectedBufferChannelID(from: oneXPlusOther, currentID: "manual-id", replaceUnmatched: false) == nil)
        #expect(XAdapter.preferredAutoSelectedBufferChannelID(from: oneXPlusOther, currentID: "manual-id", replaceUnmatched: true) == "ch-x-only")
        #expect(XAdapter.preferredAutoSelectedBufferChannelID(from: channels, currentID: "") == nil)
        #expect(XAdapter.preferredAutoSelectedBufferChannelID(from: [], currentID: "") == nil)

        // 3. Empty organizations returns []
        let emptyEnv = try makeAdapter(mode: .bufferAPI, bufferChannelID: "")
        emptyEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"account":{"id":"acc-empty","organizations":[]}}}"#
        )
        let emptyChannels = try await emptyEnv.adapter.fetchBufferChannels()
        #expect(emptyChannels.isEmpty)

        // 4. Missing API Key throws missingCredential without HTTP request
        let missingKeyEnv = try makeAdapter(mode: .bufferAPI, bufferChannelID: "", bufferAPIKey: nil)
        await #expect(throws: AdapterError.missingCredential(key: XDestinationSettings.defaultBufferAPIKeyKeychainKey)) {
            _ = try await missingKeyEnv.adapter.fetchBufferChannels()
        }
        #expect(missingKeyEnv.transport.recordedRequests.isEmpty)

        // 5. 401 and GraphQL UNAUTHENTICATED map to .unauthorized & redact API Key
        let unauthTransport = MockHTTPTransport()
        unauthTransport.enqueue(
            statusCode: 403,
            bodyString: #"{"error":"Forbidden token \#(Self.sampleBufferAPIKey)"}"#
        )
        do {
            _ = try await XAdapter.fetchBufferChannels(
                apiKey: Self.sampleBufferAPIKey,
                httpTransport: unauthTransport
            )
            Issue.record("Expected unauthorized for 403")
        } catch let error as AdapterError {
            guard case let .unauthorized(message) = error else {
                Issue.record("Expected unauthorized, got \(error)")
                return
            }
            #expect(!message.contains(Self.sampleBufferAPIKey))
        }

        let gqlUnauthTransport = MockHTTPTransport()
        gqlUnauthTransport.enqueue(
            statusCode: 200,
            bodyString: """
            {
              "errors": [
                {
                  "message": "Invalid Bearer \(Self.sampleBufferAPIKey)",
                  "extensions": { "code": "UNAUTHENTICATED" }
                }
              ]
            }
            """
        )
        do {
            _ = try await XAdapter.fetchBufferChannels(
                apiKey: Self.sampleBufferAPIKey,
                httpTransport: gqlUnauthTransport
            )
            Issue.record("Expected unauthorized for GraphQL UNAUTHENTICATED")
        } catch let error as AdapterError {
            guard case let .unauthorized(message) = error else {
                Issue.record("Expected unauthorized, got \(error)")
                return
            }
            #expect(!message.contains(Self.sampleBufferAPIKey))
            #expect(message.contains("[REDACTED]"))
        }
    }

    // MARK: - TC-X-17: Buffer 超长自动拆分 Thread（含带图与降级）

    @Test("TC-X-17: Buffer auto-splits over-280 text into metadata.twitter.thread, attaches assets to root item, and handles degradation")
    func bufferAutoSplitsOverLimitIntoThread() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_732_550_000)
        let longArticle = """
        《中国新闻周刊》11月9号发表了一篇和AI就业相关的报道。里面提到有一位做了十几年的影视老板，他转去做了AI短剧。一段时间之后，他的感受是没有哪次困难能比得上这一次，他在里面算了一笔账，以前50万成本的短剧编剧能拿到5万，但是现在5万块钱的AI漫剧编剧只能分到5000块。效率虽然提升了，但是编剧拿到的钱却少了很多。就是AI对就业的影响，现阶段不是说哪些工作会直接消失，而是这个工作的收益会变得越来越小。今年上半年，AI短剧上线了22万部，破亿播放的只有0.47%，大部分中小团队其实根本赚不到钱。
        """
        let expectedSegments = XThreadSplitter.split(longArticle)
        #expect(expectedSegments.count >= 2)
        #expect(expectedSegments.allSatisfy { XTextCounter.count($0).weightedLength <= 280 })

        // 1. Text-only over-280 -> metadata.twitter.thread
        let textEnv = try makeAdapter(
            mode: .bufferAPI,
            bufferPublishMode: .shareNow,
            dateProvider: FixedDateProvider(now: fixedNow)
        )
        textEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"createPost":{"__typename":"PostActionSuccess","post":{"id":"buf-thread-1","status":"sent"}}}}"#
        )

        let receipt = try await textEnv.adapter.send(payload: CapturePayload(text: longArticle))
        #expect(receipt.status == .published(remoteURL: nil))
        #expect(receipt.detail == "已自动拆分为 \(expectedSegments.count) 条 Thread 发布")

        let req = try #require(textEnv.transport.recordedRequests.first)
        let bodyJSON = try decodeJSONObject(from: req)
        let variables = try #require(bodyJSON["variables"] as? [String: Any])
        let input = try #require(variables["input"] as? [String: Any])
        #expect(input["channelId"] as? String == Self.sampleBufferChannelID)
        #expect(input["mode"] as? String == "shareNow")
        #expect(input["text"] as? String == expectedSegments[0])
        #expect(input["assets"] == nil)

        let metadata = try #require(input["metadata"] as? [String: Any])
        let twitter = try #require(metadata["twitter"] as? [String: Any])
        let thread = try #require(twitter["thread"] as? [[String: Any]])
        #expect(thread.count == expectedSegments.count)
        for (idx, item) in thread.enumerated() {
            #expect(item["text"] as? String == expectedSegments[idx])
        }

        // 2. Over-280 with images and MediaHosting configured -> assets on thread[0]
        let tempDir = try TestTempDirectory(prefix: "buffer-thread-media")
        defer { tempDir.cleanup() }
        let img1 = try createTempImage(in: tempDir, name: "t1.png", bytes: [0x01, 0x02])
        let img2 = try createTempImage(in: tempDir, name: "t2.png", bytes: [0x03, 0x04])

        let mediaHost = MockMediaHost(isConfigured: true)
        mediaHost.enqueue(url: URL(string: "https://cdn.example.com/thread-1.png")!)
        mediaHost.enqueue(url: URL(string: "https://cdn.example.com/thread-2.png")!)
        let mediaEnv = try makeAdapter(mode: .bufferAPI, mediaHost: mediaHost)
        mediaEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"createPost":{"__typename":"PostActionSuccess","post":{"id":"buf-thread-img"}}}}"#
        )

        let mediaReceipt = try await mediaEnv.adapter.send(
            payload: CapturePayload(text: longArticle, images: [img1, img2])
        )
        #expect(mediaReceipt.status == .published(remoteURL: nil))
        #expect(mediaReceipt.detail == "已自动拆分为 \(expectedSegments.count) 条 Thread 发布")

        let mediaBody = try decodeJSONObject(from: try #require(mediaEnv.transport.recordedRequests.first))
        let mediaVars = try #require(mediaBody["variables"] as? [String: Any])
        let mediaInput = try #require(mediaVars["input"] as? [String: Any])
        #expect(mediaInput["assets"] == nil)
        let mediaTwitter = try #require((mediaInput["metadata"] as? [String: Any])?["twitter"] as? [String: Any])
        let mediaThread = try #require(mediaTwitter["thread"] as? [[String: Any]])
        let rootAssets = try #require(mediaThread[0]["assets"] as? [[String: Any]])
        #expect(rootAssets.count == 2)
        #expect((rootAssets[0]["image"] as? [String: Any])?["url"] as? String == "https://cdn.example.com/thread-1.png")
        #expect((rootAssets[1]["image"] as? [String: Any])?["url"] as? String == "https://cdn.example.com/thread-2.png")
        if mediaThread.count > 1 {
            #expect(mediaThread[1]["assets"] == nil)
        }

        // 3. Over-280 with images & NO MediaHosting -> degrades text-only thread and returns .warning
        let warnEnv = try makeAdapter(mode: .bufferAPI, mediaHost: MockMediaHost(isConfigured: false))
        warnEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"createPost":{"__typename":"PostActionSuccess","post":{"id":"buf-thread-warn"}}}}"#
        )
        let warnReceipt = try await warnEnv.adapter.send(payload: CapturePayload(text: longArticle, images: [img1]))
        guard case let .warning(warningMessage) = warnReceipt.status else {
            Issue.record("Expected .warning receipt for unconfigured MediaHosting")
            return
        }
        #expect(!warningMessage.isEmpty)
        #expect(warnReceipt.detail == "已自动拆分为 \(expectedSegments.count) 条 Thread 发布")
    }

    // MARK: - TC-X-18: Typefully v2 与 OAuth 2.0 PKCE 超长自动拆分 Thread

    @Test("TC-X-18: Typefully v2 and BYOK OAuth 2.0 auto-split over-280 text into threads")
    func typefullyAndByokAutoSplitThreads() async throws {
        let longText = Array(1...8).map { idx in
            "第\(idx)段：在设计原生桌面应用时，清晰的边界与可测试状态机能让后续迭代非常稳健。"
        }.joined(separator: "\n\n")
        let expectedSegments = XThreadSplitter.split(longText)
        #expect(expectedSegments.count >= 2)
        #expect(expectedSegments.allSatisfy { XTextCounter.count($0).weightedLength <= 280 })

        let tempDir = try TestTempDirectory(prefix: "x-thread-other")
        defer { tempDir.cleanup() }
        let img = try createTempImage(in: tempDir, name: "cover.png", bytes: [0x89, 0x50, 0x4E, 0x47])

        // 1. Typefully v2: sends multi-post thread in platforms.x.posts with media_ids on posts[0]
        let typEnv = try makeAdapter(mode: .typefullyAPI, typefullyPublishMode: .now)
        typEnv.transport.enqueue(
            statusCode: 201,
            bodyString: #"{"media_id":"typ-med-1","upload_url":"https://uploads.example.com/s3/t1"}"#
        )
        typEnv.transport.enqueue(statusCode: 200, bodyString: "")
        typEnv.transport.enqueue(
            statusCode: 201,
            bodyString: #"{"id":"draft-thread-1","x_published_url":"https://x.com/dandrift/status/9001"}"#
        )

        let typReceipt = try await typEnv.adapter.send(payload: CapturePayload(text: longText, images: [img]))
        #expect(typReceipt.status == .published(remoteURL: URL(string: "https://x.com/dandrift/status/9001")))
        #expect(typReceipt.detail == "已自动拆分为 \(expectedSegments.count) 条 Thread 发布")

        let typDraftReq = try #require(typEnv.transport.recordedRequests.last)
        let typJSON = try decodeJSONObject(from: typDraftReq)
        let typX = try #require((typJSON["platforms"] as? [String: Any])?["x"] as? [String: Any])
        let typPosts = try #require(typX["posts"] as? [[String: Any]])
        #expect(typPosts.count == expectedSegments.count)
        #expect(typPosts[0]["media_ids"] as? [String] == ["typ-med-1"])
        for (idx, post) in typPosts.enumerated() {
            #expect(post["text"] as? String == expectedSegments[idx])
            if idx > 0 {
                #expect(post["media_ids"] == nil)
            }
        }

        // 2. BYOK OAuth 2.0: chains tweets via reply.in_reply_to_tweet_id
        let byokEnv = try makeAdapter(mode: .oauth2PKCE)
        byokEnv.transport.enqueue(statusCode: 200, bodyString: #"{"data":{"id":"byok-med-1"}}"#)
        for idx in 0..<expectedSegments.count {
            byokEnv.transport.enqueue(statusCode: 201, bodyString: #"{"data":{"id":"tweet-\#(idx + 1)"}}"#)
        }

        let byokReceipt = try await byokEnv.adapter.send(payload: CapturePayload(text: longText, images: [img]))
        #expect(byokReceipt.status == .published(remoteURL: URL(string: "https://x.com/i/web/status/tweet-1")))
        #expect(byokReceipt.detail == "已自动拆分为 \(expectedSegments.count) 条 Thread 发布")

        let tweetRequests = Array(byokEnv.transport.recordedRequests.dropFirst())
        #expect(tweetRequests.count == expectedSegments.count)
        for (idx, req) in tweetRequests.enumerated() {
            let json = try decodeJSONObject(from: req)
            #expect(json["text"] as? String == expectedSegments[idx])
            if idx == 0 {
                #expect((json["media"] as? [String: Any])?["media_ids"] as? [String] == ["byok-med-1"])
                #expect(json["reply"] == nil)
            } else {
                #expect(json["media"] == nil)
                let reply = try #require(json["reply"] as? [String: Any])
                #expect(reply["in_reply_to_tweet_id"] as? String == "tweet-\(idx)")
            }
        }

        // 3. BYOK mid-thread failure includes partial progress & redacts token
        let failEnv = try makeAdapter(mode: .oauth2PKCE)
        failEnv.transport.enqueue(statusCode: 201, bodyString: #"{"data":{"id":"tweet-ok-1"}}"#)
        failEnv.transport.enqueue(
            statusCode: 500,
            bodyString: #"{"detail":"Server error Bearer \#(Self.sampleAccessToken)"}"#
        )
        do {
            _ = try await failEnv.adapter.send(payload: CapturePayload(text: longText))
            Issue.record("Expected serverError on mid-thread failure")
        } catch let error as AdapterError {
            guard case let .serverError(_, snippet) = error else {
                Issue.record("Expected serverError, got \(error)")
                return
            }
            #expect(!snippet.contains(Self.sampleAccessToken))
            #expect(snippet.contains("1"))
        }
    }

    // MARK: - TC-X-19: X Premium 单条长文与超限自动降级拆 Thread

    @Test("TC-X-19: Supports single-post long text for X Premium across BYOK, Typefully, and Buffer, and falls back to Thread on explicit limit error")
    func singlePostLongTextAndFallbackAcrossAPIModes() async throws {
        let longText = Array(1...8).map { idx in
            "第\(idx)段：对于已开通 X Premium 会员的账号，可以直接发送超过 280 字的完整单条长文，同时在普通账号受限时可平滑降级为 Thread。"
        }.joined(separator: "\n\n")
        let expectedSegments = XThreadSplitter.split(longText)
        #expect(XTextCounter.count(longText).isOverLimit == true)
        #expect(expectedSegments.count >= 2)

        let tempDir = try TestTempDirectory(prefix: "x-long-post")
        defer { tempDir.cleanup() }
        let img = try createTempImage(in: tempDir, name: "essay.png", bytes: [0x89, 0x50, 0x4E, 0x47])

        // 1. BYOK .singlePostOnly succeeds in 1 tweet request with full text
        let byokPremiumEnv = try makeAdapter(mode: .oauth2PKCE, longPostStrategy: .singlePostOnly)
        byokPremiumEnv.transport.enqueue(statusCode: 200, bodyString: #"{"data":{"id":"med-premium-1"}}"#)
        byokPremiumEnv.transport.enqueue(statusCode: 201, bodyString: #"{"data":{"id":"tweet-long-1"}}"#)

        let byokPremiumReceipt = try await byokPremiumEnv.adapter.send(
            payload: CapturePayload(text: longText, images: [img])
        )
        #expect(byokPremiumReceipt.status == .published(remoteURL: URL(string: "https://x.com/i/web/status/tweet-long-1")))
        #expect(byokPremiumReceipt.detail == "已以单条长文发布")
        #expect(byokPremiumEnv.transport.recordedRequests.count == 2)
        let byokLongJSON = try decodeJSONObject(from: byokPremiumEnv.transport.recordedRequests[1])
        #expect(byokLongJSON["text"] as? String == longText)
        #expect((byokLongJSON["media"] as? [String: Any])?["media_ids"] as? [String] == ["med-premium-1"])

        // 2. BYOK .singlePostWithThreadFallback: 403 length-limit triggers Thread fallback WITHOUT re-uploading media
        let byokFallbackEnv = try makeAdapter(mode: .oauth2PKCE, longPostStrategy: .singlePostWithThreadFallback)
        byokFallbackEnv.transport.enqueue(statusCode: 200, bodyString: #"{"data":{"id":"med-fb-1"}}"#)
        byokFallbackEnv.transport.enqueue(
            statusCode: 403,
            bodyString: #"{"title":"Forbidden","detail":"Your account is not permitted to post tweets longer than 280 characters. Upgrade to X Premium."}"#
        )
        for idx in 0..<expectedSegments.count {
            byokFallbackEnv.transport.enqueue(statusCode: 201, bodyString: #"{"data":{"id":"fb-tweet-\#(idx + 1)"}}"#)
        }

        let byokFallbackReceipt = try await byokFallbackEnv.adapter.send(
            payload: CapturePayload(text: longText, images: [img])
        )
        #expect(byokFallbackReceipt.status == .published(remoteURL: URL(string: "https://x.com/i/web/status/fb-tweet-1")))
        #expect(byokFallbackReceipt.detail == "单条长文超出账号限制，已自动降级拆分为 \(expectedSegments.count) 条 Thread 发布")
        // 1 media upload + 1 rejected single tweet + N thread tweets
        #expect(byokFallbackEnv.transport.recordedRequests.count == 2 + expectedSegments.count)
        let fallbackThreadReqs = Array(byokFallbackEnv.transport.recordedRequests.dropFirst(2))
        for (idx, req) in fallbackThreadReqs.enumerated() {
            let json = try decodeJSONObject(from: req)
            #expect(json["text"] as? String == expectedSegments[idx])
            if idx == 0 {
                #expect((json["media"] as? [String: Any])?["media_ids"] as? [String] == ["med-fb-1"])
            } else {
                #expect((json["reply"] as? [String: Any])?["in_reply_to_tweet_id"] as? String == "fb-tweet-\(idx)")
            }
        }

        // 3. BYOK .singlePostOnly does NOT fall back when 403 length-limit occurs
        let byokStrictFailEnv = try makeAdapter(mode: .oauth2PKCE, longPostStrategy: .singlePostOnly)
        byokStrictFailEnv.transport.enqueue(
            statusCode: 403,
            bodyString: #"{"detail":"Tweets longer than 280 characters require X Premium."}"#
        )
        do {
            _ = try await byokStrictFailEnv.adapter.send(payload: CapturePayload(text: longText))
            Issue.record("Expected serverError when singlePostOnly rejects >280 text")
        } catch let error as AdapterError {
            guard case let .serverError(statusCode, _) = error else {
                Issue.record("Expected serverError, got \(error)")
                return
            }
            #expect(statusCode == 403)
        }
        #expect(byokStrictFailEnv.transport.recordedRequests.count == 1)

        // 4. Typefully .singlePostWithThreadFallback succeeds as 1 post, or falls back on 400/422 length error
        let typPremiumEnv = try makeAdapter(mode: .typefullyAPI, longPostStrategy: .singlePostWithThreadFallback)
        typPremiumEnv.transport.enqueue(
            statusCode: 201,
            bodyString: #"{"id":"typ-long-1","x_published_url":"https://x.com/dandrift/status/777"}"#
        )
        let typPremiumReceipt = try await typPremiumEnv.adapter.send(payload: CapturePayload(text: longText))
        #expect(typPremiumReceipt.detail == "已以单条长文发布")
        let typSingleJSON = try decodeJSONObject(from: try #require(typPremiumEnv.transport.recordedRequests.first))
        let typSinglePosts = try #require(((typSingleJSON["platforms"] as? [String: Any])?["x"] as? [String: Any])?["posts"] as? [[String: Any]])
        #expect(typSinglePosts.count == 1)
        #expect(typSinglePosts[0]["text"] as? String == longText)

        let typFallbackEnv = try makeAdapter(mode: .typefullyAPI, longPostStrategy: .singlePostWithThreadFallback)
        typFallbackEnv.transport.enqueue(
            statusCode: 201,
            bodyString: #"{"media_id":"typ-med-fb","upload_url":"https://uploads.example.com/s3/fb"}"#
        )
        typFallbackEnv.transport.enqueue(statusCode: 200, bodyString: "")
        typFallbackEnv.transport.enqueue(
            statusCode: 422,
            bodyString: #"{"detail":"Post text exceeds 280 character limit for this X account."}"#
        )
        typFallbackEnv.transport.enqueue(
            statusCode: 201,
            bodyString: #"{"id":"typ-fb-draft","x_published_url":"https://x.com/dandrift/status/778"}"#
        )
        let typFallbackReceipt = try await typFallbackEnv.adapter.send(
            payload: CapturePayload(text: longText, images: [img])
        )
        #expect(typFallbackReceipt.detail == "单条长文超出账号限制，已自动降级拆分为 \(expectedSegments.count) 条 Thread 发布")
        // 2 media steps + 1 rejected single draft + 1 fallback thread draft
        #expect(typFallbackEnv.transport.recordedRequests.count == 4)
        let typFallbackJSON = try decodeJSONObject(from: try #require(typFallbackEnv.transport.recordedRequests.last))
        let typFallbackPosts = try #require(((typFallbackJSON["platforms"] as? [String: Any])?["x"] as? [String: Any])?["posts"] as? [[String: Any]])
        #expect(typFallbackPosts.count == expectedSegments.count)
        #expect(typFallbackPosts[0]["media_ids"] as? [String] == ["typ-med-fb"])

        // 5. Buffer .singlePostWithThreadFallback succeeds as 1 post, or falls back on GraphQL MutationError (preserving .warning without MediaHosting)
        let bufPremiumEnv = try makeAdapter(mode: .bufferAPI, longPostStrategy: .singlePostOnly)
        bufPremiumEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"createPost":{"__typename":"PostActionSuccess","post":{"id":"buf-long-1","status":"sent"}}}}"#
        )
        let bufPremiumReceipt = try await bufPremiumEnv.adapter.send(payload: CapturePayload(text: longText))
        #expect(bufPremiumReceipt.detail == "已以单条长文发布")
        let bufSingleBody = try decodeJSONObject(from: try #require(bufPremiumEnv.transport.recordedRequests.first))
        let bufSingleInput = try #require((bufSingleBody["variables"] as? [String: Any])?["input"] as? [String: Any])
        #expect(bufSingleInput["text"] as? String == longText)
        #expect(bufSingleInput["metadata"] == nil)

        let bufFallbackEnv = try makeAdapter(
            mode: .bufferAPI,
            longPostStrategy: .singlePostWithThreadFallback,
            mediaHost: MockMediaHost(isConfigured: false)
        )
        bufFallbackEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"createPost":{"__typename":"MutationError","message":"Post text exceeds the 280 character limit for X."}}}"#
        )
        bufFallbackEnv.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"createPost":{"__typename":"PostActionSuccess","post":{"id":"buf-fb-1","status":"sent"}}}}"#
        )
        let bufFallbackReceipt = try await bufFallbackEnv.adapter.send(
            payload: CapturePayload(text: longText, images: [img])
        )
        guard case .warning = bufFallbackReceipt.status else {
            Issue.record("Expected .warning when MediaHosting is unconfigured during Buffer fallback")
            return
        }
        #expect(bufFallbackReceipt.detail == "单条长文超出账号限制，已自动降级拆分为 \(expectedSegments.count) 条 Thread 发布")
        #expect(bufFallbackEnv.transport.recordedRequests.count == 2)
        let bufFallbackBody = try decodeJSONObject(from: try #require(bufFallbackEnv.transport.recordedRequests.last))
        let bufFallbackInput = try #require((bufFallbackBody["variables"] as? [String: Any])?["input"] as? [String: Any])
        let bufFallbackThread = try #require(((bufFallbackInput["metadata"] as? [String: Any])?["twitter"] as? [String: Any])?["thread"] as? [[String: Any]])
        #expect(bufFallbackThread.count == expectedSegments.count)
    }

    // MARK: - TC-X-20: 长文降级安全边界防误触

    @Test("TC-X-20: Never falls back on 401, non-length 403, 429, 500, timeout, or unrelated business errors")
    func singlePostFallbackSafetyBoundaries() async throws {
        let longText = Array(1...8).map { idx in
            "第\(idx)段：边界防护测试文本，确保任何鉴权、限流、服务端异常或网络超时绝不误触发拆条重发。"
        }.joined(separator: "\n\n")
        #expect(XTextCounter.count(longText).isOverLimit == true)

        // 1. BYOK 401 -> refresh fails -> unauthorized (no fallback)
        let byok401Env = try makeAdapter(mode: .oauth2PKCE, longPostStrategy: .singlePostWithThreadFallback)
        byok401Env.transport.enqueue(statusCode: 401, bodyString: #"{"title":"Unauthorized"}"#)
        byok401Env.transport.enqueue(statusCode: 401, bodyString: #"{"error":"invalid_grant"}"#)
        do {
            _ = try await byok401Env.adapter.send(payload: CapturePayload(text: longText))
            Issue.record("Expected unauthorized on 401")
        } catch let error as AdapterError {
            guard case .unauthorized = error else {
                Issue.record("Expected unauthorized, got \(error)")
                return
            }
        }
        // 1 tweet attempt + 1 refresh attempt (no thread retry)
        #expect(byok401Env.transport.recordedRequests.count == 2)

        // 2. BYOK 403 unrelated permission error -> serverError(403), NO fallback
        let byok403Env = try makeAdapter(mode: .oauth2PKCE, longPostStrategy: .singlePostWithThreadFallback)
        byok403Env.transport.enqueue(
            statusCode: 403,
            bodyString: #"{"title":"Forbidden","detail":"You are not allowed to create a Tweet with duplicate content."}"#
        )
        do {
            _ = try await byok403Env.adapter.send(payload: CapturePayload(text: longText))
            Issue.record("Expected serverError on duplicate content 403")
        } catch let error as AdapterError {
            guard case let .serverError(statusCode, _) = error else {
                Issue.record("Expected serverError, got \(error)")
                return
            }
            #expect(statusCode == 403)
        }
        #expect(byok403Env.transport.recordedRequests.count == 1)

        // 3. Typefully 403 invalid API key -> unauthorized (redacted), NO fallback
        let typ403Env = try makeAdapter(mode: .typefullyAPI, longPostStrategy: .singlePostWithThreadFallback)
        typ403Env.transport.enqueue(
            statusCode: 403,
            bodyString: #"{"detail":"Invalid API key Bearer \#(Self.sampleTypefullyAPIKey)"}"#
        )
        do {
            _ = try await typ403Env.adapter.send(payload: CapturePayload(text: longText))
            Issue.record("Expected unauthorized on Typefully 403")
        } catch let error as AdapterError {
            guard case let .unauthorized(message) = error else {
                Issue.record("Expected unauthorized, got \(error)")
                return
            }
            #expect(!message.contains(Self.sampleTypefullyAPIKey))
        }
        #expect(typ403Env.transport.recordedRequests.count == 1)

        // 4. Buffer 429 rate limit -> rateLimited, NO fallback
        let buf429Env = try makeAdapter(mode: .bufferAPI, longPostStrategy: .singlePostWithThreadFallback)
        buf429Env.transport.enqueue(
            statusCode: 429,
            headers: ["Retry-After": "45"],
            bodyString: #"{"message":"Too many requests"}"#
        )
        do {
            _ = try await buf429Env.adapter.send(payload: CapturePayload(text: longText))
            Issue.record("Expected rateLimited on Buffer 429")
        } catch let error as AdapterError {
            guard case let .rateLimited(retryAfter, _) = error else {
                Issue.record("Expected rateLimited, got \(error)")
                return
            }
            #expect(retryAfter == 45)
        }
        #expect(buf429Env.transport.recordedRequests.count == 1)

        // 5. BYOK 500 server error -> serverError(500), NO fallback
        let byok500Env = try makeAdapter(mode: .oauth2PKCE, longPostStrategy: .singlePostWithThreadFallback)
        byok500Env.transport.enqueue(statusCode: 500, bodyString: #"{"detail":"Upstream 280 internal error"}"#)
        do {
            _ = try await byok500Env.adapter.send(payload: CapturePayload(text: longText))
            Issue.record("Expected serverError(500)")
        } catch let error as AdapterError {
            guard case let .serverError(statusCode, _) = error else {
                Issue.record("Expected serverError, got \(error)")
                return
            }
            #expect(statusCode == 500)
        }
        #expect(byok500Env.transport.recordedRequests.count == 1)

        // 6. Typefully network timeout -> networkTimeout, NO fallback
        let typTimeoutEnv = try makeAdapter(mode: .typefullyAPI, longPostStrategy: .singlePostWithThreadFallback)
        typTimeoutEnv.transport.enqueue(error: URLError(.timedOut))
        do {
            _ = try await typTimeoutEnv.adapter.send(payload: CapturePayload(text: longText))
            Issue.record("Expected networkTimeout")
        } catch let error as AdapterError {
            #expect(error == .networkTimeout)
        }
        #expect(typTimeoutEnv.transport.recordedRequests.count == 1)
    }
}

private final class ConcurrentRefreshProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var _refreshCount = 0
    private var _initial401Count = 0
    private var _successTweetCount = 0

    var refreshCount: Int {
        lock.withLock { _refreshCount }
    }

    var initial401Count: Int {
        lock.withLock { _initial401Count }
    }

    var successTweetCount: Int {
        lock.withLock { _successTweetCount }
    }

    func incrementRefreshCount() -> Int {
        lock.withLock {
            _refreshCount += 1
            return _refreshCount
        }
    }

    func recordInitial401() -> Int {
        lock.withLock {
            _initial401Count += 1
            return _initial401Count
        }
    }

    func incrementSuccessTweetCount() -> Int {
        lock.withLock {
            _successTweetCount += 1
            return _successTweetCount
        }
    }
}
