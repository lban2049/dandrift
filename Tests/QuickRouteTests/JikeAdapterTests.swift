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
        autoOpenBrowser: Bool = true,
        imageClipboardStrategy: JikeDestinationSettings.ImageClipboardStrategy = .preferText,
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
                    autoOpenBrowser: autoOpenBrowser,
                    imageClipboardStrategy: imageClipboardStrategy
                )
            )
        )
    }

    private func makeAdapter(
        config: DestinationConfig? = nil,
        autoOpenBrowser: Bool = true,
        imageClipboardStrategy: JikeDestinationSettings.ImageClipboardStrategy = .preferText,
        shouldOpenSucceed: Bool = true,
        fixedDate: Date = Date(timeIntervalSince1970: 1_732_450_000)
    ) -> (
        adapter: JikeAdapter,
        config: DestinationConfig,
        clipboard: MockClipboardService,
        workspace: MockWorkspaceOpener,
        dateProvider: FixedDateProvider
    ) {
        let resolvedConfig = config ?? makeConfig(
            autoOpenBrowser: autoOpenBrowser,
            imageClipboardStrategy: imageClipboardStrategy
        )
        let clipboard = MockClipboardService()
        let workspace = MockWorkspaceOpener(shouldSucceed: shouldOpenSucceed)
        let dateProvider = FixedDateProvider(now: fixedDate)
        let adapter = JikeAdapter(
            config: resolvedConfig,
            clipboard: clipboard,
            workspace: workspace,
            dateProvider: dateProvider
        )
        return (adapter, resolvedConfig, clipboard, workspace, dateProvider)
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
}
