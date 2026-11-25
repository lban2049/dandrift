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

    // MARK: - Helpers

    private func makeConfig(
        id: UUID = UUID(),
        name: String = "X",
        kind: DestinationKind = .x,
        mode: XDestinationSettings.Mode = .oauth2PKCE,
        clientID: String = XAdapterTests.sampleClientID,
        oauthRedirectURI: String = XAdapterTests.sampleRedirectURI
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
                    oauthRedirectURI: oauthRedirectURI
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
        transport: MockHTTPTransport = MockHTTPTransport(),
        clipboard: MockClipboardService = MockClipboardService(),
        workspace: MockWorkspaceOpener = MockWorkspaceOpener(),
        dateProvider: FixedDateProvider = FixedDateProvider(),
        tokenRefreshCoordinator: XTokenRefreshCoordinator = XTokenRefreshCoordinator()
    ) throws -> (
        adapter: XAdapter,
        config: DestinationConfig,
        keychain: InMemoryKeychainStore,
        transport: MockHTTPTransport,
        clipboard: MockClipboardService,
        workspace: MockWorkspaceOpener,
        dateProvider: FixedDateProvider
    ) {
        let resolvedConfig = config ?? makeConfig(
            mode: mode,
            clientID: clientID,
            oauthRedirectURI: oauthRedirectURI
        )
        let keychain = InMemoryKeychainStore()
        if let accessToken {
            try keychain.set(accessToken, forKey: XOAuthPKCE.defaultAccessTokenKeychainKey)
        }
        if let refreshToken {
            try keychain.set(refreshToken, forKey: XOAuthPKCE.defaultRefreshTokenKeychainKey)
        }

        let adapter = XAdapter(
            config: resolvedConfig,
            keychain: keychain,
            httpTransport: transport,
            clipboard: clipboard,
            workspace: workspace,
            dateProvider: dateProvider,
            tokenRefreshCoordinator: tokenRefreshCoordinator
        )
        return (adapter, resolvedConfig, keychain, transport, clipboard, workspace, dateProvider)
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

    // MARK: - Additional Boundary Checks

    @Test("Rejects empty payload and >4 images cleanly")
    func rejectsEmptyPayloadAndExcessiveImages() async throws {
        let env = try makeAdapter(mode: .oauth2PKCE)
        await #expect(throws: AdapterError.emptyPayload) {
            _ = try await env.adapter.send(payload: CapturePayload(text: "   \n  "))
        }

        let tempDir = try TestTempDirectory(prefix: "x-max-images")
        let images = try (1...5).map { index in
            try createTempImage(in: tempDir, name: "img-\(index).png", bytes: [UInt8(index)])
        }

        do {
            _ = try await env.adapter.send(payload: CapturePayload(text: "Too many images", images: images))
            Issue.record("Expected AdapterError.mediaUploadFailed for >4 images")
        } catch let error as AdapterError {
            guard case .mediaUploadFailed = error else {
                Issue.record("Expected mediaUploadFailed, got \(error)")
                return
            }
        }
        #expect(env.transport.recordedRequests.isEmpty)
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
