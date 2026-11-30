import Foundation
import QuickRouteAdapters
import QuickRouteCore
import Testing

@Suite("JikeAdapter Tests")
struct JikeAdapterTests {
    // MARK: - Helpers

    private func makeConfig(
        id: UUID = UUID(),
        name: String = "即刻",
        kind: DestinationKind = .jike,
        isPublicChannel: Bool = true,
        mode: JikeDestinationSettings.Mode = .clipboardHandoff,
        autoOpenBrowser: Bool = true,
        imageClipboardStrategy: JikeDestinationSettings.ImageClipboardStrategy = .preferText,
        defaultTopicID: String? = nil,
        defaultTopicName: String? = nil,
        overrideSettings: DestinationSettings? = nil
    ) -> DestinationConfig {
        DestinationConfig(
            id: id,
            kind: kind,
            name: name,
            isEnabled: true,
            isPublicChannel: isPublicChannel,
            sortOrder: 0,
            settings: overrideSettings ?? .jike(
                JikeDestinationSettings(
                    mode: mode,
                    autoOpenBrowser: autoOpenBrowser,
                    imageClipboardStrategy: imageClipboardStrategy,
                    defaultTopicID: defaultTopicID,
                    defaultTopicName: defaultTopicName
                )
            )
        )
    }

    private func makeAdapter(
        config: DestinationConfig? = nil,
        mode: JikeDestinationSettings.Mode = .clipboardHandoff,
        autoOpenBrowser: Bool = true,
        imageClipboardStrategy: JikeDestinationSettings.ImageClipboardStrategy = .preferText,
        accessToken: String? = nil,
        refreshToken: String? = nil,
        shouldOpenSucceed: Bool = true,
        fixedDate: Date = Date(timeIntervalSince1970: 1_732_450_000)
    ) -> (
        adapter: JikeAdapter,
        config: DestinationConfig,
        keychain: InMemoryKeychainStore,
        httpTransport: MockHTTPTransport,
        clipboard: MockClipboardService,
        workspace: MockWorkspaceOpener,
        dateProvider: FixedDateProvider,
        refreshCoordinator: JikeTokenRefreshCoordinator
    ) {
        let resolvedConfig = config ?? makeConfig(
            mode: mode,
            autoOpenBrowser: autoOpenBrowser,
            imageClipboardStrategy: imageClipboardStrategy
        )
        let keychain = InMemoryKeychainStore()
        if let accessToken {
            try? keychain.set(accessToken, forKey: JikeDestinationSettings.defaultAccessTokenKeychainKey)
        }
        if let refreshToken {
            try? keychain.set(refreshToken, forKey: JikeDestinationSettings.defaultRefreshTokenKeychainKey)
        }
        let httpTransport = MockHTTPTransport()
        let clipboard = MockClipboardService()
        let workspace = MockWorkspaceOpener(shouldSucceed: shouldOpenSucceed)
        let dateProvider = FixedDateProvider(now: fixedDate)
        let refreshCoordinator = JikeTokenRefreshCoordinator()
        let adapter = JikeAdapter(
            config: resolvedConfig,
            keychain: keychain,
            httpTransport: httpTransport,
            clipboard: clipboard,
            workspace: workspace,
            dateProvider: dateProvider,
            tokenRefreshCoordinator: refreshCoordinator
        )
        return (adapter, resolvedConfig, keychain, httpTransport, clipboard, workspace, dateProvider, refreshCoordinator)
    }

    private func makeAttachment(named filename: String) -> AttachmentImage {
        AttachmentImage(
            localURL: URL(fileURLWithPath: "/tmp/quickroute-jike-test/\(filename)"),
            mimeType: "image/png"
        )
    }

    // MARK: - TC-JIKE-01: 纯文本半自动分发

    @Test("TC-JIKE-01: Plain text writes full text to clipboard, opens web.okjike.com, and returns .handedOff")
    func plainTextAutoOpensBrowserAndReturnsHandedOff() async throws {
        let expectedDate = Date(timeIntervalSince1970: 1_732_451_234)
        let context = makeAdapter(autoOpenBrowser: true, fixedDate: expectedDate)
        let payloadText = "即刻随手记 #QuickRoute\n第二行测试内容 🚀"
        let payload = CapturePayload(text: payloadText, createdAt: expectedDate)

        let receipt = try await context.adapter.send(payload: payload)

        #expect(context.clipboard.writtenTexts == [payloadText])
        #expect(context.clipboard.writtenImageURLs.isEmpty)
        #expect(context.workspace.openedURLs == [URL(string: "https://web.okjike.com")!])
        #expect(receipt.destinationID == context.config.id)
        #expect(receipt.finishedAt == expectedDate)

        guard case let .handedOff(message) = receipt.status else {
            Issue.record("Expected .handedOff receipt status, got \(receipt.status)")
            return
        }
        #expect(!message.isEmpty)
        #expect(message.contains("已复制"))
        #expect(message.contains("即刻"))
    }

    @Test("TC-JIKE-01: Plain text with autoOpenBrowser == false writes clipboard only and returns .handedOff")
    func plainTextWithoutAutoOpenBrowserSkipsWorkspaceOpen() async throws {
        let context = makeAdapter(autoOpenBrowser: false)
        let payloadText = "仅复制正文，不自动打开浏览器"
        let payload = CapturePayload(text: payloadText)

        let receipt = try await context.adapter.send(payload: payload)

        #expect(context.clipboard.writtenTexts == [payloadText])
        #expect(context.clipboard.writtenImageURLs.isEmpty)
        #expect(context.workspace.openedURLs.isEmpty)

        guard case let .handedOff(message) = receipt.status else {
            Issue.record("Expected .handedOff receipt status, got \(receipt.status)")
            return
        }
        #expect(!message.isEmpty)
        #expect(message.contains("已复制"))
    }

    // MARK: - TC-JIKE-02: 带图策略验证

    @Test("TC-JIKE-02: Text with images using .preferText copies text and returns .handedOff with image paste hint")
    func textWithImagesPreferTextStrategy() async throws {
        let context = makeAdapter(autoOpenBrowser: true, imageClipboardStrategy: .preferText)
        let firstImage = makeAttachment(named: "first.png")
        let secondImage = makeAttachment(named: "second.png")
        let payload = CapturePayload(
            text: "图文混排文案",
            images: [firstImage, secondImage]
        )

        let receipt = try await context.adapter.send(payload: payload)

        #expect(context.clipboard.writtenTexts == ["图文混排文案"])
        #expect(context.clipboard.writtenImageURLs.isEmpty)
        #expect(context.workspace.openedURLs == [JikeAdapter.webURL])

        guard case let .handedOff(message) = receipt.status else {
            Issue.record("Expected .handedOff receipt status, got \(receipt.status)")
            return
        }
        #expect(message.contains("文案已复制"))
        #expect(message.contains("图片"))
        #expect(message.contains("粘贴") || message.contains("拖"))
    }

    @Test("TC-JIKE-02: Text with images using .preferFirstImage copies first image and returns .handedOff")
    func textWithImagesPreferFirstImageStrategy() async throws {
        let context = makeAdapter(autoOpenBrowser: true, imageClipboardStrategy: .preferFirstImage)
        let firstImage = makeAttachment(named: "cover.png")
        let secondImage = makeAttachment(named: "detail.png")
        let payload = CapturePayload(
            text: "带图文案内容",
            images: [firstImage, secondImage]
        )

        let receipt = try await context.adapter.send(payload: payload)

        #expect(context.clipboard.writtenTexts.isEmpty)
        #expect(context.clipboard.writtenImageURLs == [firstImage.localURL])
        #expect(context.workspace.openedURLs == [JikeAdapter.webURL])

        guard case let .handedOff(message) = receipt.status else {
            Issue.record("Expected .handedOff receipt status, got \(receipt.status)")
            return
        }
        #expect(message.contains("首图已复制"))
    }

    // MARK: - TC-JIKE-03: 空正文边界

    @Test("TC-JIKE-03: Image-only payload copies first image under both strategies and opens web.okjike.com")
    func imageOnlyPayloadCopiesFirstImageRegardlessOfStrategy() async throws {
        for strategy in [
            JikeDestinationSettings.ImageClipboardStrategy.preferText,
            JikeDestinationSettings.ImageClipboardStrategy.preferFirstImage
        ] {
            for emptyText in ["", "   \n\t  "] {
                let context = makeAdapter(autoOpenBrowser: true, imageClipboardStrategy: strategy)
                let firstImage = makeAttachment(named: "only-1.png")
                let secondImage = makeAttachment(named: "only-2.png")
                let payload = CapturePayload(text: emptyText, images: [firstImage, secondImage])

                let receipt = try await context.adapter.send(payload: payload)

                #expect(context.clipboard.writtenTexts.isEmpty)
                #expect(context.clipboard.writtenImageURLs == [firstImage.localURL])
                #expect(context.workspace.openedURLs == [JikeAdapter.webURL])

                guard case let .handedOff(message) = receipt.status else {
                    Issue.record("Expected .handedOff receipt status, got \(receipt.status)")
                    return
                }
                #expect(message.contains("首图已复制"))
            }
        }
    }

    @Test("TC-JIKE-03: Empty text and no images throws AdapterError.emptyPayload without touching dependencies")
    func emptyPayloadThrowsEmptyPayloadError() async {
        for emptyText in ["", "   \n\t "] {
            let context = makeAdapter(autoOpenBrowser: true)
            let payload = CapturePayload(text: emptyText, images: [])

            await #expect(throws: AdapterError.emptyPayload) {
                try await context.adapter.send(payload: payload)
            }
            #expect(context.clipboard.writtenTexts.isEmpty)
            #expect(context.clipboard.writtenImageURLs.isEmpty)
            #expect(context.workspace.openedURLs.isEmpty)
        }
    }

    // MARK: - TC-JIKE-04: 系统打开 URL 失败与配置校验

    @Test("TC-JIKE-04: Workspace open failure throws retryable AdapterError.handoffFailed")
    func workspaceOpenFailureThrowsHandoffFailed() async {
        let context = makeAdapter(autoOpenBrowser: true, shouldOpenSucceed: false)
        let payload = CapturePayload(text: "打开浏览器失败重试测试")

        do {
            _ = try await context.adapter.send(payload: payload)
            Issue.record("Expected send(payload:) to throw AdapterError.handoffFailed")
        } catch let error as AdapterError {
            guard case let .handoffFailed(reason) = error else {
                Issue.record("Expected .handoffFailed, got \(error)")
                return
            }
            #expect(error.isRetryable)
            #expect(!reason.isEmpty)
            #expect(context.clipboard.writtenTexts == ["打开浏览器失败重试测试"])
            #expect(context.workspace.openedURLs == [JikeAdapter.webURL])
        } catch {
            Issue.record("Expected AdapterError, got \(error)")
        }
    }

    @Test("TC-JIKE-04: Clipboard write failure throws retryable AdapterError.handoffFailed without opening browser")
    func clipboardWriteFailureThrowsHandoffFailed() async {
        struct DummyClipboardError: LocalizedError {
            var errorDescription: String? { "pasteboard unavailable" }
        }

        let context = makeAdapter(autoOpenBrowser: true)
        context.clipboard.setWriteError(DummyClipboardError())
        let payload = CapturePayload(text: "剪贴板异常测试")

        do {
            _ = try await context.adapter.send(payload: payload)
            Issue.record("Expected send(payload:) to throw AdapterError.handoffFailed")
        } catch let error as AdapterError {
            guard case let .handoffFailed(reason) = error else {
                Issue.record("Expected .handoffFailed, got \(error)")
                return
            }
            #expect(error.isRetryable)
            #expect(reason.contains("pasteboard unavailable"))
            #expect(context.workspace.openedURLs.isEmpty)
        } catch {
            Issue.record("Expected AdapterError, got \(error)")
        }
    }

    @Test("TC-JIKE-04: validateConfiguration and testConnection verify config without side effects")
    func validateConfigurationAndTestConnection() async throws {
        #expect(JikeAdapter.webURL == URL(string: "https://web.okjike.com")!)

        let autoOpenContext = makeAdapter(autoOpenBrowser: true)
        #expect(autoOpenContext.adapter.id == autoOpenContext.config.id)
        #expect(autoOpenContext.adapter.kind == .jike)
        #expect(autoOpenContext.adapter.displayName == "即刻")
        #expect(autoOpenContext.adapter.isPublicChannel)
        #expect(autoOpenContext.adapter.supportsImages)

        try autoOpenContext.adapter.validateConfiguration()
        let autoOpenSummary = try await autoOpenContext.adapter.testConnection()
        #expect(autoOpenSummary.contains("web.okjike.com"))
        #expect(autoOpenContext.clipboard.writtenTexts.isEmpty)
        #expect(autoOpenContext.workspace.openedURLs.isEmpty)

        let clipboardOnlyContext = makeAdapter(autoOpenBrowser: false)
        try clipboardOnlyContext.adapter.validateConfiguration()
        let clipboardOnlySummary = try await clipboardOnlyContext.adapter.testConnection()
        #expect(!clipboardOnlySummary.isEmpty)
        #expect(clipboardOnlyContext.workspace.openedURLs.isEmpty)

        // Mismatched DestinationConfig kind / settings
        let wrongKindConfig = makeConfig(kind: .flomo)
        let wrongKindAdapter = makeAdapter(config: wrongKindConfig).adapter
        #expect(!wrongKindAdapter.supportsImages)
        #expect(throws: AdapterError.self) {
            try wrongKindAdapter.validateConfiguration()
        }
        await #expect(throws: AdapterError.self) {
            try await wrongKindAdapter.testConnection()
        }

        let wrongSettingsConfig = makeConfig(
            kind: .jike,
            overrideSettings: .flomo(FlomoDestinationSettings())
        )
        let wrongSettingsAdapter = makeAdapter(config: wrongSettingsConfig).adapter
        #expect(!wrongSettingsAdapter.supportsImages)
        #expect(throws: AdapterError.self) {
            try wrongSettingsAdapter.validateConfiguration()
        }
        await #expect(throws: AdapterError.self) {
            try await wrongSettingsAdapter.testConnection()
        }
    }

    // MARK: - TC-JIKE-05: 直发模式配置校验与缺失凭据

    @Test("TC-JIKE-05: Direct mode validates access token presence without touching clipboard or workspace")
    func directModeMissingCredentialValidation() async {
        let context = makeAdapter(mode: .webSessionDirect, accessToken: nil)
        #expect(context.adapter.supportsImages)

        #expect(throws: AdapterError.missingCredential(key: JikeDestinationSettings.defaultAccessTokenKeychainKey)) {
            try context.adapter.validateConfiguration()
        }
        await #expect(throws: AdapterError.missingCredential(key: JikeDestinationSettings.defaultAccessTokenKeychainKey)) {
            try await context.adapter.testConnection()
        }
        await #expect(throws: AdapterError.missingCredential(key: JikeDestinationSettings.defaultAccessTokenKeychainKey)) {
            try await context.adapter.send(payload: CapturePayload(text: "需要登录"))
        }
        #expect(context.clipboard.writtenTexts.isEmpty)
        #expect(context.workspace.openedURLs.isEmpty)
        #expect(context.httpTransport.recordedRequests.isEmpty)
    }

    // MARK: - TC-JIKE-06: 直发纯文本发布（无圈子 vs 指定圈子）

    @Test("TC-JIKE-06: Direct mode sends originalPosts/create with required headers and optional submitToTopic")
    func directModePlainTextWithAndWithoutTopic() async throws {
        let accessToken = "example-access-token"
        let expectedDate = Date(timeIntervalSince1970: 1_732_455_000)

        // 1) Without topic -> omits submitToTopic, parses nested data.id
        let noTopicContext = makeAdapter(
            mode: .webSessionDirect,
            accessToken: accessToken,
            fixedDate: expectedDate
        )
        noTopicContext.httpTransport.enqueue(
            statusCode: 200,
            bodyString: #"{"success":true,"data":{"id":"example-post-id-1"}}"#
        )

        let receipt1 = try await noTopicContext.adapter.send(
            payload: CapturePayload(text: "即刻直发纯文本", createdAt: expectedDate)
        )
        #expect(noTopicContext.clipboard.writtenTexts.isEmpty)
        #expect(noTopicContext.workspace.openedURLs.isEmpty)
        #expect(receipt1.status == .published(remoteURL: URL(string: "https://web.okjike.com/originalPost/example-post-id-1")!))
        #expect(receipt1.finishedAt == expectedDate)

        let req1 = try #require(noTopicContext.httpTransport.recordedRequests.first)
        #expect(req1.url?.absoluteString == "https://api.ruguoapp.com/1.0/originalPosts/create")
        #expect(req1.httpMethod == "POST")
        #expect(req1.value(forHTTPHeaderField: "platform") == "web")
        #expect(req1.value(forHTTPHeaderField: "accept") == "application/json, text/plain, */*")
        #expect(req1.value(forHTTPHeaderField: "content-type") == "application/json")
        #expect(req1.value(forHTTPHeaderField: "x-jike-access-token") == accessToken)
        #expect(req1.value(forHTTPHeaderField: "Cookie") == nil)

        let req1BodyData = try #require(req1.httpBody)
        let body1 = try #require(try JSONSerialization.jsonObject(with: req1BodyData) as? [String: Any])
        #expect(body1["content"] as? String == "即刻直发纯文本")
        #expect((body1["pictureKeys"] as? [String]) == [])
        #expect(body1["syncToPersonalUpdate"] as? Bool == true)
        #expect(body1["submitToTopic"] == nil)

        // 2) With jikeTopicID -> includes submitToTopic, parses top-level id fallback
        let withTopicContext = makeAdapter(
            mode: .webSessionDirect,
            accessToken: accessToken,
            fixedDate: expectedDate
        )
        withTopicContext.httpTransport.enqueue(
            statusCode: 200,
            bodyString: #"{"id":"example-post-id-2"}"#
        )

        let receipt2 = try await withTopicContext.adapter.send(
            payload: CapturePayload(text: "发到指定圈子", jikeTopicID: "example-topic-id-01", createdAt: expectedDate)
        )
        #expect(receipt2.status == .published(remoteURL: URL(string: "https://web.okjike.com/originalPost/example-post-id-2")!))

        let req2 = try #require(withTopicContext.httpTransport.recordedRequests.first)
        let req2BodyData = try #require(req2.httpBody)
        let body2 = try #require(try JSONSerialization.jsonObject(with: req2BodyData) as? [String: Any])
        #expect(body2["submitToTopic"] as? String == "example-topic-id-01")
    }

    // MARK: - TC-JIKE-07: 直发两步多图上传与七牛隔离

    @Test("TC-JIKE-07: Direct mode fetches Qiniu uptoken, uploads multipart images without access token, and preserves pictureKeys order")
    func directModeTwoStepMultiImageUploadAndImageOnly() async throws {
        let tempDir = try TestTempDirectory(prefix: "jike-images")
        defer { tempDir.cleanup() }

        let img1URL = tempDir.fileURL(named: "first.png")
        let img2URL = tempDir.fileURL(named: "second.jpg")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: img1URL)
        try Data([0xFF, 0xD8, 0xFF, 0xE0]).write(to: img2URL)

        let accessToken = "example-access-token"
        let qiniuToken = "example-qiniu-uptoken"
        let context = makeAdapter(mode: .webSessionDirect, accessToken: accessToken)

        // Step 1: uptoken
        context.httpTransport.enqueue(
            statusCode: 200,
            bodyString: #"{"uptoken":"\#(qiniuToken)"}"#
        )
        // Step 2a: Qiniu upload 1 (top-level key)
        context.httpTransport.enqueue(
            statusCode: 200,
            bodyString: #"{"key":"example-pic-key-1.png"}"#
        )
        // Step 2b: Qiniu upload 2 (data.key)
        context.httpTransport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"key":"example-pic-key-2.jpg"}}"#
        )
        // Step 3: create originalPost
        context.httpTransport.enqueue(
            statusCode: 200,
            bodyString: #"{"data":{"id":"example-post-img-1"}}"#
        )

        let payload = CapturePayload(
            text: "",
            images: [
                AttachmentImage(localURL: img1URL, mimeType: "image/png"),
                AttachmentImage(localURL: img2URL, mimeType: "image/jpeg")
            ]
        )

        let receipt = try await context.adapter.send(payload: payload)
        #expect(receipt.status == .published(remoteURL: URL(string: "https://web.okjike.com/originalPost/example-post-img-1")!))

        let requests = context.httpTransport.recordedRequests
        #expect(requests.count == 4)

        // Verify Step 1 request
        #expect(requests[0].url?.absoluteString == "https://upload.ruguoapp.com/token?bucket=jike&uploadType=PIC")
        #expect(requests[0].httpMethod == "GET")
        #expect(requests[0].value(forHTTPHeaderField: "platform") == "web")
        #expect(requests[0].value(forHTTPHeaderField: "x-jike-access-token") == accessToken)

        // Verify Step 2a/2b Qiniu requests do NOT leak x-jike-access-token and follow token -> file multipart order
        for (index, qiniuReq) in [requests[1], requests[2]].enumerated() {
            #expect(qiniuReq.url?.absoluteString == "https://upload.qiniup.com/")
            #expect(qiniuReq.httpMethod == "POST")
            #expect(qiniuReq.value(forHTTPHeaderField: "x-jike-access-token") == nil)
            #expect(qiniuReq.value(forHTTPHeaderField: "accept") == "application/json, text/plain, */*")
            let contentType = try #require(qiniuReq.value(forHTTPHeaderField: "content-type"))
            #expect(contentType.hasPrefix("multipart/form-data; boundary="))

            let qiniuBodyData = try #require(qiniuReq.httpBody)
            let bodyText = String(decoding: qiniuBodyData, as: UTF8.self)
            let tokenRange = try #require(bodyText.range(of: "name=\"token\""))
            let fileRange = try #require(bodyText.range(of: "name=\"file\""))
            #expect(tokenRange.lowerBound < fileRange.lowerBound)
            #expect(bodyText.contains(qiniuToken))
            if index == 0 {
                #expect(bodyText.contains("filename=\"first.png\""))
                #expect(bodyText.contains("Content-Type: image/png"))
            } else {
                #expect(bodyText.contains("filename=\"second.jpg\""))
                #expect(bodyText.contains("Content-Type: image/jpeg"))
            }
        }

        // Verify Step 3 create body has ordered pictureKeys
        let createBodyData = try #require(requests[3].httpBody)
        let createBody = try #require(try JSONSerialization.jsonObject(with: createBodyData) as? [String: Any])
        #expect(createBody["content"] as? String == "")
        #expect((createBody["pictureKeys"] as? [String]) == ["example-pic-key-1.png", "example-pic-key-2.jpg"])
    }

    // MARK: - TC-JIKE-08: 推荐圈子拉取与 testConnection

    @Test("TC-JIKE-08: fetchDraftSuggestions parses topics, filters disabled topics, and testConnection validates token")
    func fetchDraftSuggestionsAndTestConnection() async throws {
        let context = makeAdapter(mode: .webSessionDirect, accessToken: "example-access-token")

        let suggestionsResponse = """
        {
          "topics": [
            {
              "id": "topic-1",
              "content": "独立开发者",
              "label": "RECOMMEND",
              "subscribersDescription": "5.2w 关注",
              "enableForUserPost": true
            },
            {
              "id": "topic-disabled",
              "content": "禁止发帖圈子",
              "label": "READONLY",
              "subscribersDescription": "100 关注",
              "enableForUserPost": false
            },
            {
              "id": "topic-1",
              "content": "独立开发者",
              "enableForUserPost": true
            },
            {
              "id": "topic-2",
              "content": "今天做了什么",
              "subscribersDescription": "12w 关注"
            }
          ]
        }
        """
        context.httpTransport.enqueue(statusCode: 200, bodyString: suggestionsResponse)

        let topics = try await context.adapter.fetchDraftSuggestions(
            content: "开发新功能",
            localTimezone: "Asia/Shanghai",
            limit: 5
        )
        #expect(topics.count == 2)
        #expect(topics[0].id == "topic-1")
        #expect(topics[0].content == "独立开发者")
        #expect(topics[0].label == "RECOMMEND")
        #expect(topics[0].subscribersDescription == "5.2w 关注")
        #expect(topics[1].id == "topic-2")

        let req = try #require(context.httpTransport.recordedRequests.first)
        #expect(req.url?.absoluteString == "https://api.ruguoapp.com/1.0/originalPosts/listDraftSuggestions")
        #expect(req.value(forHTTPHeaderField: "platform") == "web")
        #expect(req.value(forHTTPHeaderField: "x-jike-access-token") == "example-access-token")
        let reqBodyData = try #require(req.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: reqBodyData) as? [String: Any])
        #expect(body["content"] as? String == "开发新功能")
        #expect(body["localTimezone"] as? String == "Asia/Shanghai")
        #expect((body["pictures"] as? [Any])?.isEmpty == true)
        #expect(body["limit"] as? Int == 5)

        // testConnection reuses draft suggestions
        context.httpTransport.enqueue(statusCode: 200, bodyString: #"{"topics":[{"id":"topic-1","content":"独立开发者"}]}"#)
        let summary = try await context.adapter.testConnection()
        #expect(summary.contains("即刻"))
        #expect(!summary.contains("example-access-token"))
    }

    // MARK: - TC-JIKE-09: 并发防重入 401 Token 刷新

    @Test("TC-JIKE-09: 401 refreshes via response headers or JSON body, persists tokens, and coalesces concurrent refreshes")
    func tokenRefreshHeaderBodyAndSingleFlight() async throws {
        // 1) Refresh via case-insensitive response headers
        let headerContext = makeAdapter(
            mode: .webSessionDirect,
            accessToken: "expired-access-token",
            refreshToken: "initial-refresh-token"
        )
        headerContext.httpTransport.enqueue(statusCode: 401, bodyString: #"{"error":"token expired"}"#)
        headerContext.httpTransport.enqueue(
            statusCode: 200,
            headers: [
                "X-Jike-Access-Token": "refreshed-access-header",
                "X-Jike-Refresh-Token": "refreshed-refresh-header"
            ],
            bodyString: "{}"
        )
        headerContext.httpTransport.enqueue(statusCode: 200, bodyString: #"{"data":{"id":"post-after-header-refresh"}}"#)

        let receipt1 = try await headerContext.adapter.send(payload: CapturePayload(text: "401 Header 刷新"))
        #expect(receipt1.status == .published(remoteURL: URL(string: "https://web.okjike.com/originalPost/post-after-header-refresh")!))
        #expect(try headerContext.keychain.get(forKey: JikeDestinationSettings.defaultAccessTokenKeychainKey) == "refreshed-access-header")
        #expect(try headerContext.keychain.get(forKey: JikeDestinationSettings.defaultRefreshTokenKeychainKey) == "refreshed-refresh-header")

        let refreshReq = headerContext.httpTransport.recordedRequests[1]
        #expect(refreshReq.url?.absoluteString == "https://api.ruguoapp.com/app_auth_tokens.refresh")
        #expect(refreshReq.httpMethod == "POST")
        #expect(refreshReq.value(forHTTPHeaderField: "platform") == "web")
        #expect(refreshReq.value(forHTTPHeaderField: "x-jike-refresh-token") == "initial-refresh-token")
        #expect(headerContext.httpTransport.recordedRequests[2].value(forHTTPHeaderField: "x-jike-access-token") == "refreshed-access-header")

        // 2) Refresh via JSON body & concurrent single-flight coalescing
        let concurrentContext = makeAdapter(
            mode: .webSessionDirect,
            accessToken: "stale-token",
            refreshToken: "valid-refresh-token"
        )

        actor RefreshCounter {
            var refreshCalls = 0
            func increment() -> Int {
                refreshCalls += 1
                return refreshCalls
            }
        }
        let counter = RefreshCounter()

        concurrentContext.httpTransport.setHandler { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("app_auth_tokens.refresh") {
                _ = await counter.increment()
                try await Task.sleep(for: .milliseconds(30))
                return HTTPResponseData(
                    statusCode: 200,
                    headers: [:],
                    body: Data(#"{"x-jike-access-token":"new-body-access","refreshToken":"new-body-refresh"}"#.utf8)
                )
            }
            let sentToken = request.value(forHTTPHeaderField: "x-jike-access-token") ?? ""
            if sentToken == "stale-token" {
                return HTTPResponseData(statusCode: 401, headers: [:], body: Data(#"{"error":"expired"}"#.utf8))
            }
            return HTTPResponseData(statusCode: 200, headers: [:], body: Data(#"{"data":{"id":"ok-post"}}"#.utf8))
        }

        async let firstSend = concurrentContext.adapter.send(payload: CapturePayload(text: "并发请求 1"))
        async let secondSend = concurrentContext.adapter.send(payload: CapturePayload(text: "并发请求 2"))
        let (r1, r2) = try await (firstSend, secondSend)
        #expect(r1.status == .published(remoteURL: URL(string: "https://web.okjike.com/originalPost/ok-post")!))
        #expect(r2.status == .published(remoteURL: URL(string: "https://web.okjike.com/originalPost/ok-post")!))
        #expect(await counter.refreshCalls == 1)
        #expect(try concurrentContext.keychain.get(forKey: JikeDestinationSettings.defaultAccessTokenKeychainKey) == "new-body-access")
        #expect(try concurrentContext.keychain.get(forKey: JikeDestinationSettings.defaultRefreshTokenKeychainKey) == "new-body-refresh")

        // 3) Missing refresh token -> .unauthorized
        let missingRefreshContext = makeAdapter(mode: .webSessionDirect, accessToken: "stale", refreshToken: nil)
        missingRefreshContext.httpTransport.enqueue(statusCode: 401, bodyString: "{}")
        do {
            _ = try await missingRefreshContext.adapter.send(payload: CapturePayload(text: "无刷新令牌"))
            Issue.record("Expected .unauthorized")
        } catch let error as AdapterError {
            guard case .unauthorized = error else {
                Issue.record("Expected .unauthorized, got \(error)")
                return
            }
        }
    }

    // MARK: - TC-JIKE-10: 错误映射、脱敏、Token 清洗与失败重试保留圈子

    @Test("TC-JIKE-10: Maps 401/403/429/media errors, redacts secrets, cleans localStorage tokens, and preserves topic on retry")
    func errorMappingRedactionTokenCleaningAndRetry() async throws {
        // 1) Token sanitizer cleans JSON-quoted strings and whitespace
        #expect(JikeWebSessionTokenParser.cleanToken(#"  "example-access-token"  "#) == "example-access-token")
        #expect(JikeWebSessionTokenParser.cleanToken("example-refresh-token") == "example-refresh-token")
        #expect(JikeWebSessionTokenParser.cleanToken(#""null""#) == nil)
        #expect(JikeWebSessionTokenParser.cleanToken("undefined") == nil)
        #expect(JikeWebSessionTokenParser.cleanToken("   ") == nil)

        // 2) Error mapping & secret redaction (accessToken, refreshToken, uptoken)
        let secretAccess = "secret-jike-access-12345"
        let secretRefresh = "secret-jike-refresh-67890"
        let secretUptoken = "secret-qiniu-uptoken-abcde"

        // 403 -> .unauthorized with redacted secret
        let forbiddenContext = makeAdapter(mode: .webSessionDirect, accessToken: secretAccess)
        forbiddenContext.httpTransport.enqueue(
            statusCode: 403,
            bodyString: #"{"message":"forbidden for \#(secretAccess)"}"#
        )
        do {
            _ = try await forbiddenContext.adapter.send(payload: CapturePayload(text: "403 test"))
            Issue.record("Expected .unauthorized")
        } catch let error as AdapterError {
            guard case let .unauthorized(message) = error else {
                Issue.record("Expected .unauthorized, got \(error)")
                return
            }
            #expect(!message.contains(secretAccess))
            #expect(message.contains("[REDACTED]"))
        }

        // 429 -> .rateLimited with Retry-After
        let rateContext = makeAdapter(mode: .webSessionDirect, accessToken: secretAccess)
        rateContext.httpTransport.enqueue(
            statusCode: 429,
            headers: ["Retry-After": "12"],
            bodyString: #"{"error":"too fast \#(secretAccess)"}"#
        )
        do {
            _ = try await rateContext.adapter.send(payload: CapturePayload(text: "429 test"))
            Issue.record("Expected .rateLimited")
        } catch let error as AdapterError {
            guard case let .rateLimited(retryAfter, message) = error else {
                Issue.record("Expected .rateLimited, got \(error)")
                return
            }
            #expect(retryAfter == 12)
            #expect(!message.contains(secretAccess))
        }

        // Media upload failure redacts uptoken
        let tempDir = try TestTempDirectory(prefix: "jike-retry")
        defer { tempDir.cleanup() }
        let imgURL = tempDir.fileURL(named: "retry.png")
        try Data("png".utf8).write(to: imgURL)

        let uploadFailContext = makeAdapter(
            mode: .webSessionDirect,
            accessToken: secretAccess,
            refreshToken: secretRefresh
        )
        uploadFailContext.httpTransport.enqueue(statusCode: 200, bodyString: #"{"token":"\#(secretUptoken)"}"#)
        uploadFailContext.httpTransport.enqueue(
            statusCode: 400,
            bodyString: #"{"error":"invalid uptoken \#(secretUptoken)"}"#
        )
        do {
            _ = try await uploadFailContext.adapter.send(
                payload: CapturePayload(text: "图失败", images: [AttachmentImage(localURL: imgURL, mimeType: "image/png")])
            )
            Issue.record("Expected .mediaUploadFailed")
        } catch let error as AdapterError {
            guard case let .mediaUploadFailed(reason) = error else {
                Issue.record("Expected .mediaUploadFailed, got \(error)")
                return
            }
            #expect(!reason.contains(secretUptoken))
            #expect(!reason.contains(secretAccess))
            #expect(reason.contains("[REDACTED]"))
        }

        // 3) PublishCoordinator partial failure + RetryQueueStore retry preserves jikeTopicID
        let retryStore = RetryQueueStore(directoryURL: tempDir.url)
        let mediaStore = TempMediaStore(
            tmpDirectory: tempDir.url.appendingPathComponent("tmp"),
            retryDirectory: tempDir.url.appendingPathComponent("retry")
        )
        let jikeCtx = makeAdapter(mode: .webSessionDirect, accessToken: "ok-token")
        jikeCtx.httpTransport.enqueue(statusCode: 500, bodyString: #"{"error":"server busy"}"#)
        jikeCtx.httpTransport.enqueue(statusCode: 200, bodyString: #"{"data":{"id":"retried-post-1"}}"#)

        let coordinator = PublishCoordinator(
            adapters: [jikeCtx.adapter],
            retryQueueStore: retryStore,
            tempMediaStore: mediaStore
        )

        let initialSummary = try await coordinator.publish(
            payload: CapturePayload(text: "重试圈子", jikeTopicID: "topic-retry-keep"),
            destinationIDs: [jikeCtx.config.id]
        )
        let retryItem = try #require(initialSummary.pendingRetryItem)
        #expect(retryItem.payload.jikeTopicID == "topic-retry-keep")

        let retrySummary = try await coordinator.retry(itemID: retryItem.id)
        #expect(retrySummary.pendingRetryItem == nil)
        let secondReq = jikeCtx.httpTransport.recordedRequests[1]
        let secondReqBodyData = try #require(secondReq.httpBody)
        let secondBody = try #require(try JSONSerialization.jsonObject(with: secondReqBodyData) as? [String: Any])
        #expect(secondBody["submitToTopic"] as? String == "topic-retry-keep")
    }
}
