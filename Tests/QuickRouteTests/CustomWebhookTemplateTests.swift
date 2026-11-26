import Foundation
import QuickRouteAdapters
import QuickRouteCore
import Testing

@Suite("CustomWebhookAdapter Template & Transport Tests")
struct CustomWebhookTemplateTests {
    // MARK: - TC-WH-01: Configuration validation

    @Test("TC-WH-01: Rejects invalid or non-http(s) endpoint URLs")
    func validateRejectsInvalidEndpointURLs() throws {
        let invalidURLs = [
            "",
            "   ",
            "not-a-url",
            "ftp://example.com/webhook",
            "file:///tmp/webhook.json",
            "https://",
            "/relative/api/v1/contents"
        ]

        for invalidURL in invalidURLs {
            let adapter = makeAdapter(
                settings: CustomWebhookSettings(
                    method: .post,
                    endpointURL: invalidURL,
                    bodyTemplate: #"{"text": {{text_json}}}"#
                )
            )
            #expect(throws: AdapterError.self) {
                try adapter.validateConfiguration()
            }
            do {
                try adapter.validateConfiguration()
                Issue.record("Expected invalidConfiguration for URL: \(invalidURL)")
            } catch let error as AdapterError {
                guard case .invalidConfiguration = error else {
                    Issue.record("Expected .invalidConfiguration for URL '\(invalidURL)', got \(error)")
                    return
                }
            }
        }
    }

    @Test("TC-WH-01: Rejects unclosed template braces and malformed JSON templates")
    func validateRejectsMalformedTemplates() throws {
        let invalidTemplates = [
            #"{"body": {{text_json}"#,
            #"{"body": text_json}}"#,
            #"{"body": {{}}}"#,
            #"{"body": {{text_json}}"#,
            "   "
        ]

        for template in invalidTemplates {
            let adapter = makeAdapter(
                settings: CustomWebhookSettings(
                    method: .post,
                    endpointURL: "https://api.example.com/api/v1/contents",
                    bodyTemplate: template
                )
            )
            do {
                try adapter.validateConfiguration()
                Issue.record("Expected invalidConfiguration for template: \(template)")
            } catch let error as AdapterError {
                guard case .invalidConfiguration = error else {
                    Issue.record("Expected .invalidConfiguration for template '\(template)', got \(error)")
                    return
                }
            }
        }
    }

    @Test("TC-WH-01: Rejects enabled media upload step with missing URL, path, or field name")
    func validateRejectsIncompleteMediaUploadStep() throws {
        let invalidMediaSteps: [CustomWebhookSettings.MediaUploadStep] = [
            CustomWebhookSettings.MediaUploadStep(
                isEnabled: true,
                endpointURL: "",
                fileFieldName: "file",
                responseURLPath: "data.url"
            ),
            CustomWebhookSettings.MediaUploadStep(
                isEnabled: true,
                endpointURL: "ftp://files.example.com/upload",
                fileFieldName: "file",
                responseURLPath: "data.url"
            ),
            CustomWebhookSettings.MediaUploadStep(
                isEnabled: true,
                endpointURL: "https://api.example.com/api/v1/media/upload",
                fileFieldName: "file",
                responseURLPath: "   "
            ),
            CustomWebhookSettings.MediaUploadStep(
                isEnabled: true,
                endpointURL: "https://api.example.com/api/v1/media/upload",
                fileFieldName: "file",
                responseURLPath: "data..url"
            ),
            CustomWebhookSettings.MediaUploadStep(
                isEnabled: true,
                endpointURL: "https://api.example.com/api/v1/media/upload",
                fileFieldName: " ",
                responseURLPath: "data.url"
            )
        ]

        for mediaStep in invalidMediaSteps {
            let adapter = makeAdapter(
                settings: CustomWebhookSettings(
                    method: .post,
                    endpointURL: "https://api.example.com/api/v1/contents",
                    mediaUploadStep: mediaStep,
                    bodyTemplate: #"{"body": {{text_json}}}"#
                )
            )
            do {
                try adapter.validateConfiguration()
                Issue.record("Expected invalidConfiguration for media step: \(mediaStep)")
            } catch let error as AdapterError {
                guard case .invalidConfiguration = error else {
                    Issue.record("Expected .invalidConfiguration, got \(error)")
                    return
                }
            }
        }
    }

    @Test("TC-WH-01: Accepts valid JSON and plain-text templates and checks missing secret credential")
    func validateAcceptsValidTemplatesAndChecksSecretCredential() throws {
        let plainTextAdapter = makeAdapter(
            settings: CustomWebhookSettings(
                method: .put,
                endpointURL: "http://localhost:8080/webhook",
                bodyTemplate: "content={{text_raw}}&time={{created_at_iso}}"
            )
        )
        try plainTextAdapter.validateConfiguration()

        let missingSecretAdapter = makeAdapter(
            settings: CustomWebhookSettings(
                method: .post,
                endpointURL: "https://api.example.com/api/v1/contents",
                headers: [
                    CustomWebhookSettings.HeaderEntry(
                        key: "Authorization",
                        value: "",
                        isSecret: true,
                        keychainKey: "quickroute.webhook.missing"
                    )
                ],
                bodyTemplate: #"{"text": {{text_json}}}"#
            )
        )
        #expect(throws: AdapterError.missingCredential(key: "quickroute.webhook.missing")) {
            try missingSecretAdapter.validateConfiguration()
        }
    }

    // MARK: - TC-WH-02: JSON variable safe escaping

    @Test("TC-WH-02: Safely escapes quotes, backslashes, newlines, slashes, Emoji, and Chinese into valid JSON")
    func jsonVariablesEscapeSpecialCharactersSafely() async throws {
        let transport = MockHTTPTransport()
        transport.enqueue(statusCode: 201, bodyString: #"{"id":"post_1"}"#)

        let adapter = makeAdapter(
            settings: CustomWebhookSettings(
                method: .post,
                endpointURL: "https://api.example.com/api/v1/contents",
                bodyTemplate: #"{"title": {{title_or_first_line_json}}, "body": {{text_json}}}"#
            ),
            httpTransport: transport
        )

        let complexText = "\n   \n  \"标题\" \\ 路径/测试 🚀  \n第二行 \"引号\" 与反斜杠 \\\\ \t中文内容🎉"
        let payload = CapturePayload(text: complexText)

        let receipt = try await adapter.send(payload: payload)
        #expect(receipt.status == .published(remoteURL: nil))
        #expect(transport.recordedRequests.count == 1)

        let request = try #require(transport.recordedRequests.first)
        let bodyData = try #require(request.httpBody)
        let parsed = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        let dict = try #require(parsed)

        #expect(dict["title"] as? String == #""标题" \ 路径/测试 🚀"#)
        #expect(dict["body"] as? String == complexText)
    }

    // MARK: - TC-WH-03: Secret header injection & redaction

    @Test("TC-WH-03: Injects secret headers from KeychainStoring and redacts secret values from error diagnostics")
    func secretHeaderInjectionAndRedaction() async throws {
        let secretToken = "Bearer test-secret-token-xyz-98765"
        let apiSecret = "api-key-placeholder-alpha-42"
        let keychain = InMemoryKeychainStore(initialValues: [
            "quickroute.webhook.auth": secretToken,
            "quickroute.webhook.apikey": apiSecret
        ])
        let transport = MockHTTPTransport()
        transport.enqueue(statusCode: 200, bodyString: #"{"ok":true}"#)
        transport.enqueue(
            statusCode: 403,
            bodyString: "Access denied for token \(secretToken) and key \(apiSecret)"
        )

        let adapter = makeAdapter(
            settings: CustomWebhookSettings(
                method: .post,
                endpointURL: "https://api.example.com/api/v1/contents",
                headers: [
                    CustomWebhookSettings.HeaderEntry(
                        key: "Authorization",
                        value: "",
                        isSecret: true,
                        keychainKey: "quickroute.webhook.auth"
                    ),
                    CustomWebhookSettings.HeaderEntry(
                        key: "X-API-Key",
                        value: "",
                        isSecret: true,
                        keychainKey: "quickroute.webhook.apikey"
                    ),
                    CustomWebhookSettings.HeaderEntry(
                        key: "User-Agent",
                        value: CustomWebhookAdapter.browserUserAgent,
                        isSecret: false
                    )
                ],
                bodyTemplate: #"{"text": {{text_json}}}"#
            ),
            keychain: keychain,
            httpTransport: transport
        )

        // 1. Successful send verifies header injection
        _ = try await adapter.send(payload: CapturePayload(text: "Hello secret header"))
        let firstRequest = try #require(transport.recordedRequests.first)
        #expect(firstRequest.value(forHTTPHeaderField: "Authorization") == secretToken)
        #expect(firstRequest.value(forHTTPHeaderField: "X-API-Key") == apiSecret)
        #expect(firstRequest.value(forHTTPHeaderField: "User-Agent") == CustomWebhookAdapter.browserUserAgent)
        #expect(!CustomWebhookAdapter.browserUserAgent.isEmpty)

        // 2. Non-2xx response echoing secrets must redact all secret values
        do {
            _ = try await adapter.send(payload: CapturePayload(text: "Trigger error"))
            Issue.record("Expected serverError on HTTP 403")
        } catch let error as AdapterError {
            guard case let .serverError(statusCode, bodySnippet) = error else {
                Issue.record("Expected .serverError, got \(error)")
                return
            }
            #expect(statusCode == 403)
            #expect(!bodySnippet.contains(secretToken))
            #expect(!bodySnippet.contains("test-secret-token-xyz-98765"))
            #expect(!bodySnippet.contains(apiSecret))
            #expect(bodySnippet.contains("[REDACTED]"))
            let description = error.localizedDescription
            #expect(!description.contains(secretToken))
            #expect(!description.contains(apiSecret))
        }
    }

    // MARK: - TC-WH-04: Two-step media upload & dotted JSON path extraction

    @Test("TC-WH-04: Uploads images via multipart/form-data, extracts dotted paths, and renders main payload")
    func twoStepMediaUploadAndDottedPathExtraction() async throws {
        let tempDir = try TestTempDirectory(prefix: "webhook-media")
        defer { tempDir.cleanup() }

        let image1URL = tempDir.fileURL(named: "first-shot.png")
        let image2URL = tempDir.fileURL(named: "second-shot.jpg")
        let image1Bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02])
        let image2Bytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x03, 0x04])
        try image1Bytes.write(to: image1URL)
        try image2Bytes.write(to: image2URL)

        let pathCases: [(responsePath: String, responses: [String])] = [
            (
                "url",
                [
                    #"{"url":"https://cdn.example.com/1.png"}"#,
                    #"{"url":"https://cdn.example.com/2.jpg"}"#
                ]
            ),
            (
                "data.url",
                [
                    #"{"data":{"url":"https://cdn.example.com/1.png"}}"#,
                    #"{"data":{"url":"https://cdn.example.com/2.jpg"}}"#
                ]
            ),
            (
                "data.0.url",
                [
                    #"{"data":[{"url":"https://cdn.example.com/1.png"}]}"#,
                    #"{"data":[{"url":"https://cdn.example.com/2.jpg"}]}"#
                ]
            )
        ]

        for pathCase in pathCases {
            let transport = MockHTTPTransport()
            for responseBody in pathCase.responses {
                transport.enqueue(statusCode: 200, bodyString: responseBody)
            }
            transport.enqueue(statusCode: 201, bodyString: #"{"ok":true}"#)

            let adapter = makeAdapter(
                settings: CustomWebhookSettings(
                    method: .put,
                    endpointURL: "https://api.example.com/api/v1/contents",
                    headers: [
                        CustomWebhookSettings.HeaderEntry(
                            key: "Content-Type",
                            value: "application/json",
                            isSecret: false
                        ),
                        CustomWebhookSettings.HeaderEntry(
                            key: "X-Custom",
                            value: "QuickRoute",
                            isSecret: false
                        )
                    ],
                    mediaUploadStep: CustomWebhookSettings.MediaUploadStep(
                        isEnabled: true,
                        endpointURL: "https://api.example.com/api/v1/media/upload",
                        fileFieldName: "media",
                        extraFormFields: ["folder": "captures", "visibility": "draft"],
                        responseURLPath: pathCase.responsePath
                    ),
                    bodyTemplate: #"""
                    {
                      "type": "article",
                      "body": {{text_json}},
                      "cover_url": {{first_image_url_json}},
                      "images": {{image_urls_json_array}}
                    }
                    """#
                ),
                httpTransport: transport
            )

            let payload = CapturePayload(
                text: "图文记录\n详情见附图",
                images: [
                    AttachmentImage(localURL: image1URL, mimeType: "image/png"),
                    AttachmentImage(localURL: image2URL, mimeType: "image/jpeg")
                ]
            )

            let receipt = try await adapter.send(payload: payload)
            #expect(receipt.status == .published(remoteURL: nil))
            #expect(transport.recordedRequests.count == 3)

            // Verify first two multipart upload requests
            let upload1 = transport.recordedRequests[0]
            #expect(upload1.httpMethod == "POST")
            #expect(upload1.url?.absoluteString == "https://api.example.com/api/v1/media/upload")
            #expect(upload1.value(forHTTPHeaderField: "X-Custom") == "QuickRoute")
            let upload1ContentType = try #require(upload1.value(forHTTPHeaderField: "Content-Type"))
            #expect(upload1ContentType.hasPrefix("multipart/form-data; boundary="))
            let upload1Body = try #require(upload1.httpBody)
            #expect(upload1Body.range(of: Data("name=\"media\"; filename=\"first-shot.png\"".utf8)) != nil)
            #expect(upload1Body.range(of: Data("Content-Type: image/png".utf8)) != nil)
            #expect(upload1Body.range(of: Data("name=\"folder\"".utf8)) != nil)
            #expect(upload1Body.range(of: Data("captures".utf8)) != nil)
            #expect(upload1Body.range(of: Data("name=\"visibility\"".utf8)) != nil)
            #expect(upload1Body.range(of: Data("draft".utf8)) != nil)
            #expect(upload1Body.range(of: image1Bytes) != nil)

            let upload2 = transport.recordedRequests[1]
            let upload2Body = try #require(upload2.httpBody)
            #expect(upload2Body.range(of: Data("name=\"media\"; filename=\"second-shot.jpg\"".utf8)) != nil)
            #expect(upload2Body.range(of: Data("Content-Type: image/jpeg".utf8)) != nil)
            #expect(upload2Body.range(of: image2Bytes) != nil)

            // Verify final main request
            let mainRequest = transport.recordedRequests[2]
            #expect(mainRequest.httpMethod == "PUT")
            #expect(mainRequest.url?.absoluteString == "https://api.example.com/api/v1/contents")
            #expect(mainRequest.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let mainData = try #require(mainRequest.httpBody)
            let mainJSON = try #require(try JSONSerialization.jsonObject(with: mainData) as? [String: Any])
            #expect(mainJSON["type"] as? String == "article")
            #expect(mainJSON["body"] as? String == "图文记录\n详情见附图")
            #expect(mainJSON["cover_url"] as? String == "https://cdn.example.com/1.png")
            #expect(mainJSON["images"] as? [String] == [
                "https://cdn.example.com/1.png",
                "https://cdn.example.com/2.jpg"
            ])
        }
    }

    @Test("TC-WH-04: Throws mediaUploadFailed when dotted path cannot be extracted from upload JSON")
    func twoStepUploadFailsWhenJSONPathMissing() async throws {
        let tempDir = try TestTempDirectory(prefix: "webhook-media-missing-path")
        defer { tempDir.cleanup() }

        let imageURL = tempDir.fileURL(named: "shot.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imageURL)

        let transport = MockHTTPTransport()
        transport.enqueue(statusCode: 200, bodyString: #"{"data":{"wrong_key":"https://cdn.example.com/1.png"}}"#)

        let adapter = makeAdapter(
            settings: CustomWebhookSettings(
                method: .post,
                endpointURL: "https://api.example.com/api/v1/contents",
                mediaUploadStep: CustomWebhookSettings.MediaUploadStep(
                    isEnabled: true,
                    endpointURL: "https://api.example.com/api/v1/media/upload",
                    fileFieldName: "file",
                    responseURLPath: "data.url"
                ),
                bodyTemplate: #"{"cover": {{first_image_url_json}}}"#
            ),
            httpTransport: transport
        )

        let payload = CapturePayload(
            text: "Test missing path",
            images: [AttachmentImage(localURL: imageURL, mimeType: "image/png")]
        )

        do {
            _ = try await adapter.send(payload: payload)
            Issue.record("Expected mediaUploadFailed")
        } catch let error as AdapterError {
            guard case .mediaUploadFailed = error else {
                Issue.record("Expected .mediaUploadFailed, got \(error)")
                return
            }
        }
    }

    // MARK: - TC-WH-05: Single-step send, custom variables & testConnection()

    @Test("TC-WH-05: Single-step send replaces tags, created_at_iso, text_raw and testConnection returns status + truncated summary")
    func singleStepSendAndTestConnection() async throws {
        let transport = MockHTTPTransport()
        transport.enqueue(statusCode: 200, bodyString: #"{"status":"created"}"#)

        let longTestResponse = String(repeating: "ok-", count: 250) // 750 chars
        transport.enqueue(statusCode: 202, bodyString: longTestResponse)

        let fixedDate = Date(timeIntervalSince1970: 1_764_000_000) // 2025-11-24T16:00:00Z
        let dateProvider = FixedDateProvider(now: fixedDate)

        let adapter = makeAdapter(
            settings: CustomWebhookSettings(
                method: .post,
                endpointURL: "https://api.example.com/api/v1/notes",
                mediaUploadStep: CustomWebhookSettings.MediaUploadStep(
                    isEnabled: false,
                    endpointURL: "https://api.example.com/should-not-call"
                ),
                bodyTemplate: #"""
                {
                  "tags": {{tags_json_array}},
                  "created_at": "{{created_at_iso}}",
                  "raw_preview": "{{text_raw}}",
                  "images": {{image_urls_json_array}}
                }
                """#
            ),
            httpTransport: transport,
            dateProvider: dateProvider
        )

        let payload = CapturePayload(
            text: "Daily note #swift #QuickRoute/v1",
            images: [],
            createdAt: fixedDate
        )

        let receipt = try await adapter.send(payload: payload)
        #expect(receipt.finishedAt == fixedDate)
        #expect(transport.recordedRequests.count == 1)

        let mainRequest = try #require(transport.recordedRequests.first)
        #expect(mainRequest.url?.absoluteString == "https://api.example.com/api/v1/notes")
        let jsonData = try #require(mainRequest.httpBody)
        let dict = try #require(try JSONSerialization.jsonObject(with: jsonData) as? [String: Any])

        #expect(dict["tags"] as? [String] == ["swift", "QuickRoute/v1"])
        #expect(dict["created_at"] as? String == "2025-11-24T16:00:00Z")
        #expect(dict["raw_preview"] as? String == "Daily note #swift #QuickRoute/v1")
        #expect((dict["images"] as? [String])?.isEmpty == true)

        // Verify testConnection() returns HTTP status code and truncated response summary
        let diagnostic = try await adapter.testConnection()
        #expect(diagnostic.contains("202"))
        #expect(diagnostic.contains("ok-"))
        #expect(diagnostic.count <= 530)
        #expect(transport.recordedRequests.count == 2)
    }

    // MARK: - TC-WH-06: Non-2xx response diagnostics

    @Test("TC-WH-06: Propagates HTTP 403/422/500 with bodySnippet truncated to <= 500 characters")
    func non2xxDiagnosticsTruncateBodySnippet() async throws {
        let statusCodes = [403, 422, 500]
        let oversizedBody = String(repeating: "E", count: 900)

        for code in statusCodes {
            let transport = MockHTTPTransport()
            transport.enqueue(statusCode: code, bodyString: oversizedBody)
            transport.enqueue(statusCode: code, bodyString: oversizedBody)

            let adapter = makeAdapter(
                settings: CustomWebhookSettings(
                    method: .post,
                    endpointURL: "https://api.example.com/api/v1/contents",
                    bodyTemplate: #"{"text": {{text_json}}}"#
                ),
                httpTransport: transport
            )

            // send(payload:)
            do {
                _ = try await adapter.send(payload: CapturePayload(text: "Hello"))
                Issue.record("Expected serverError for HTTP \(code)")
            } catch let error as AdapterError {
                guard case let .serverError(statusCode, bodySnippet) = error else {
                    Issue.record("Expected .serverError for HTTP \(code), got \(error)")
                    continue
                }
                #expect(statusCode == code)
                #expect(bodySnippet.count <= 500)
                #expect(!bodySnippet.isEmpty)
            }

            // testConnection()
            do {
                _ = try await adapter.testConnection()
                Issue.record("Expected serverError in testConnection for HTTP \(code)")
            } catch let error as AdapterError {
                guard case let .serverError(statusCode, bodySnippet) = error else {
                    Issue.record("Expected .serverError in testConnection for HTTP \(code), got \(error)")
                    continue
                }
                #expect(statusCode == code)
                #expect(bodySnippet.count <= 500)
                #expect(!bodySnippet.isEmpty)
            }
        }
    }

    // MARK: - TC-WH-07: Boundary values without images or tags

    @Test("TC-WH-07: Renders null for first_image_url_json, [] for arrays, and empty string for image-only title")
    func boundaryValuesWithoutImagesOrTags() async throws {
        let tempDir = try TestTempDirectory(prefix: "webhook-boundary")
        defer { tempDir.cleanup() }

        let transport = MockHTTPTransport()
        transport.enqueue(statusCode: 200, bodyString: "{}")
        transport.enqueue(statusCode: 200, bodyString: #"{"url":"https://cdn.example.com/only-img.png"}"#)
        transport.enqueue(statusCode: 200, bodyString: "{}")

        // Case 1: Text-only with no images and no tags
        let textOnlyAdapter = makeAdapter(
            settings: CustomWebhookSettings(
                method: .post,
                endpointURL: "https://api.example.com/api/v1/contents",
                bodyTemplate: #"""
                {
                  "title": {{title_or_first_line_json}},
                  "body": {{text_json}},
                  "tags": {{tags_json_array}},
                  "cover": {{first_image_url_json}},
                  "images": {{image_urls_json_array}}
                }
                """#
            ),
            httpTransport: transport
        )

        _ = try await textOnlyAdapter.send(payload: CapturePayload(text: "Plain text without tags"))
        let request1 = try #require(transport.recordedRequests.last)
        let bodyData1 = try #require(request1.httpBody)
        let json1 = try #require(
            try JSONSerialization.jsonObject(with: bodyData1) as? [String: Any]
        )
        #expect(json1["title"] as? String == "Plain text without tags")
        #expect(json1["body"] as? String == "Plain text without tags")
        #expect((json1["tags"] as? [String]) == [])
        #expect(json1["cover"] is NSNull)
        #expect((json1["images"] as? [String]) == [])

        // Case 2: Image-only with empty/whitespace text and two-step upload enabled
        let imageURL = tempDir.fileURL(named: "only-img.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imageURL)

        let imageOnlyAdapter = makeAdapter(
            settings: CustomWebhookSettings(
                method: .post,
                endpointURL: "https://api.example.com/api/v1/contents",
                mediaUploadStep: CustomWebhookSettings.MediaUploadStep(
                    isEnabled: true,
                    endpointURL: "https://api.example.com/api/v1/media/upload",
                    fileFieldName: "file",
                    responseURLPath: "url"
                ),
                bodyTemplate: #"""
                {
                  "title": {{title_or_first_line_json}},
                  "body": {{text_json}},
                  "tags": {{tags_json_array}},
                  "cover": {{first_image_url_json}},
                  "images": {{image_urls_json_array}}
                }
                """#
            ),
            httpTransport: transport
        )

        _ = try await imageOnlyAdapter.send(
            payload: CapturePayload(
                text: "   \n  ",
                images: [AttachmentImage(localURL: imageURL, mimeType: "image/png")]
            )
        )
        let request2 = try #require(transport.recordedRequests.last)
        let bodyData2 = try #require(request2.httpBody)
        let json2 = try #require(
            try JSONSerialization.jsonObject(with: bodyData2) as? [String: Any]
        )
        #expect(json2["title"] as? String == "")
        #expect(json2["body"] as? String == "   \n  ")
        #expect((json2["tags"] as? [String]) == [])
        #expect(json2["cover"] as? String == "https://cdn.example.com/only-img.png")
        #expect(json2["images"] as? [String] == ["https://cdn.example.com/only-img.png"])
    }

    @Test("Config initializer, empty payload guard, single-pass substitution, and UA constants")
    func configInitEmptyPayloadAndSinglePassRendering() async throws {
        let transport = MockHTTPTransport()
        transport.enqueue(statusCode: 200, bodyString: "{}")

        let webhookConfig = DestinationConfig(
            kind: .customWebhook,
            name: "CMS Draft",
            isPublicChannel: false,
            settings: .customWebhook(
                CustomWebhookSettings(
                    method: .post,
                    endpointURL: "https://api.example.com/api/v1/contents",
                    mediaUploadStep: CustomWebhookSettings.MediaUploadStep(
                        isEnabled: true,
                        endpointURL: "https://api.example.com/api/v1/media/upload",
                        responseURLPath: "data.url"
                    ),
                    bodyTemplate: #"{"body": {{text_json}}, "tags": {{tags_json_array}}}"#
                )
            )
        )

        let adapter = try #require(
            CustomWebhookAdapter(
                config: webhookConfig,
                keychain: InMemoryKeychainStore(),
                httpTransport: transport,
                dateProvider: FixedDateProvider()
            )
        )
        #expect(adapter.id == webhookConfig.id)
        #expect(adapter.kind == .customWebhook)
        #expect(adapter.displayName == "CMS Draft")
        #expect(adapter.supportsImages == true)
        #expect(CustomWebhookAdapter.browserUserAgent.contains("Mozilla/5.0"))
        #expect(CustomWebhookAdapter.safariBrowserUserAgent.contains("Safari"))

        let mismatchedConfig = DestinationConfig(
            kind: .flomo,
            name: "flomo",
            isPublicChannel: false,
            settings: .flomo(FlomoDestinationSettings())
        )
        #expect(
            CustomWebhookAdapter(
                config: mismatchedConfig,
                keychain: InMemoryKeychainStore(),
                httpTransport: transport
            ) == nil
        )

        await #expect(throws: AdapterError.emptyPayload) {
            try await adapter.send(payload: CapturePayload(text: "  \n ", images: []))
        }

        // Literal placeholder inside user text must not be re-expanded
        let literalText = "Keep literal {{tags_json_array}} in text #tag1"
        _ = try await adapter.send(payload: CapturePayload(text: literalText))
        let request = try #require(transport.recordedRequests.first)
        let bodyData = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        #expect(json["body"] as? String == literalText)
        #expect(json["tags"] as? [String] == ["tag1"])
    }

    // MARK: - TC-WH-08: Reuse global MediaHosting when two-step upload is disabled

    @Test("TC-WH-08: Reuses global MediaHosting when mediaUploadStep is disabled, and aborts main request on upload failure")
    func reusesGlobalMediaHostingWhenTwoStepDisabled() async throws {
        let tempDir = try TestTempDirectory(prefix: "webhook-global-media")
        defer { tempDir.cleanup() }
        let img1URL = tempDir.fileURL(named: "g1.png")
        let img2URL = tempDir.fileURL(named: "g2.jpg")
        try Data([0x89, 0x50]).write(to: img1URL)
        try Data([0xFF, 0xD8]).write(to: img2URL)

        let mediaHost = MockMediaHost(isConfigured: true)
        mediaHost.enqueue(url: try #require(URL(string: "https://img.example.com/r2/g1.png")))
        mediaHost.enqueue(url: try #require(URL(string: "https://img.example.com/r2/g2.jpg")))

        let transport = MockHTTPTransport()
        transport.enqueue(statusCode: 200, bodyString: #"{"ok":true}"#)

        let adapter = CustomWebhookAdapter(
            displayName: "个人站",
            settings: CustomWebhookSettings(
                method: .post,
                endpointURL: "https://api.example.com/api/v1/notes",
                mediaUploadStep: CustomWebhookSettings.MediaUploadStep(isEnabled: false),
                bodyTemplate: #"{"text":{{text_json}},"images":{{image_urls_json_array}},"cover":{{first_image_url_json}}}"#
            ),
            keychain: InMemoryKeychainStore(),
            httpTransport: transport,
            mediaHost: mediaHost,
            dateProvider: FixedDateProvider()
        )
        #expect(adapter.supportsImages == true)

        let payload = CapturePayload(
            text: "使用全局图床",
            images: [
                AttachmentImage(localURL: img1URL, mimeType: "image/png"),
                AttachmentImage(localURL: img2URL, mimeType: "image/jpeg")
            ]
        )
        let receipt = try await adapter.send(payload: payload)
        #expect(receipt.status == .published(remoteURL: nil))
        #expect(mediaHost.uploadedFiles.count == 2)
        #expect(transport.recordedRequests.count == 1)

        let mainBody = try #require(transport.recordedRequests.first?.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: mainBody) as? [String: Any])
        #expect(json["images"] as? [String] == [
            "https://img.example.com/r2/g1.png",
            "https://img.example.com/r2/g2.jpg"
        ])
        #expect(json["cover"] as? String == "https://img.example.com/r2/g1.png")

        // When mediaHost upload fails, main HTTP request must be aborted
        let failingHost = MockMediaHost(isConfigured: true)
        failingHost.enqueue(error: AdapterError.mediaUploadFailed(reason: "R2 unavailable"))
        let failingTransport = MockHTTPTransport()
        let failingAdapter = CustomWebhookAdapter(
            displayName: "个人站",
            settings: CustomWebhookSettings(
                method: .post,
                endpointURL: "https://api.example.com/api/v1/notes",
                mediaUploadStep: CustomWebhookSettings.MediaUploadStep(isEnabled: false),
                bodyTemplate: #"{"text":{{text_json}},"images":{{image_urls_json_array}}}"#
            ),
            keychain: InMemoryKeychainStore(),
            httpTransport: failingTransport,
            mediaHost: failingHost,
            dateProvider: FixedDateProvider()
        )
        await #expect(throws: AdapterError.mediaUploadFailed(reason: "R2 unavailable")) {
            _ = try await failingAdapter.send(payload: payload)
        }
        #expect(failingTransport.recordedRequests.isEmpty)

        // When unconfigured and two-step disabled, supportsImages is false
        let unconfiguredAdapter = CustomWebhookAdapter(
            displayName: "个人站",
            settings: CustomWebhookSettings(
                method: .post,
                endpointURL: "https://api.example.com/api/v1/notes",
                mediaUploadStep: CustomWebhookSettings.MediaUploadStep(isEnabled: false)
            ),
            keychain: InMemoryKeychainStore(),
            httpTransport: MockHTTPTransport(),
            mediaHost: MockMediaHost(isConfigured: false),
            dateProvider: FixedDateProvider()
        )
        #expect(unconfiguredAdapter.supportsImages == false)
    }

    // MARK: - Helpers

    private func makeAdapter(
        id: UUID = UUID(),
        displayName: String = "Test Webhook",
        isPublicChannel: Bool = false,
        settings: CustomWebhookSettings,
        keychain: any KeychainStoring = InMemoryKeychainStore(),
        httpTransport: any HTTPTransport = MockHTTPTransport(),
        dateProvider: any DateProviding = FixedDateProvider()
    ) -> CustomWebhookAdapter {
        CustomWebhookAdapter(
            id: id,
            displayName: displayName,
            isPublicChannel: isPublicChannel,
            settings: settings,
            keychain: keychain,
            httpTransport: httpTransport,
            dateProvider: dateProvider
        )
    }
}
