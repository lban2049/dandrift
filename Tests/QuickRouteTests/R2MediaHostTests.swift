import CryptoKit
import Foundation
import QuickRouteAdapters
import QuickRouteCore
import Testing

@Suite("R2MediaHost AWS SigV4 & Media Hosting Tests")
struct R2MediaHostTests {
    private static let accessKeyIDKey = "quickroute.media.r2.access_key_id.test"
    private static let secretAccessKeyKey = "quickroute.media.r2.secret_access_key.test"
    private static let sampleAccessKeyID = "test-r2-access-key-id-001"
    private static let sampleSecretAccessKey = "test-r2-secret-access-key-xyz-987654"
    private static let sampleEndpoint = "https://acc123456.r2.cloudflarestorage.com"
    private static let sampleBucket = "quickroute-media"
    private static let samplePublicBase = "https://img.example.com"

    // MARK: - Helpers

    private func makeSettings(
        isEnabled: Bool = true,
        endpointURL: String = R2MediaHostTests.sampleEndpoint,
        bucketName: String = R2MediaHostTests.sampleBucket,
        publicBaseURL: String = R2MediaHostTests.samplePublicBase,
        keyPrefix: String = "quickroute/",
        region: String = "auto"
    ) -> MediaHostingSettings {
        MediaHostingSettings(
            isEnabled: isEnabled,
            endpointURL: endpointURL,
            bucketName: bucketName,
            publicBaseURL: publicBaseURL,
            keyPrefix: keyPrefix,
            region: region,
            accessKeyIDKeychainKey: Self.accessKeyIDKey,
            secretAccessKeyKeychainKey: Self.secretAccessKeyKey
        )
    }

    private func makeHost(
        settings: MediaHostingSettings? = nil,
        accessKeyID: String? = R2MediaHostTests.sampleAccessKeyID,
        secretAccessKey: String? = R2MediaHostTests.sampleSecretAccessKey,
        transport: MockHTTPTransport = MockHTTPTransport(),
        dateProvider: FixedDateProvider = FixedDateProvider(now: Date(timeIntervalSince1970: 1_764_131_400)),
        objectKeyGenerator: (@Sendable (String, Date, URL) -> String)? = nil
    ) throws -> (
        host: R2MediaHost,
        keychain: InMemoryKeychainStore,
        transport: MockHTTPTransport,
        dateProvider: FixedDateProvider
    ) {
        let resolvedSettings = settings ?? makeSettings()
        let keychain = InMemoryKeychainStore()
        if let accessKeyID {
            try keychain.set(accessKeyID, forKey: resolvedSettings.accessKeyIDKeychainKey)
        }
        if let secretAccessKey {
            try keychain.set(secretAccessKey, forKey: resolvedSettings.secretAccessKeyKeychainKey)
        }

        let host: R2MediaHost
        if let objectKeyGenerator {
            host = R2MediaHost(
                settings: resolvedSettings,
                keychain: keychain,
                httpTransport: transport,
                dateProvider: dateProvider,
                objectKeyGenerator: objectKeyGenerator
            )
        } else {
            host = R2MediaHost(
                settings: resolvedSettings,
                keychain: keychain,
                httpTransport: transport,
                dateProvider: dateProvider
            )
        }
        return (host, keychain, transport, dateProvider)
    }

    private func expectedSigV4Signature(
        method: String,
        canonicalURI: String,
        hostHeader: String,
        amzDate: String,
        dateStamp: String,
        region: String,
        contentType: String?,
        payloadHash: String,
        secretAccessKey: String
    ) -> String {
        var headerPairs: [(String, String)] = [
            ("host", hostHeader),
            ("x-amz-content-sha256", payloadHash),
            ("x-amz-date", amzDate)
        ]
        if let contentType {
            headerPairs.append(("content-type", contentType))
        }
        headerPairs.sort { $0.0 < $1.0 }

        let canonicalHeaders = headerPairs.map { "\($0.0):\($0.1)\n" }.joined()
        let signedHeaders = headerPairs.map(\.0).joined(separator: ";")

        let canonicalRequest = [
            method,
            canonicalURI,
            "",
            canonicalHeaders + "\n" + signedHeaders,
            payloadHash
        ].joined(separator: "\n")

        let canonicalHash = SHA256.hash(data: Data(canonicalRequest.utf8))
            .map { String(format: "%02x", $0) }
            .joined()

        let scope = "\(dateStamp)/\(region)/s3/aws4_request"
        let stringToSign = "AWS4-HMAC-SHA256\n\(amzDate)\n\(scope)\n\(canonicalHash)"

        func hmac(_ key: Data, _ msg: String) -> Data {
            let symKey = SymmetricKey(data: key)
            let auth = HMAC<SHA256>.authenticationCode(for: Data(msg.utf8), using: symKey)
            return Data(auth)
        }

        let kDate = hmac(Data(("AWS4" + secretAccessKey).utf8), dateStamp)
        let kRegion = hmac(kDate, region)
        let kService = hmac(kRegion, "s3")
        let kSigning = hmac(kService, "aws4_request")
        let sigData = hmac(kSigning, stringToSign)
        return sigData.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - TC-R2-01: Configuration & credential readiness validation

    @Test("TC-R2-01: Reports isConfigured and validates endpoint, bucket, publicBaseURL, region, and Keychain credentials")
    func configurationAndCredentialValidation() throws {
        // 1. Disabled
        let disabled = try makeHost(settings: makeSettings(isEnabled: false))
        #expect(disabled.host.isConfigured == false)
        #expect(throws: AdapterError.self) {
            try disabled.host.validateConfiguration()
        }

        // 2. Non-HTTPS endpointURL
        let httpEndpoint = try makeHost(settings: makeSettings(endpointURL: "http://acc.r2.cloudflarestorage.com"))
        #expect(httpEndpoint.host.isConfigured == false)
        #expect(throws: AdapterError.self) {
            try httpEndpoint.host.validateConfiguration()
        }

        // 3. Empty bucketName
        let emptyBucket = try makeHost(settings: makeSettings(bucketName: "   "))
        #expect(emptyBucket.host.isConfigured == false)
        #expect(throws: AdapterError.self) {
            try emptyBucket.host.validateConfiguration()
        }

        // 4. Non-HTTPS publicBaseURL
        let httpPublic = try makeHost(settings: makeSettings(publicBaseURL: "http://img.example.com"))
        #expect(httpPublic.host.isConfigured == false)
        #expect(throws: AdapterError.self) {
            try httpPublic.host.validateConfiguration()
        }

        // 5. Empty region
        let emptyRegion = try makeHost(settings: makeSettings(region: "  "))
        #expect(emptyRegion.host.isConfigured == false)
        #expect(throws: AdapterError.self) {
            try emptyRegion.host.validateConfiguration()
        }

        // 6. Missing Access Key ID in Keychain
        let missingAK = try makeHost(accessKeyID: nil)
        #expect(missingAK.host.isConfigured == false)
        #expect(throws: AdapterError.missingCredential(key: Self.accessKeyIDKey)) {
            try missingAK.host.validateConfiguration()
        }

        // 7. Missing Secret Access Key in Keychain
        let missingSK = try makeHost(secretAccessKey: "  ")
        #expect(missingSK.host.isConfigured == false)
        #expect(throws: AdapterError.missingCredential(key: Self.secretAccessKeyKey)) {
            try missingSK.host.validateConfiguration()
        }

        // 8. Complete valid config
        let valid = try makeHost()
        #expect(valid.host.isConfigured == true)
        try valid.host.validateConfiguration()
    }

    // MARK: - TC-R2-02: AWS SigV4 signature & PUT upload

    @Test("TC-R2-02: Signs PUT request with AWS SigV4 and returns normalized public HTTPS URL")
    func awsSigV4SigningAndUploadSuccess() async throws {
        let tempDir = try TestTempDirectory(prefix: "r2-upload")
        defer { tempDir.cleanup() }

        let imageURL = tempDir.fileURL(named: "screenshot.png")
        let imageBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x42])
        try imageBytes.write(to: imageURL)

        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = 2026
        components.month = 11
        components.day = 26
        components.hour = 4
        components.minute = 30
        components.second = 15
        let fixedDate = try #require(components.date)

        let env = try makeHost(
            settings: makeSettings(
                endpointURL: "\(Self.sampleEndpoint)/",
                bucketName: Self.sampleBucket,
                publicBaseURL: "\(Self.samplePublicBase)/cdn/",
                keyPrefix: "/quickroute/",
                region: "auto"
            ),
            dateProvider: FixedDateProvider(now: fixedDate),
            objectKeyGenerator: { prefix, _, _ in
                prefix.isEmpty ? "2026/11/26/fixed-id.png" : "\(prefix)/2026/11/26/fixed-id.png"
            }
        )
        env.transport.enqueue(statusCode: 200, bodyString: "")

        let publicURL = try await env.host.uploadImage(at: imageURL, mimeType: "image/png")
        #expect(publicURL.absoluteString == "https://img.example.com/cdn/quickroute/2026/11/26/fixed-id.png")
        #expect(env.transport.recordedRequests.count == 1)

        let request = try #require(env.transport.recordedRequests.first)
        #expect(request.httpMethod == "PUT")
        #expect(
            request.url?.absoluteString
                == "https://acc123456.r2.cloudflarestorage.com/quickroute-media/quickroute/2026/11/26/fixed-id.png"
        )
        #expect(request.httpBody == imageBytes)

        let payloadHash = SHA256.hash(data: imageBytes).map { String(format: "%02x", $0) }.joined()
        #expect(request.value(forHTTPHeaderField: "Host") == "acc123456.r2.cloudflarestorage.com")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "image/png")
        #expect(request.value(forHTTPHeaderField: "x-amz-date") == "20261126T043015Z")
        #expect(request.value(forHTTPHeaderField: "x-amz-content-sha256") == payloadHash)

        let expectedSignature = expectedSigV4Signature(
            method: "PUT",
            canonicalURI: "/quickroute-media/quickroute/2026/11/26/fixed-id.png",
            hostHeader: "acc123456.r2.cloudflarestorage.com",
            amzDate: "20261126T043015Z",
            dateStamp: "20261126",
            region: "auto",
            contentType: "image/png",
            payloadHash: payloadHash,
            secretAccessKey: Self.sampleSecretAccessKey
        )
        let expectedAuth =
            "AWS4-HMAC-SHA256 Credential=\(Self.sampleAccessKeyID)/20261126/auto/s3/aws4_request, "
            + "SignedHeaders=content-type;host;x-amz-content-sha256;x-amz-date, "
            + "Signature=\(expectedSignature)"
        #expect(request.value(forHTTPHeaderField: "Authorization") == expectedAuth)

        // Default key generator normalizes prefixes and preserves extension
        let key1 = R2MediaHost.defaultObjectKey(prefix: " /captures/nested/ ", now: fixedDate, fileURL: imageURL)
        #expect(key1.hasPrefix("captures/nested/2026/11/26/"))
        #expect(key1.hasSuffix(".png"))

        let jpgURL = tempDir.fileURL(named: "photo.jpg")
        let key2 = R2MediaHost.defaultObjectKey(prefix: "   ", now: fixedDate, fileURL: jpgURL)
        #expect(key2.hasPrefix("2026/11/26/"))
        #expect(key2.hasSuffix(".jpg"))
    }

    // MARK: - TC-R2-03: testConnection probe upload and cleanup tolerance

    @Test("TC-R2-03: testConnection uploads signed probe, tolerates cleanup 403, and fails cleanly on PUT error")
    func testConnectionBehavior() async throws {
        // 1. PUT 200 + DELETE 204
        let env = try makeHost()
        env.transport.enqueue(statusCode: 200)
        env.transport.enqueue(statusCode: 204)

        let summary = try await env.host.testConnection()
        #expect(summary.contains(Self.sampleBucket))
        #expect(summary.contains("img.example.com"))
        #expect(!summary.contains(Self.sampleAccessKeyID))
        #expect(!summary.contains(Self.sampleSecretAccessKey))
        #expect(env.transport.recordedRequests.count == 2)
        #expect(env.transport.recordedRequests[0].httpMethod == "PUT")
        #expect(env.transport.recordedRequests[1].httpMethod == "DELETE")
        #expect(env.transport.recordedRequests[0].url == env.transport.recordedRequests[1].url)

        // 2. PUT 200 + DELETE 403 (write-only token still passes testConnection)
        let writeOnlyEnv = try makeHost()
        writeOnlyEnv.transport.enqueue(statusCode: 200)
        writeOnlyEnv.transport.enqueue(statusCode: 403, bodyString: "AccessDenied")

        let writeOnlySummary = try await writeOnlyEnv.host.testConnection()
        #expect(writeOnlySummary.contains(Self.sampleBucket))
        #expect(writeOnlyEnv.transport.recordedRequests.count == 2)

        // 3. PUT 403 -> throws unauthorized with redacted secrets
        let deniedEnv = try makeHost()
        deniedEnv.transport.enqueue(
            statusCode: 403,
            bodyString: "<Error><Code>SignatureDoesNotMatch</Code><Message>Bad key \(Self.sampleAccessKeyID) and \(Self.sampleSecretAccessKey)</Message></Error>"
        )

        do {
            _ = try await deniedEnv.host.testConnection()
            Issue.record("Expected unauthorized error on probe PUT 403")
        } catch let error as AdapterError {
            guard case let .unauthorized(message) = error else {
                Issue.record("Expected .unauthorized, got \(error)")
                return
            }
            #expect(message.contains("SignatureDoesNotMatch"))
            #expect(!message.contains(Self.sampleAccessKeyID))
            #expect(!message.contains(Self.sampleSecretAccessKey))
            #expect(message.contains("[REDACTED]"))
        }
    }

    // MARK: - TC-R2-04: Error mapping and strict secret/signature redaction

    @Test("TC-R2-04: Maps 401/403/429/500/timeout/file errors and redacts credentials and signatures")
    func errorMappingAndSecretRedaction() async throws {
        let tempDir = try TestTempDirectory(prefix: "r2-errors")
        defer { tempDir.cleanup() }
        let fileURL = tempDir.fileURL(named: "test.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: fileURL)

        let fakeSig = String(repeating: "a1b2c3d4", count: 8) // 64 hex chars

        // 1. 403 with S3 XML and leaked secrets/signature -> .unauthorized & fully redacted
        let env403 = try makeHost()
        env403.transport.enqueue(
            statusCode: 403,
            bodyString: """
            <Error>
              <Code>InvalidAccessKeyId</Code>
              <Message>Credential=\(Self.sampleAccessKeyID)/20261126/auto/s3/aws4_request Signature=\(fakeSig) secret=\(Self.sampleSecretAccessKey)</Message>
            </Error>
            """
        )
        do {
            _ = try await env403.host.uploadImage(at: fileURL, mimeType: "image/png")
            Issue.record("Expected .unauthorized for HTTP 403")
        } catch let error as AdapterError {
            guard case let .unauthorized(message) = error else {
                Issue.record("Expected .unauthorized, got \(error)")
                return
            }
            #expect(message.contains("InvalidAccessKeyId"))
            #expect(!message.contains(Self.sampleAccessKeyID))
            #expect(!message.contains(Self.sampleSecretAccessKey))
            #expect(!message.contains(fakeSig))
        }

        // 2. 429 with Retry-After -> .rateLimited
        let env429 = try makeHost()
        env429.transport.enqueue(statusCode: 429, headers: ["Retry-After": "12"], bodyString: "SlowDown")
        do {
            _ = try await env429.host.uploadImage(at: fileURL, mimeType: "image/png")
            Issue.record("Expected .rateLimited for HTTP 429")
        } catch let error as AdapterError {
            guard case let .rateLimited(retryAfter, _) = error else {
                Issue.record("Expected .rateLimited, got \(error)")
                return
            }
            #expect(retryAfter == 12)
        }

        // 3. 500 -> .mediaUploadFailed with redacted secrets
        let env500 = try makeHost()
        env500.transport.enqueue(
            statusCode: 500,
            bodyString: "InternalError: AWS4-HMAC-SHA256 Credential=\(Self.sampleAccessKeyID)/x, Signature=\(fakeSig) \(Self.sampleSecretAccessKey)"
        )
        do {
            _ = try await env500.host.uploadImage(at: fileURL, mimeType: "image/png")
            Issue.record("Expected .mediaUploadFailed for HTTP 500")
        } catch let error as AdapterError {
            guard case let .mediaUploadFailed(reason) = error else {
                Issue.record("Expected .mediaUploadFailed, got \(error)")
                return
            }
            #expect(!reason.contains(Self.sampleAccessKeyID))
            #expect(!reason.contains(Self.sampleSecretAccessKey))
            #expect(!reason.contains(fakeSig))
        }

        // 4. Timeout -> .networkTimeout
        let envTimeout = try makeHost()
        envTimeout.transport.enqueue(error: URLError(.timedOut))
        await #expect(throws: AdapterError.networkTimeout) {
            _ = try await envTimeout.host.uploadImage(at: fileURL, mimeType: "image/png")
        }

        // 5. Missing local file -> .mediaUploadFailed without network request
        let envMissingFile = try makeHost()
        let missingURL = tempDir.fileURL(named: "does-not-exist.png")
        do {
            _ = try await envMissingFile.host.uploadImage(at: missingURL, mimeType: "image/png")
            Issue.record("Expected .mediaUploadFailed for missing file")
        } catch let error as AdapterError {
            guard case .mediaUploadFailed = error else {
                Issue.record("Expected .mediaUploadFailed, got \(error)")
                return
            }
        }
        #expect(envMissingFile.transport.recordedRequests.isEmpty)
    }

    // MARK: - TC-R2-06: End-to-end linkage via AdapterRegistry

    @Test("TC-R2-06: Integrates R2MediaHost via AdapterRegistry into FlomoAdapter, XAdapter (Buffer), and CustomWebhookAdapter")
    func endToEndLinkageWithAdapters() async throws {
        let tempDir = try TestTempDirectory(prefix: "r2-e2e")
        defer { tempDir.cleanup() }

        let imageURL = tempDir.fileURL(named: "capture.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x01]).write(to: imageURL)

        let keychain = InMemoryKeychainStore()
        try keychain.set(Self.sampleAccessKeyID, forKey: Self.accessKeyIDKey)
        try keychain.set(Self.sampleSecretAccessKey, forKey: Self.secretAccessKeyKey)
        try keychain.set("https://api.example.com/iwh/test-flomo", forKey: "quickroute.flomo.webhook")
        try keychain.set("test-buffer-api-key", forKey: XDestinationSettings.defaultBufferAPIKeyKeychainKey)

        let transport = MockHTTPTransport { request in
            let host = request.url?.host ?? ""
            if host == "acc123456.r2.cloudflarestorage.com" {
                return HTTPResponseData(statusCode: 200)
            }
            if host == "api.buffer.com" {
                return HTTPResponseData(
                    statusCode: 200,
                    body: Data(#"{"data":{"createPost":{"__typename":"PostActionSuccess","post":{"id":"buf-r2-1"}}}}"#.utf8)
                )
            }
            if request.url?.path.hasPrefix("/iwh/") == true {
                return HTTPResponseData(statusCode: 200, body: Data(#"{"code":0}"#.utf8))
            }
            return HTTPResponseData(statusCode: 201, body: Data(#"{"ok":true}"#.utf8))
        }

        let r2Host = R2MediaHost(
            settings: makeSettings(),
            keychain: keychain,
            httpTransport: transport,
            objectKeyGenerator: { prefix, _, _ in "\(prefix)/fixed.png" }
        )
        #expect(r2Host.isConfigured == true)

        let registry = AdapterRegistry(
            dependencies: AdapterDependencies(
                keychain: keychain,
                httpTransport: transport,
                clipboard: MockClipboardService(),
                workspace: MockWorkspaceOpener(),
                mediaHost: r2Host
            )
        )

        let flomoConfig = DestinationConfig(
            kind: .flomo,
            name: "flomo",
            isPublicChannel: false,
            settings: .flomo(FlomoDestinationSettings())
        )
        let bufferConfig = DestinationConfig(
            kind: .x,
            name: "X",
            isPublicChannel: true,
            settings: .x(XDestinationSettings(mode: .bufferAPI, bufferChannelID: "ch_1"))
        )
        let webhookConfig = DestinationConfig(
            kind: .customWebhook,
            name: "个人站",
            isPublicChannel: false,
            settings: .customWebhook(
                CustomWebhookSettings(
                    method: .post,
                    endpointURL: "https://api.example.com/v1/notes",
                    mediaUploadStep: CustomWebhookSettings.MediaUploadStep(isEnabled: false),
                    bodyTemplate: #"{"text":{{text_json}},"images":{{image_urls_json_array}},"cover":{{first_image_url_json}}}"#
                )
            )
        )

        let flomoAdapter = try #require(registry.makeAdapter(for: flomoConfig))
        let bufferAdapter = try #require(registry.makeAdapter(for: bufferConfig))
        let webhookAdapter = try #require(registry.makeAdapter(for: webhookConfig))

        #expect(flomoAdapter.supportsImages == true)
        #expect(bufferAdapter.supportsImages == true)
        #expect(webhookAdapter.supportsImages == true)

        let payload = CapturePayload(
            text: "测试 R2 全链路发图",
            images: [AttachmentImage(localURL: imageURL, mimeType: "image/png")]
        )

        let flomoReceipt = try await flomoAdapter.send(payload: payload)
        #expect(flomoReceipt.status == .published(remoteURL: nil))

        let bufferReceipt = try await bufferAdapter.send(payload: payload)
        #expect(bufferReceipt.status == .published(remoteURL: nil))

        let webhookReceipt = try await webhookAdapter.send(payload: payload)
        #expect(webhookReceipt.status == .published(remoteURL: nil))

        let expectedImageURL = "https://img.example.com/quickroute/fixed.png"
        let r2Puts = transport.recordedRequests.filter { $0.url?.host == "acc123456.r2.cloudflarestorage.com" }
        #expect(r2Puts.count == 3)

        let flomoReq = try #require(transport.recordedRequests.first { $0.url?.path.hasPrefix("/iwh/") == true })
        let flomoData = try #require(flomoReq.httpBody)
        let flomoBody = try #require(try JSONSerialization.jsonObject(with: flomoData) as? [String: Any])
        #expect(flomoBody["content"] as? String == "测试 R2 全链路发图\n![](\(expectedImageURL))")

        let bufferReq = try #require(transport.recordedRequests.first { $0.url?.host == "api.buffer.com" })
        let bufferData = try #require(bufferReq.httpBody)
        let bufferBody = try #require(try JSONSerialization.jsonObject(with: bufferData) as? [String: Any])
        let bufferInput = try #require((bufferBody["variables"] as? [String: Any])?["input"] as? [String: Any])
        let assets = try #require(bufferInput["assets"] as? [[String: Any]])
        #expect((assets.first?["image"] as? [String: Any])?["url"] as? String == expectedImageURL)

        let webhookReq = try #require(transport.recordedRequests.first { $0.url?.path == "/v1/notes" })
        let webhookData = try #require(webhookReq.httpBody)
        let webhookBody = try #require(try JSONSerialization.jsonObject(with: webhookData) as? [String: Any])
        #expect(webhookBody["images"] as? [String] == [expectedImageURL])
        #expect(webhookBody["cover"] as? String == expectedImageURL)
    }
}
