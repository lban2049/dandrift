import Foundation
import QuickRouteAdapters
import QuickRouteCore
import Testing

@Suite("PublishCoordinator, HTTPTransport and AdapterRegistry Tests")
struct PublishCoordinatorTests {
    // MARK: - Helpers

    private func makeIsolatedStores(
        tempDir: TestTempDirectory,
        dateProvider: FixedDateProvider = FixedDateProvider(),
        adapters: [any DestinationAdapter] = []
    ) throws -> (
        coordinator: PublishCoordinator,
        retryStore: RetryQueueStore,
        mediaStore: TempMediaStore
    ) {
        let storageDir = try tempDir.subdirectory("app-support")
        let tmpMediaDir = try tempDir.subdirectory("tmp-media")
        let retryMediaDir = try tempDir.subdirectory("retry-media")

        let retryStore = RetryQueueStore(directoryURL: storageDir)
        let mediaStore = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)
        let coordinator = PublishCoordinator(
            adapters: adapters,
            retryQueueStore: retryStore,
            tempMediaStore: mediaStore,
            dateProvider: dateProvider
        )
        return (coordinator, retryStore, mediaStore)
    }

    // MARK: - TC-COORD-01: All destinations succeed

    @Test("TC-COORD-01: Concurrent all-success updates receipts (max 10) and cleans temp media when enabled")
    func allDestinationsSucceedConcurrentlyAndCapReceipts() async throws {
        let tempDir = try TestTempDirectory(prefix: "coord-01")
        defer { tempDir.cleanup() }

        let dateProvider = FixedDateProvider()
        let concurrencyTracker = ConcurrencyTracker()

        let adapterA = MockDestinationAdapter(
            kind: .markdown,
            displayName: "Markdown",
            dateProvider: dateProvider
        )
        let adapterB = MockDestinationAdapter(
            kind: .flomo,
            displayName: "flomo",
            dateProvider: dateProvider
        )
        let adapterC = MockDestinationAdapter(
            kind: .customWebhook,
            displayName: "Blog",
            dateProvider: dateProvider
        )

        for adapter in [adapterA, adapterB, adapterC] {
            let id = adapter.id
            adapter.setSendHandler { _ in
                await concurrencyTracker.enter()
                try await Task.sleep(for: .milliseconds(40))
                await concurrencyTracker.leave()
                return PublishReceipt(
                    destinationID: id,
                    status: .published(remoteURL: URL(string: "https://example.com/\(id.uuidString)")),
                    finishedAt: dateProvider.now
                )
            }
        }

        let (coordinator, retryStore, mediaStore) = try makeIsolatedStores(
            tempDir: tempDir,
            dateProvider: dateProvider,
            adapters: [adapterA, adapterB, adapterC]
        )

        let tempImageURL = try await mediaStore.saveTemporaryImage(
            data: Data("coord-01-png".utf8),
            fileExtension: "png",
            preferredFileName: "shot-01.png"
        )
        let payload = CapturePayload(
            text: "并发发送成功测试 #QuickRoute",
            images: [AttachmentImage(localURL: tempImageURL, mimeType: "image/png", createdAt: dateProvider.now)],
            createdAt: dateProvider.now
        )

        let summary = try await coordinator.publish(
            payload: payload,
            destinationIDs: [adapterA.id, adapterB.id, adapterC.id],
            cleanupTempMediaOnSuccess: true
        )

        // Verify all 3 adapters ran concurrently and succeeded
        #expect(await concurrencyTracker.maxConcurrent == 3)
        #expect(summary.results.count == 3)
        for id in [adapterA.id, adapterB.id, adapterC.id] {
            let result = try #require(summary.results[id])
            if case let .success(receipt) = result {
                #expect(receipt.destinationID == id)
            } else {
                Issue.record("Expected success for \(id)")
            }
        }
        #expect(summary.pendingRetryItem == nil)
        #expect(try await retryStore.loadRetryItems().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: tempImageURL.path))

        // Verify memory-only recentReceipts capped strictly at 10 entries across 12 total sends
        let singleAdapter = MockDestinationAdapter(
            kind: .markdown,
            displayName: "Single",
            dateProvider: dateProvider
        )
        await coordinator.register(adapter: singleAdapter)

        // We already have 3 receipts; send 9 more times = 12 total receipts -> keep newest 10
        for index in 1...9 {
            dateProvider.advance(by: 1)
            let p = CapturePayload(text: "Batch \(index)", createdAt: dateProvider.now)
            _ = try await coordinator.publish(
                payload: p,
                destinationIDs: [singleAdapter.id],
                cleanupTempMediaOnSuccess: true
            )
        }

        let recent = await coordinator.recentReceipts
        #expect(recent.count == 10)
        // Newest receipt is from the last send, oldest 2 from the first batch were evicted
        #expect(recent.first?.destinationID == singleAdapter.id)
        #expect(recent.first?.finishedAt == dateProvider.now)
    }

    @Test("TC-COORD-01b: Preserves temp media when cleanupTempMediaOnSuccess is false")
    func preservesTempMediaWhenCleanupDisabled() async throws {
        let tempDir = try TestTempDirectory(prefix: "coord-01b")
        defer { tempDir.cleanup() }

        let dateProvider = FixedDateProvider()
        let adapter = MockDestinationAdapter(kind: .markdown, displayName: "Markdown", dateProvider: dateProvider)
        let (coordinator, _, mediaStore) = try makeIsolatedStores(
            tempDir: tempDir,
            dateProvider: dateProvider,
            adapters: [adapter]
        )

        let tempImageURL = try await mediaStore.saveTemporaryImage(
            data: Data("keep-me".utf8),
            fileExtension: "png",
            preferredFileName: "keep.png"
        )
        let payload = CapturePayload(
            text: "保留临时文件",
            images: [AttachmentImage(localURL: tempImageURL, mimeType: "image/png", createdAt: dateProvider.now)],
            createdAt: dateProvider.now
        )

        let summary = try await coordinator.publish(
            payload: payload,
            destinationIDs: [adapter.id],
            cleanupTempMediaOnSuccess: false
        )

        #expect(summary.pendingRetryItem == nil)
        #expect(FileManager.default.fileExists(atPath: tempImageURL.path))
    }

    // MARK: - TC-COORD-02: Partial success / failure isolation + media migration

    @Test("TC-COORD-02: Isolates partial failures, enqueues only failed destinations, and moves temp media to retry-media")
    func partialFailureIsolatesSuccessAndMigratesMedia() async throws {
        let tempDir = try TestTempDirectory(prefix: "coord-02")
        defer { tempDir.cleanup() }

        let dateProvider = FixedDateProvider()
        let adapterA = MockDestinationAdapter(kind: .markdown, displayName: "Markdown", dateProvider: dateProvider)
        let adapterB = MockDestinationAdapter(kind: .x, displayName: "X", isPublicChannel: true, dateProvider: dateProvider)
        let adapterC = MockDestinationAdapter(kind: .flomo, displayName: "flomo", dateProvider: dateProvider)

        adapterA.setSendStatus(.published(remoteURL: nil))
        adapterB.setSendError(AdapterError.unauthorized(message: "Token expired"))
        adapterC.setSendError(AdapterError.networkTimeout)

        let (coordinator, retryStore, mediaStore) = try makeIsolatedStores(
            tempDir: tempDir,
            dateProvider: dateProvider,
            adapters: [adapterA, adapterB, adapterC]
        )

        let originalImageURL = try await mediaStore.saveTemporaryImage(
            data: Data("partial-failure-image".utf8),
            fileExtension: "png",
            preferredFileName: "a.png"
        )
        let payload = CapturePayload(
            text: "部分失败隔离测试",
            images: [AttachmentImage(localURL: originalImageURL, mimeType: "image/png", createdAt: dateProvider.now)],
            createdAt: dateProvider.now
        )

        let summary = try await coordinator.publish(
            payload: payload,
            destinationIDs: [adapterA.id, adapterB.id, adapterC.id],
            cleanupTempMediaOnSuccess: true
        )

        // A succeeded independently; B & C failed with expected errors
        #expect(summary.results[adapterA.id] == .success(PublishReceipt(destinationID: adapterA.id, status: .published(remoteURL: nil), finishedAt: dateProvider.now)))
        #expect(summary.results[adapterB.id] == .failure(.unauthorized(message: "Token expired")))
        #expect(summary.results[adapterC.id] == .failure(.networkTimeout))

        // Only B & C are in PendingRetryItem; A is NOT included
        let retryItem = try #require(summary.pendingRetryItem)
        let failedIDs = Set(retryItem.failedDestinations.map(\.destinationID))
        #expect(failedIDs == Set([adapterB.id, adapterC.id]))
        #expect(!failedIDs.contains(adapterA.id))

        // Temp media moved from tmp-media to retry-media and paths updated in both summary and persisted queue
        let migratedURL = try #require(retryItem.payload.images.first?.localURL)
        #expect(migratedURL.deletingLastPathComponent().standardizedFileURL == mediaStore.retryDirectory.standardizedFileURL)
        #expect(!FileManager.default.fileExists(atPath: originalImageURL.path))
        #expect(FileManager.default.fileExists(atPath: migratedURL.path))
        #expect(summary.updatedPayload.images.first?.localURL == migratedURL)

        let storedItems = try await retryStore.loadRetryItems()
        #expect(storedItems == [retryItem])

        // Recent receipts recorded only the successful destination (A)
        let recent = await coordinator.recentReceipts
        #expect(recent.count == 1)
        #expect(recent.first?.destinationID == adapterA.id)
    }

    // MARK: - TC-COORD-03: Retry only failed destinations

    @Test("TC-COORD-03: Retries only failed destinations without re-calling succeeded adapters and cleans up retry-media")
    func retryExecutesOnlyFailedDestinationsAndCleansUp() async throws {
        let tempDir = try TestTempDirectory(prefix: "coord-03")
        defer { tempDir.cleanup() }

        let dateProvider = FixedDateProvider()
        let adapterA = MockDestinationAdapter(kind: .markdown, displayName: "Markdown", dateProvider: dateProvider)
        let adapterB = MockDestinationAdapter(kind: .x, displayName: "X", isPublicChannel: true, dateProvider: dateProvider)
        let adapterC = MockDestinationAdapter(kind: .flomo, displayName: "flomo", dateProvider: dateProvider)

        adapterA.setSendStatus(.published(remoteURL: nil))
        adapterB.setSendError(AdapterError.unauthorized(message: "Token expired"))
        adapterC.setSendError(AdapterError.networkTimeout)

        let (coordinator, retryStore, mediaStore) = try makeIsolatedStores(
            tempDir: tempDir,
            dateProvider: dateProvider,
            adapters: [adapterA, adapterB, adapterC]
        )

        let originalImageURL = try await mediaStore.saveTemporaryImage(
            data: Data("retry-image".utf8),
            fileExtension: "png",
            preferredFileName: "retry.png"
        )
        let payload = CapturePayload(
            text: "仅重试失败项测试",
            images: [AttachmentImage(localURL: originalImageURL, mimeType: "image/png", createdAt: dateProvider.now)],
            createdAt: dateProvider.now
        )

        let initialSummary = try await coordinator.publish(
            payload: payload,
            destinationIDs: [adapterA.id, adapterB.id, adapterC.id]
        )
        let retryItem = try #require(initialSummary.pendingRetryItem)
        let retryImageURL = try #require(retryItem.payload.images.first?.localURL)

        #expect(adapterA.sendCallCount == 1)
        #expect(adapterB.sendCallCount == 1)
        #expect(adapterC.sendCallCount == 1)
        #expect(FileManager.default.fileExists(atPath: retryImageURL.path))

        // Fix B and C before retrying
        dateProvider.advance(by: 5)
        adapterB.setSendStatus(.published(remoteURL: URL(string: "https://x.com/i/web/status/999")))
        adapterC.setSendStatus(.warning(message: "仅发送文字"))

        let retrySummary = try await coordinator.retry(itemID: retryItem.id)

        // A must NEVER be called again
        #expect(adapterA.sendCallCount == 1)
        #expect(adapterB.sendCallCount == 2)
        #expect(adapterC.sendCallCount == 2)

        // Retry payload passed to B & C contains the migrated retry-media path
        #expect(adapterB.receivedPayloads.last?.images.first?.localURL == retryImageURL)
        #expect(adapterC.receivedPayloads.last?.images.first?.localURL == retryImageURL)

        #expect(retrySummary.results.count == 2)
        #expect(retrySummary.results[adapterA.id] == nil)
        #expect(retrySummary.pendingRetryItem == nil)
        #expect(try await retryStore.loadRetryItems().isEmpty)

        // Unreferenced retry-media is removed after all failed destinations succeed
        #expect(!FileManager.default.fileExists(atPath: retryImageURL.path))
    }

    @Test("TC-COORD-03b: Partial failure on retry retains remaining failed destinations and deleteRetryItem cleans media with ref counting")
    func partialRetryAndDeleteWithReferenceCounting() async throws {
        let tempDir = try TestTempDirectory(prefix: "coord-03b")
        defer { tempDir.cleanup() }

        let dateProvider = FixedDateProvider()
        let adapterA = MockDestinationAdapter(kind: .markdown, displayName: "Markdown", dateProvider: dateProvider)
        let adapterB = MockDestinationAdapter(kind: .x, displayName: "X", dateProvider: dateProvider)

        adapterA.setSendError(AdapterError.networkTimeout)
        adapterB.setSendError(AdapterError.serverError(statusCode: 500, bodySnippet: "Internal Error"))

        let (coordinator, retryStore, mediaStore) = try makeIsolatedStores(
            tempDir: tempDir,
            dateProvider: dateProvider,
            adapters: [adapterA, adapterB]
        )

        let imgURL = try await mediaStore.saveTemporaryImage(data: Data("shared".utf8), fileExtension: "png")
        let payload = CapturePayload(
            text: "二次失败与删除引用计数测试",
            images: [AttachmentImage(localURL: imgURL, mimeType: "image/png", createdAt: dateProvider.now)],
            createdAt: dateProvider.now
        )

        let first = try await coordinator.publish(payload: payload, destinationIDs: [adapterA.id, adapterB.id])
        let firstItem = try #require(first.pendingRetryItem)
        let retryImgURL = try #require(firstItem.payload.images.first?.localURL)

        // Enqueue a second item sharing the same retry-media file
        let sharedItem = PendingRetryItem(
            payload: firstItem.payload,
            failedDestinations: [
                FailedDestinationEntry(destinationID: adapterB.id, destinationName: "X", errorMessage: "Err", failedAt: dateProvider.now)
            ],
            createdAt: dateProvider.now
        )
        try await retryStore.enqueue(sharedItem)

        // Fix A, keep B failing -> retry firstItem
        adapterA.setSendStatus(.published(remoteURL: nil))
        let second = try await coordinator.retryFailed(item: firstItem)
        let updatedFirst = try #require(second.pendingRetryItem)
        #expect(updatedFirst.retryCount == 1)
        #expect(updatedFirst.failedDestinations.map(\.destinationID) == [adapterB.id])
        #expect(FileManager.default.fileExists(atPath: retryImgURL.path))

        // Delete first item -> sharedItem still references retryImgURL, so file must stay
        _ = try await coordinator.deleteRetryItem(id: updatedFirst.id)
        #expect(FileManager.default.fileExists(atPath: retryImgURL.path))

        // Delete second (last) item -> retryImgURL must be deleted
        _ = try await coordinator.deleteRetryItem(id: sharedItem.id)
        #expect(!FileManager.default.fileExists(atPath: retryImgURL.path))
    }

    // MARK: - TC-COORD-04: Empty destination & empty payload guards

    @Test("TC-COORD-04: Rejects empty destinationIDs or empty payload without calling adapters or writing disk")
    func guardsEmptyDestinationsAndEmptyPayload() async throws {
        let tempDir = try TestTempDirectory(prefix: "coord-04")
        defer { tempDir.cleanup() }

        let dateProvider = FixedDateProvider()
        let adapter = MockDestinationAdapter(kind: .markdown, displayName: "Markdown", dateProvider: dateProvider)
        let (coordinator, retryStore, _) = try makeIsolatedStores(
            tempDir: tempDir,
            dateProvider: dateProvider,
            adapters: [adapter]
        )

        // 1. Empty destinationIDs
        let validPayload = CapturePayload(text: "有效文本", createdAt: dateProvider.now)
        await #expect(throws: AdapterError.noDestinationSelected) {
            _ = try await coordinator.publish(payload: validPayload, destinationIDs: [])
        }

        // 2. Empty payload (whitespace only, no images)
        let emptyPayload = CapturePayload(text: "   \n\t  ", images: [], createdAt: dateProvider.now)
        await #expect(throws: AdapterError.emptyPayload) {
            _ = try await coordinator.publish(payload: emptyPayload, destinationIDs: [adapter.id])
        }

        #expect(adapter.sendCallCount == 0)
        #expect(!FileManager.default.fileExists(atPath: retryStore.pendingRetriesFileURL.path))
        #expect(await coordinator.recentReceipts.isEmpty)
    }

    // MARK: - URLSessionHTTPTransport & AdapterRegistry

    @Test("URLSessionHTTPTransport defaults to 30s timeouts and maps URLError.timedOut to AdapterError.networkTimeout")
    func urlSessionTransportTimeoutsAndErrorMapping() async throws {
        let defaultTransport = URLSessionHTTPTransport()
        #expect(defaultTransport.session.configuration.timeoutIntervalForRequest == 30)
        #expect(defaultTransport.session.configuration.timeoutIntervalForResource == 30)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 30
        let stubSession = URLSession(configuration: config)
        let transport = URLSessionHTTPTransport(session: stubSession)

        StubURLProtocol.setNextResult(
            .success((
                HTTPURLResponse(
                    url: URL(string: "https://api.example.com/v1/test")!,
                    statusCode: 201,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data("{\"ok\":true}".utf8)
            ))
        )

        var req = URLRequest(url: URL(string: "https://api.example.com/v1/test")!)
        req.httpMethod = "POST"
        let response = try await transport.send(req)
        #expect(response.statusCode == 201)
        #expect(response.body == Data("{\"ok\":true}".utf8))

        StubURLProtocol.setNextResult(.failure(URLError(.timedOut)))
        await #expect(throws: AdapterError.networkTimeout) {
            _ = try await transport.send(req)
        }
    }

    @Test("AdapterRegistry wires AdapterDependencies and supports factory registration")
    func adapterRegistryFactoryWiring() {
        let deps = AdapterDependencies(
            keychain: InMemoryKeychainStore(),
            httpTransport: MockHTTPTransport(),
            clipboard: MockClipboardService(),
            workspace: MockWorkspaceOpener(),
            dateProvider: FixedDateProvider(),
            mediaHost: MockMediaHost()
        )

        let mockAdapter = MockDestinationAdapter(kind: .flomo, displayName: "flomo")
        let registry = AdapterRegistry(
            dependencies: deps,
            factories: [
                .flomo: { config, _ in
                    MockDestinationAdapter(
                        id: config.id,
                        kind: config.kind,
                        displayName: config.name,
                        isPublicChannel: config.isPublicChannel
                    )
                },
                .x: { _, _ in
                    nil
                }
            ]
        )

        let flomoConfig = DestinationConfig(
            id: mockAdapter.id,
            kind: .flomo,
            name: "My flomo",
            isEnabled: true,
            isPublicChannel: false,
            settings: .flomo(FlomoDestinationSettings())
        )
        let disabledConfig = DestinationConfig(
            kind: .flomo,
            name: "Disabled flomo",
            isEnabled: false,
            isPublicChannel: false,
            settings: .flomo(FlomoDestinationSettings())
        )
        let overriddenNilConfig = DestinationConfig(
            kind: .x,
            name: "X",
            isEnabled: true,
            isPublicChannel: true,
            settings: .x(XDestinationSettings())
        )

        let built = registry.makeAdapters(for: [flomoConfig, disabledConfig, overriddenNilConfig])
        #expect(built.count == 1)
        #expect(built.first?.id == flomoConfig.id)
        #expect(built.first?.displayName == "My flomo")
        #expect(registry.makeAdapter(for: overriddenNilConfig) == nil)
    }

    @Test("AdapterRegistry registers all 5 DestinationKind adapters by default")
    func adapterRegistryDefaultFactories() {
        let deps = AdapterDependencies(
            keychain: InMemoryKeychainStore(),
            httpTransport: MockHTTPTransport(),
            clipboard: MockClipboardService(),
            workspace: MockWorkspaceOpener(),
            dateProvider: FixedDateProvider(),
            mediaHost: MockMediaHost()
        )
        let registry = AdapterRegistry(dependencies: deps)

        for kind in DestinationKind.allCases {
            #expect(registry.supports(kind))
        }

        let markdownConfig = DestinationConfig(
            kind: .markdown,
            name: "Obsidian Vault",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 0,
            settings: .markdown(MarkdownDestinationSettings(rootDirectoryPath: "/tmp/quickroute-vault"))
        )
        let flomoConfig = DestinationConfig(
            kind: .flomo,
            name: "flomo",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 1,
            settings: .flomo(FlomoDestinationSettings())
        )
        let xConfig = DestinationConfig(
            kind: .x,
            name: "X",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 2,
            settings: .x(XDestinationSettings(mode: .webIntent))
        )
        let jikeConfig = DestinationConfig(
            kind: .jike,
            name: "即刻",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 3,
            settings: .jike(JikeDestinationSettings())
        )
        let webhookConfig = DestinationConfig(
            kind: .customWebhook,
            name: "CMS Draft",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 4,
            settings: .customWebhook(CustomWebhookSettings(endpointURL: "https://api.example.com/posts"))
        )

        let markdownAdapter = registry.makeAdapter(for: markdownConfig)
        let flomoAdapter = registry.makeAdapter(for: flomoConfig)
        let xAdapter = registry.makeAdapter(for: xConfig)
        let jikeAdapter = registry.makeAdapter(for: jikeConfig)
        let webhookAdapter = registry.makeAdapter(for: webhookConfig)

        #expect(markdownAdapter is MarkdownAdapter)
        #expect(markdownAdapter?.id == markdownConfig.id)
        #expect(markdownAdapter?.displayName == "Obsidian Vault")

        #expect(flomoAdapter is FlomoAdapter)
        #expect(flomoAdapter?.id == flomoConfig.id)
        #expect(flomoAdapter?.displayName == "flomo")

        #expect(xAdapter is XAdapter)
        #expect(xAdapter?.id == xConfig.id)
        #expect(xAdapter?.displayName == "X")
        #expect(xAdapter?.isPublicChannel == true)

        #expect(jikeAdapter is JikeAdapter)
        #expect(jikeAdapter?.id == jikeConfig.id)
        #expect(jikeAdapter?.displayName == "即刻")
        #expect(jikeAdapter?.isPublicChannel == true)

        #expect(webhookAdapter is CustomWebhookAdapter)
        #expect(webhookAdapter?.id == webhookConfig.id)
        #expect(webhookAdapter?.displayName == "CMS Draft")
        #expect(webhookAdapter?.isPublicChannel == true)

        let allBuilt = registry.makeAdapters(for: [markdownConfig, flomoConfig, xConfig, jikeConfig, webhookConfig])
        #expect(allBuilt.count == 5)

        let mismatchedFlomo = DestinationConfig(
            kind: .flomo,
            name: "Broken flomo",
            isEnabled: true,
            isPublicChannel: false,
            settings: .markdown(MarkdownDestinationSettings())
        )
        let mismatchedX = DestinationConfig(
            kind: .x,
            name: "Broken X",
            isEnabled: true,
            isPublicChannel: true,
            settings: .jike(JikeDestinationSettings())
        )
        let mismatchedJike = DestinationConfig(
            kind: .jike,
            name: "Broken Jike",
            isEnabled: true,
            isPublicChannel: true,
            settings: .x(XDestinationSettings())
        )
        #expect(registry.makeAdapter(for: mismatchedFlomo) == nil)
        #expect(registry.makeAdapter(for: mismatchedX) == nil)
        #expect(registry.makeAdapter(for: mismatchedJike) == nil)
    }
}

private actor ConcurrencyTracker {
    private var current = 0
    private(set) var maxConcurrent = 0

    func enter() {
        current += 1
        if current > maxConcurrent {
            maxConcurrent = current
        }
    }

    func leave() {
        current = max(0, current - 1)
    }
}

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private final class Storage: @unchecked Sendable {
        private let lock = NSLock()
        private var nextResult: Result<(HTTPURLResponse, Data), Error>?

        func set(_ result: Result<(HTTPURLResponse, Data), Error>) {
            lock.withLock {
                nextResult = result
            }
        }

        func take() -> Result<(HTTPURLResponse, Data), Error>? {
            lock.withLock {
                nextResult
            }
        }
    }

    private static let storage = Storage()

    static func setNextResult(_ result: Result<(HTTPURLResponse, Data), Error>) {
        storage.set(result)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let result = Self.storage.take()
        guard let result else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        switch result {
        case let .success((response, data)):
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case let .failure(error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
