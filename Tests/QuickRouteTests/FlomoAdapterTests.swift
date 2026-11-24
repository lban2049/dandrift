import Foundation
import QuickRouteAdapters
import QuickRouteCore
import Testing

@Suite("FlomoAdapter Tests")
struct FlomoAdapterTests {
    private static let defaultKeychainKey = "quickroute.flomo.webhook.test"
    private static let sampleToken = "test-flomo-token-placeholder"
    private static let sampleWebhookURL = "https://api.example.com/iwh/\(sampleToken)"

    // MARK: - Helpers

    private func makeConfig(
        id: UUID = UUID(),
        name: String = "flomo",
        kind: DestinationKind = .flomo,
        keychainKey: String = FlomoAdapterTests.defaultKeychainKey,
        imageFallbackMode: FlomoDestinationSettings.ImageFallbackMode = .textOnlyWithNotice
    ) -> DestinationConfig {
        DestinationConfig(
            id: id,
            kind: kind,
            name: name,
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 0,
            settings: .flomo(
                FlomoDestinationSettings(
                    webhookKeychainKey: keychainKey,
                    imageFallbackMode: imageFallbackMode
                )
            )
        )
    }

    private func makeAdapter(
        config: DestinationConfig? = nil,
        webhookURL: String? = FlomoAdapterTests.sampleWebhookURL,
        imageFallbackMode: FlomoDestinationSettings.ImageFallbackMode = .textOnlyWithNotice,
        mediaHost: MockMediaHost = MockMediaHost(isConfigured: false),
        transport: MockHTTPTransport = MockHTTPTransport(),
        dateProvider: FixedDateProvider = FixedDateProvider()
    ) throws -> (
        adapter: FlomoAdapter,
        config: DestinationConfig,
        keychain: InMemoryKeychainStore,
        transport: MockHTTPTransport,
        mediaHost: MockMediaHost,
        dateProvider: FixedDateProvider
    ) {
        let resolvedConfig = config ?? makeConfig(imageFallbackMode: imageFallbackMode)
        let keychain = InMemoryKeychainStore()
        if let webhookURL {
            let key: String
            if case let .flomo(settings) = resolvedConfig.settings {
                key = settings.webhookKeychainKey
            } else {
                key = Self.defaultKeychainKey
            }
            try keychain.set(webhookURL, forKey: key)
        }
        let adapter = FlomoAdapter(
            config: resolvedConfig,
            keychain: keychain,
            httpTransport: transport,
            mediaHost: mediaHost,
            dateProvider: dateProvider
        )
        return (adapter, resolvedConfig, keychain, transport, mediaHost, dateProvider)
    }

    private func decodeJSONContent(from request: URLRequest) throws -> String {
        let bodyData = try #require(request.httpBody)
        let object = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        let dict = try #require(object)
        return try #require(dict["content"] as? String)
    }

    // MARK: - TC-FLOMO-01: 配置校验

    @Test("TC-FLOMO-01: Fails validation when webhook URL is missing, empty, or not HTTPS")
    func validateConfigurationFailuresAndSuccess() throws {
        // 1. Missing credential in Keychain
        let missing = try makeAdapter(webhookURL: nil)
        #expect(throws: AdapterError.missingCredential(key: Self.defaultKeychainKey)) {
            try missing.adapter.validateConfiguration()
        }

        // 2. Empty / whitespace-only URL in Keychain
        let empty = try makeAdapter(webhookURL: "   \n ")
        #expect(throws: AdapterError.missingCredential(key: Self.defaultKeychainKey)) {
            try empty.adapter.validateConfiguration()
        }

        // 3. Non-HTTPS URL (http://)
        let insecureURL = "http://api.example.com/iwh/insecure-secret-token"
        let insecure = try makeAdapter(webhookURL: insecureURL)
        do {
            try insecure.adapter.validateConfiguration()
            Issue.record("Expected validateConfiguration() to fail for http:// URL")
        } catch let error as AdapterError {
            guard case let .invalidConfiguration(reason) = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
            #expect(!reason.contains("insecure-secret-token"))
        }

        // 4. Malformed URL without host
        let malformed = try makeAdapter(webhookURL: "https:///iwh/broken-token")
        do {
            try malformed.adapter.validateConfiguration()
            Issue.record("Expected validateConfiguration() to fail for malformed URL")
        } catch let error as AdapterError {
            guard case let .invalidConfiguration(reason) = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
            #expect(!reason.contains("broken-token"))
        }

        // 5. Empty keychain key name
        let emptyKeyConfig = makeConfig(keychainKey: "   ")
        let emptyKey = try makeAdapter(config: emptyKeyConfig, webhookURL: nil)
        do {
            try emptyKey.adapter.validateConfiguration()
            Issue.record("Expected validateConfiguration() to fail for empty keychain key")
        } catch let error as AdapterError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
        }

        // 6. Mismatched DestinationSettings type
        let mismatchedConfig = DestinationConfig(
            kind: .flomo,
            name: "Broken",
            isPublicChannel: false,
            settings: .jike(JikeDestinationSettings())
        )
        let mismatched = try makeAdapter(config: mismatchedConfig, webhookURL: nil)
        do {
            try mismatched.adapter.validateConfiguration()
            Issue.record("Expected validateConfiguration() to fail for mismatched settings")
        } catch let error as AdapterError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
        }

        // 7. Valid HTTPS URL passes validation
        let valid = try makeAdapter(webhookURL: Self.sampleWebhookURL)
        try valid.adapter.validateConfiguration()
    }

    // MARK: - TC-FLOMO-02: 纯文本发送

    @Test("TC-FLOMO-02: Sends plain text POST JSON and returns .published(remoteURL: nil)")
    func sendPlainTextSuccess() async throws {
        let fixedDate = Date(timeIntervalSince1970: 1_732_450_123)
        let env = try makeAdapter(dateProvider: FixedDateProvider(now: fixedDate))
        env.transport.enqueue(statusCode: 200, bodyString: #"{"code": 0, "message": "已记录"}"#)

        let payload = CapturePayload(text: "记录一条纯文本灵感 #QuickRoute")
        let receipt = try await env.adapter.send(payload: payload)

        #expect(receipt.destinationID == env.config.id)
        #expect(receipt.status == .published(remoteURL: nil))
        #expect(receipt.finishedAt == fixedDate)

        #expect(env.transport.recordedRequests.count == 1)
        let request = try #require(env.transport.recordedRequests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == Self.sampleWebhookURL)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(try decodeJSONContent(from: request) == payload.text)
    }

    @Test("TC-FLOMO-02: Rejects empty payload without making network requests")
    func rejectEmptyPayload() async throws {
        let env = try makeAdapter()
        let emptyPayload = CapturePayload(text: "   \n\t ")

        await #expect(throws: AdapterError.emptyPayload) {
            _ = try await env.adapter.send(payload: emptyPayload)
        }
        #expect(env.transport.recordedRequests.isEmpty)
    }

    // MARK: - TC-FLOMO-03: 带图 P0 降级提示

    @Test("TC-FLOMO-03: Sends text with .warning receipt in textOnlyWithNotice mode when images are present")
    func sendWithImagesInTextOnlyFallbackMode() async throws {
        let env = try makeAdapter(
            imageFallbackMode: .textOnlyWithNotice,
            mediaHost: MockMediaHost(isConfigured: true)
        )
        #expect(env.adapter.supportsImages == false)
        env.transport.enqueue(statusCode: 200, bodyString: #"{"code": 0, "message": "已记录"}"#)

        let payload = CapturePayload(
            text: "带图文字记录",
            images: [
                AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-test-1.png"), mimeType: "image/png"),
                AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-test-2.jpg"), mimeType: "image/jpeg")
            ]
        )
        let receipt = try await env.adapter.send(payload: payload)

        #expect(env.mediaHost.uploadedFiles.isEmpty)
        #expect(env.transport.recordedRequests.count == 1)
        let request = try #require(env.transport.recordedRequests.first)
        #expect(try decodeJSONContent(from: request) == "带图文字记录")

        guard case let .warning(message) = receipt.status else {
            Issue.record("Expected .warning status, got \(receipt.status)")
            return
        }
        #expect(!message.isEmpty)
        #expect(message.contains("文字"))
        #expect(message.contains("图片"))
    }

    @Test("TC-FLOMO-03: Falls back to .warning receipt when uploadToMediaHost is selected but mediaHost is unconfigured")
    func sendWithImagesWhenMediaHostUnconfigured() async throws {
        let env = try makeAdapter(
            imageFallbackMode: .uploadToMediaHost,
            mediaHost: MockMediaHost(isConfigured: false)
        )
        #expect(env.adapter.supportsImages == false)
        env.transport.enqueue(statusCode: 200, bodyString: #"{"code": 0, "message": "已记录"}"#)

        let payload = CapturePayload(
            text: "未配置图床时的文字内容",
            images: [
                AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-test-only.png"), mimeType: "image/png")
            ]
        )
        let receipt = try await env.adapter.send(payload: payload)

        #expect(env.mediaHost.uploadedFiles.isEmpty)
        #expect(env.transport.recordedRequests.count == 1)
        guard case let .warning(message) = receipt.status else {
            Issue.record("Expected .warning status when mediaHost is not configured, got \(receipt.status)")
            return
        }
        #expect(message.contains("文字"))
    }

    @Test("TC-FLOMO-03: Throws explicit AdapterError for image-only payload when images cannot be uploaded")
    func rejectImageOnlyPayloadWhenCannotUploadImages() async throws {
        let env = try makeAdapter(
            imageFallbackMode: .textOnlyWithNotice,
            mediaHost: MockMediaHost(isConfigured: false)
        )
        let imageOnlyPayload = CapturePayload(
            text: "   ",
            images: [
                AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-test-imgonly.png"), mimeType: "image/png")
            ]
        )

        do {
            _ = try await env.adapter.send(payload: imageOnlyPayload)
            Issue.record("Expected explicit AdapterError for image-only payload without media host")
        } catch let error as AdapterError {
            guard case let .mediaUploadFailed(reason) = error else {
                Issue.record("Expected AdapterError.mediaUploadFailed, got \(error)")
                return
            }
            #expect(reason.contains("图片"))
            #expect(!reason.contains(Self.sampleToken))
        }
        #expect(env.transport.recordedRequests.isEmpty)
    }

    // MARK: - TC-FLOMO-04: 带图接图床协议转链

    @Test("TC-FLOMO-04: Uploads images to MediaHosting and appends Markdown image links to content")
    func sendWithImagesUploadedToMediaHost() async throws {
        let mediaHost = MockMediaHost(isConfigured: true)
        let firstURL = try #require(URL(string: "https://cdn.example.com/media/img-1.png"))
        let secondURL = try #require(URL(string: "https://cdn.example.com/media/img-2.jpg"))
        mediaHost.enqueue(url: firstURL)
        mediaHost.enqueue(url: secondURL)

        let env = try makeAdapter(
            imageFallbackMode: .uploadToMediaHost,
            mediaHost: mediaHost
        )
        #expect(env.adapter.supportsImages == true)
        env.transport.enqueue(statusCode: 200, bodyString: #"{"code": 0, "message": "已记录"}"#)

        let img1Path = URL(fileURLWithPath: "/tmp/quickroute-test-a.png")
        let img2Path = URL(fileURLWithPath: "/tmp/quickroute-test-b.jpg")
        let payload = CapturePayload(
            text: "今天阅读心得",
            images: [
                AttachmentImage(localURL: img1Path, mimeType: "image/png"),
                AttachmentImage(localURL: img2Path, mimeType: "image/jpeg")
            ]
        )

        let receipt = try await env.adapter.send(payload: payload)
        #expect(receipt.status == .published(remoteURL: nil))

        #expect(mediaHost.uploadedFiles == [
            MockMediaHost.UploadedFileRecord(fileURL: img1Path, mimeType: "image/png"),
            MockMediaHost.UploadedFileRecord(fileURL: img2Path, mimeType: "image/jpeg")
        ])

        let request = try #require(env.transport.recordedRequests.first)
        let sentContent = try decodeJSONContent(from: request)
        #expect(sentContent == "今天阅读心得\n![](https://cdn.example.com/media/img-1.png)\n![](https://cdn.example.com/media/img-2.jpg)")
    }

    @Test("TC-FLOMO-04: Uploads image-only payload when MediaHosting is configured and sends Markdown link")
    func sendImageOnlyPayloadWithConfiguredMediaHost() async throws {
        let mediaHost = MockMediaHost(isConfigured: true)
        let uploadedURL = try #require(URL(string: "https://cdn.example.com/media/only.png"))
        mediaHost.enqueue(url: uploadedURL)

        let env = try makeAdapter(
            imageFallbackMode: .uploadToMediaHost,
            mediaHost: mediaHost
        )
        env.transport.enqueue(statusCode: 200, bodyString: #"{"code": 0, "message": "已记录"}"#)

        let payload = CapturePayload(
            text: "",
            images: [
                AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-test-only.png"), mimeType: "image/png")
            ]
        )

        let receipt = try await env.adapter.send(payload: payload)
        #expect(receipt.status == .published(remoteURL: nil))

        let request = try #require(env.transport.recordedRequests.first)
        let sentContent = try decodeJSONContent(from: request)
        #expect(sentContent == "![](https://cdn.example.com/media/only.png)")
    }

    @Test("TC-FLOMO-04: Aborts flomo request when MediaHosting upload fails")
    func abortWhenMediaHostUploadFails() async throws {
        let mediaHost = MockMediaHost(isConfigured: true)
        mediaHost.enqueue(error: AdapterError.mediaUploadFailed(reason: "图床返回 503"))

        let env = try makeAdapter(
            imageFallbackMode: .uploadToMediaHost,
            mediaHost: mediaHost
        )

        let payload = CapturePayload(
            text: "测试上传失败",
            images: [
                AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-test-fail.png"), mimeType: "image/png")
            ]
        )

        await #expect(throws: AdapterError.mediaUploadFailed(reason: "图床返回 503")) {
            _ = try await env.adapter.send(payload: payload)
        }
        #expect(env.transport.recordedRequests.isEmpty)
    }

    // MARK: - TC-FLOMO-05: 服务端错误透传、脱敏与 testConnection

    @Test("TC-FLOMO-05: Maps non-2xx HTTP status to AdapterError.serverError and redacts webhook token")
    func serverErrorHTTPStatusRedactsSecret() async throws {
        let env = try makeAdapter()
        env.transport.enqueue(
            statusCode: 502,
            bodyString: "Bad Gateway calling \(Self.sampleWebhookURL) with token \(Self.sampleToken)"
        )

        do {
            _ = try await env.adapter.send(payload: CapturePayload(text: "测试 502 错误"))
            Issue.record("Expected AdapterError.serverError for HTTP 502")
        } catch let error as AdapterError {
            guard case let .serverError(statusCode, bodySnippet) = error else {
                Issue.record("Expected AdapterError.serverError, got \(error)")
                return
            }
            #expect(statusCode == 502)
            #expect(!bodySnippet.contains(Self.sampleToken))
            #expect(!bodySnippet.contains(Self.sampleWebhookURL))
            #expect(bodySnippet.contains("[REDACTED]"))
            #expect(!(error.errorDescription ?? "").contains(Self.sampleToken))
        }
    }

    @Test("TC-FLOMO-05: Maps JSON code != 0 on HTTP 200 to AdapterError.serverError and redacts token")
    func serverErrorJSONNonZeroCodeRedactsSecret() async throws {
        let env = try makeAdapter()
        env.transport.enqueue(
            statusCode: 200,
            bodyString: #"{"code": -1, "message": "无效 webhook: \#(Self.sampleWebhookURL) (#\(Self.sampleToken))"}"#
        )

        do {
            _ = try await env.adapter.send(payload: CapturePayload(text: "测试业务错误码"))
            Issue.record("Expected AdapterError.serverError for code != 0")
        } catch let error as AdapterError {
            guard case let .serverError(statusCode, bodySnippet) = error else {
                Issue.record("Expected AdapterError.serverError, got \(error)")
                return
            }
            #expect(statusCode == 200)
            #expect(bodySnippet.contains("-1"))
            #expect(!bodySnippet.contains(Self.sampleToken))
            #expect(!bodySnippet.contains(Self.sampleWebhookURL))
            #expect(!(error.errorDescription ?? "").contains(Self.sampleToken))
        }
    }

    @Test("TC-FLOMO-05: Maps invalid JSON response on HTTP 200 to AdapterError.serverError")
    func serverErrorInvalidJSONOn200() async throws {
        let env = try makeAdapter()
        env.transport.enqueue(statusCode: 200, bodyString: "<html>\(Self.sampleToken)</html>")

        do {
            _ = try await env.adapter.send(payload: CapturePayload(text: "测试非 JSON 响应"))
            Issue.record("Expected AdapterError.serverError for non-JSON 200 response")
        } catch let error as AdapterError {
            guard case let .serverError(statusCode, bodySnippet) = error else {
                Issue.record("Expected AdapterError.serverError, got \(error)")
                return
            }
            #expect(statusCode == 200)
            #expect(!bodySnippet.contains(Self.sampleToken))
        }
    }

    @Test("TC-FLOMO-05: testConnection validates config without leaking token or posting notes")
    func testConnectionBehavior() async throws {
        // Valid configuration returns clean status message without posting a memo
        let valid = try makeAdapter()
        let statusMessage = try await valid.adapter.testConnection()
        #expect(statusMessage.contains("api.example.com"))
        #expect(!statusMessage.contains(Self.sampleToken))
        #expect(valid.transport.recordedRequests.isEmpty)

        // Missing credential fails cleanly
        let missing = try makeAdapter(webhookURL: nil)
        await #expect(throws: AdapterError.missingCredential(key: Self.defaultKeychainKey)) {
            _ = try await missing.adapter.testConnection()
        }

        // Invalid non-HTTPS URL fails cleanly without leaking token
        let invalid = try makeAdapter(webhookURL: "http://api.example.com/iwh/\(Self.sampleToken)")
        do {
            _ = try await invalid.adapter.testConnection()
            Issue.record("Expected testConnection() to fail for http:// URL")
        } catch let error as AdapterError {
            guard case .invalidConfiguration = error else {
                Issue.record("Expected invalidConfiguration, got \(error)")
                return
            }
            #expect(!(error.errorDescription ?? "").contains(Self.sampleToken))
        }
    }
}
