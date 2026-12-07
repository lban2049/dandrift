import Foundation
import QuickRouteCore
import Testing

@Suite("CapturePanelState Interaction & State Machine Tests")
@MainActor
struct CapturePanelStateTests {
    // MARK: - Helpers

    private func makeDestinations() -> (
        markdown: DestinationConfig,
        flomo: DestinationConfig,
        x: DestinationConfig,
        jike: DestinationConfig
    ) {
        let markdown = DestinationConfig(
            kind: .markdown,
            name: "Markdown",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 0,
            settings: .markdown(MarkdownDestinationSettings(rootDirectoryPath: "/tmp/quickroute-vault"))
        )
        let flomo = DestinationConfig(
            kind: .flomo,
            name: "flomo",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 1,
            settings: .flomo(FlomoDestinationSettings())
        )
        let x = DestinationConfig(
            kind: .x,
            name: "X",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 2,
            settings: .x(XDestinationSettings())
        )
        let jike = DestinationConfig(
            kind: .jike,
            name: "即刻",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 3,
            settings: .jike(JikeDestinationSettings())
        )
        return (markdown, flomo, x, jike)
    }

    // MARK: - TC-UI-01: Esc on empty panel closes immediately

    @Test("TC-UI-01: Escape on empty panel requests immediate close without discard confirmation")
    func escapeOnEmptyPanelClosesDirectly() {
        let dests = makeDestinations()
        let state = CapturePanelState(destinations: [dests.markdown, dests.x])

        #expect(state.hasContent == false)
        #expect(state.isClosed == false)

        state.handleEscape()

        #expect(state.pendingDiscardConfirmation == false)
        #expect(state.isClosed == true)
        #expect(state.closeRequestCount == 1)
    }

    // MARK: - TC-UI-02: Esc on non-empty panel prompts confirmation and clears draft on confirm

    @Test("TC-UI-02: Escape on non-empty panel enters discard confirmation and clears draft upon confirm")
    func escapeOnNonEmptyPanelPromptsAndClearsOnConfirm() async throws {
        let tempDir = try TestTempDirectory(prefix: "panel-ui-02")
        defer { tempDir.cleanup() }

        let retryStore = RetryQueueStore(directoryURL: tempDir.url)
        let dests = makeDestinations()
        let state = CapturePanelState(
            destinations: [dests.markdown],
            retryQueueStore: retryStore,
            draftDebounceDuration: .milliseconds(20)
        )

        state.text = "未发送的重要灵感"
        try await Task.sleep(for: .milliseconds(60))
        #expect(try await retryStore.loadDraft()?.text == "未发送的重要灵感")

        // First Escape opens confirmation instead of closing
        state.handleEscape()
        #expect(state.pendingDiscardConfirmation == true)
        #expect(state.isClosed == false)
        #expect(state.text == "未发送的重要灵感")

        // Cancel discard keeps content and closes prompt
        state.cancelDiscard()
        #expect(state.pendingDiscardConfirmation == false)
        #expect(state.isClosed == false)
        #expect(state.text == "未发送的重要灵感")

        // Escape again -> confirm discard clears draft and recovery file and requests close
        state.handleEscape()
        #expect(state.pendingDiscardConfirmation == true)
        await state.confirmDiscard()

        #expect(state.pendingDiscardConfirmation == false)
        #expect(state.text.isEmpty)
        #expect(state.images.isEmpty)
        #expect(state.hasContent == false)
        #expect(state.isClosed == true)
        #expect(try await retryStore.loadDraft() == nil)
    }

    // MARK: - TC-UI-03: Unlimited multi-image addition, deduplication, and full draft restore

    @Test("TC-UI-03: Supports >4 images without truncation, deduplicates by id/path, and restores full order")
    func imageUnlimitedAdditionDeduplicationAndRestore() async throws {
        let tempDir = try TestTempDirectory(prefix: "panel-ui-03")
        defer { tempDir.cleanup() }

        let retryStore = RetryQueueStore(directoryURL: tempDir.url)
        let state = CapturePanelState(
            retryQueueStore: retryStore,
            draftDebounceDuration: .milliseconds(20)
        )

        let imgURLs = try (1...6).map { index in
            let url = tempDir.fileURL(named: "quickroute-\(index).png")
            try Data("img-\(index)".utf8).write(to: url)
            return url
        }
        let images = imgURLs.map { AttachmentImage(localURL: $0, mimeType: "image/png") }
        let duplicateByPath = AttachmentImage(localURL: imgURLs[0], mimeType: "image/png")
        let duplicateByID = AttachmentImage(
            id: images[1].id,
            localURL: tempDir.fileURL(named: "other-path.png"),
            mimeType: "image/png"
        )

        #expect(state.addImage(images[0]) == true)
        #expect(state.addImage(duplicateByPath) == false)
        #expect(state.addImage(images[1]) == true)
        #expect(state.addImage(duplicateByID) == false)

        for img in images.dropFirst(2) {
            #expect(state.addImage(img) == true)
        }
        #expect(state.images == images)
        #expect(state.images.count == 6)

        await state.flushPendingDraftSave()

        let restoredState = CapturePanelState(retryQueueStore: retryStore)
        await restoredState.restoreDraft()
        #expect(restoredState.images == images)
    }

    // MARK: - TC-UI-04: Private selection remembered, public selection reset (unless disabled)

    @Test("TC-UI-04: Remembers private selection and resets public selection on new session")
    func privateMemoryAndPublicResetPolicy() {
        let dests = makeDestinations()
        let state = CapturePanelState(
            destinations: [dests.markdown, dests.flomo, dests.x, dests.jike],
            settings: AppSettings(rememberPrivateSelection: true, resetPublicSelectionOnOpen: true)
        )

        // User toggles Markdown (index 0) and X (index 2)
        state.toggleDestination(atIndex: 0)
        state.toggleDestination(atIndex: 2)
        #expect(state.isDestinationSelected(dests.markdown.id) == true)
        #expect(state.isDestinationSelected(dests.x.id) == true)

        // Open a new session with default protection enabled
        state.beginNewSession()
        #expect(state.isDestinationSelected(dests.markdown.id) == true)
        #expect(state.isDestinationSelected(dests.flomo.id) == false)
        #expect(state.isDestinationSelected(dests.x.id) == false)
        #expect(state.isDestinationSelected(dests.jike.id) == false)

        // Also works across a newly constructed CapturePanelState using persisted settings
        let persistedState = CapturePanelState(
            destinations: [dests.markdown, dests.flomo, dests.x, dests.jike],
            settings: state.settings
        )
        #expect(persistedState.isDestinationSelected(dests.markdown.id) == true)
        #expect(persistedState.isDestinationSelected(dests.x.id) == false)

        // When resetPublicSelectionOnOpen is disabled, public selection is also remembered
        let unprotectedState = CapturePanelState(
            destinations: [dests.markdown, dests.flomo, dests.x, dests.jike],
            settings: AppSettings(rememberPrivateSelection: true, resetPublicSelectionOnOpen: false)
        )
        unprotectedState.toggleDestination(atIndex: 0) // Select Markdown
        unprotectedState.toggleDestination(atIndex: 2) // Select X
        unprotectedState.beginNewSession()
        #expect(unprotectedState.isDestinationSelected(dests.markdown.id) == true)
        #expect(unprotectedState.isDestinationSelected(dests.x.id) == true)
    }

    // MARK: - TC-UI-05: Partial failure locks succeeded destinations and exposes retry state

    @Test("TC-UI-05: Partial failure locks succeeded chips, keeps error summary, and switches primary button")
    func partialFailureLocksSucceededChips() async {
        let dests = makeDestinations()
        let state = CapturePanelState(destinations: [dests.markdown, dests.flomo, dests.x])

        state.text = "同步测试内容"
        state.toggleDestination(atIndex: 0) // Markdown
        state.toggleDestination(atIndex: 2) // X
        #expect(state.isSubmittable == true)
        #expect(state.destinationsToDispatch == [dests.markdown.id, dests.x.id])

        state.beginSubmitting()
        #expect(state.phase == .submitting)
        #expect(state.isSubmittable == false)

        let results: [UUID: Result<PublishReceipt, AdapterError>] = [
            dests.markdown.id: .success(
                PublishReceipt(destinationID: dests.markdown.id, status: .published(remoteURL: nil))
            ),
            dests.x.id: .failure(.unauthorized(message: "Token expired"))
        ]

        await state.applyPublishResults(results, pendingRetryCount: 1)

        #expect(state.phase == .partialFailure(failedCount: 1))
        #expect(state.isDestinationLocked(dests.markdown.id) == true)
        #expect(state.isDestinationLocked(dests.x.id) == false)
        #expect(state.failedDestinationErrors[dests.x.id]?.contains("Token expired") == true)
        #expect(state.failedDestinationErrors[dests.markdown.id] == nil)
        #expect(state.pendingRetryCount == 1)
        #expect(state.primaryButtonTitle == "重试失败项 (1)")
        #expect(state.destinationsToDispatch == [dests.x.id])

        // Attempting to toggle locked Markdown chip has no effect
        let selectedBeforeToggle = state.isDestinationSelected(dests.markdown.id)
        state.toggleDestination(atIndex: 0)
        #expect(state.isDestinationSelected(dests.markdown.id) == selectedBeforeToggle)
        #expect(state.isDestinationLocked(dests.markdown.id) == true)
    }

    // MARK: - TC-UI-06: removeImage & debounced draft persistence + cleanup on publish

    @Test("TC-UI-06: removeImage drops selected image; rapid typing debounces draft save and clears on success")
    func removeImageAndDebouncedDraftPersistence() async throws {
        let tempDir = try TestTempDirectory(prefix: "panel-ui-06")
        defer { tempDir.cleanup() }

        let retryStore = RetryQueueStore(directoryURL: tempDir.url)
        let dateProvider = FixedDateProvider()
        let dests = makeDestinations()

        let img1URL = tempDir.fileURL(named: "img1.png")
        let img2URL = tempDir.fileURL(named: "img2.png")
        try Data("1".utf8).write(to: img1URL)
        try Data("2".utf8).write(to: img2URL)

        let img1 = AttachmentImage(localURL: img1URL, mimeType: "image/png", createdAt: dateProvider.now)
        let img2 = AttachmentImage(localURL: img2URL, mimeType: "image/png", createdAt: dateProvider.now)

        let state = CapturePanelState(
            destinations: [dests.markdown],
            retryQueueStore: retryStore,
            dateProvider: dateProvider,
            draftDebounceDuration: .milliseconds(30)
        )

        #expect(state.addImage(img1) == true)
        #expect(state.addImage(img2) == true)
        #expect(state.images.count == 2)

        state.removeImage(id: img2.id)
        #expect(state.images == [img1])

        // Rapid consecutive text edits should coalesce via debounce to only persist the latest text
        state.text = "第一版"
        dateProvider.advance(by: 0.01)
        state.text = "第二版"
        dateProvider.advance(by: 0.01)
        state.text = "最终防抖版本 #QuickRoute"

        // Wait past debounce window
        try await Task.sleep(for: .milliseconds(80))

        let savedDraft = try #require(try await retryStore.loadDraft())
        #expect(savedDraft.text == "最终防抖版本 #QuickRoute")
        #expect(savedDraft.images == [img1])

        // Verify xTextCount helper
        #expect(state.xTextCount.weightedLength == XTextCounter.count("最终防抖版本 #QuickRoute").weightedLength)

        // Successful publish immediately clears draft_recovery.json
        state.toggleDestination(atIndex: 0)
        state.beginSubmitting()
        await state.applyPublishResults([
            dests.markdown.id: .success(
                PublishReceipt(destinationID: dests.markdown.id, status: .published(remoteURL: nil))
            )
        ])

        #expect(try await retryStore.loadDraft() == nil)
    }

    @Test("Click outside closes empty panel, preserves non-empty panel, and restoreDraft filters missing images")
    func clickOutsideAndRestoreDraftContracts() async throws {
        let tempDir = try TestTempDirectory(prefix: "panel-restore")
        defer { tempDir.cleanup() }

        let retryStore = RetryQueueStore(directoryURL: tempDir.url)
        let validURL = tempDir.fileURL(named: "existing.png")
        let missingURL = tempDir.fileURL(named: "missing.png")
        try Data("ok".utf8).write(to: validURL)

        try await retryStore.saveDraft(
            DraftRecoverySnapshot(
                text: "恢复正文",
                images: [
                    AttachmentImage(localURL: validURL, mimeType: "image/png"),
                    AttachmentImage(localURL: missingURL, mimeType: "image/png")
                ]
            )
        )

        let dests = makeDestinations()
        let state = CapturePanelState(
            destinations: [dests.markdown, dests.flomo],
            retryQueueStore: retryStore
        )

        // Empty panel closes on click outside
        state.handleClickOutside()
        #expect(state.isClosed == true)

        state.beginNewSession()
        await state.restoreDraft()
        #expect(state.text == "恢复正文")
        #expect(state.images.count == 1)
        #expect(state.images.first?.localURL == validURL)

        // Non-empty panel ignores click outside
        state.handleClickOutside()
        #expect(state.isClosed == false)

        // Degraded destination notice includes flomo when selected with images and media host unconfigured
        state.toggleDestination(id: dests.flomo.id)
        #expect(state.imageDegradedDestinationNames == ["flomo"])

        // Stash to queue clears draft recovery and closes
        await state.stashToQueueAndClose()
        #expect(state.isClosed == true)
        #expect(state.hasContent == false)
        #expect(try await retryStore.loadDraft() == nil)
    }

    // MARK: - TC-UI-08: Unified image degradation destination notice

    @Test("TC-UI-08: Collects degraded destination names only when images exist and global media host is unconfigured")
    func unifiedImageDegradationDestinationNames() {
        let markdown = DestinationConfig(
            kind: .markdown,
            name: "Markdown",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 0,
            settings: .markdown(MarkdownDestinationSettings(rootDirectoryPath: "/tmp/quickroute-vault"))
        )
        let flomo = DestinationConfig(
            kind: .flomo,
            name: "flomo",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 1,
            settings: .flomo(FlomoDestinationSettings())
        )
        let xBuffer = DestinationConfig(
            kind: .x,
            name: "X (Buffer)",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 2,
            settings: .x(XDestinationSettings(mode: .bufferAPI, bufferChannelID: "ch_1"))
        )
        let xIntent = DestinationConfig(
            kind: .x,
            name: "X (Intent)",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 3,
            settings: .x(XDestinationSettings(mode: .webIntent))
        )
        let jike = DestinationConfig(
            kind: .jike,
            name: "即刻",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 4,
            settings: .jike(JikeDestinationSettings())
        )
        let webhookNoMediaStep = DestinationConfig(
            kind: .customWebhook,
            name: "个人站",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 5,
            settings: .customWebhook(
                CustomWebhookSettings(
                    endpointURL: "https://api.example.com/v1/notes",
                    mediaUploadStep: CustomWebhookSettings.MediaUploadStep(isEnabled: false)
                )
            )
        )
        let webhookWithTwoStep = DestinationConfig(
            kind: .customWebhook,
            name: "Memos",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 6,
            settings: .customWebhook(
                CustomWebhookSettings(
                    endpointURL: "https://api.example.com/v1/memos",
                    mediaUploadStep: CustomWebhookSettings.MediaUploadStep(
                        isEnabled: true,
                        endpointURL: "https://api.example.com/v1/upload"
                    )
                )
            )
        )

        let allDestinations = [
            markdown, flomo, xBuffer, xIntent, jike, webhookNoMediaStep, webhookWithTwoStep
        ]
        let state = CapturePanelState(
            destinations: allDestinations,
            settings: AppSettings(rememberPrivateSelection: false, resetPublicSelectionOnOpen: false),
            isMediaHostConfigured: false
        )

        // Select all destinations
        for dest in allDestinations {
            state.toggleDestination(id: dest.id)
        }

        // 1. No images -> no degradation notice
        #expect(state.imageDegradedDestinationNames.isEmpty)

        // 2. Add image -> only flomo, X (Buffer), and webhook without two-step upload appear in sortOrder
        let image = AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-degrade.png"), mimeType: "image/png")
        #expect(state.addImage(image) == true)
        #expect(state.imageDegradedDestinationNames == ["flomo", "X (Buffer)", "个人站"])

        // 3. Deselect X (Buffer) -> removed from notice
        state.toggleDestination(id: xBuffer.id)
        #expect(state.imageDegradedDestinationNames == ["flomo", "个人站"])

        // 4. Mark global media host as configured -> clears notice immediately
        state.setMediaHostConfigured(true)
        #expect(state.imageDegradedDestinationNames.isEmpty)

        // 5. Disable global media host again -> notice returns
        state.setMediaHostConfigured(false)
        #expect(state.imageDegradedDestinationNames == ["flomo", "个人站"])

        // 6. Remove image -> notice clears
        state.removeImage(id: image.id)
        #expect(state.imageDegradedDestinationNames.isEmpty)
    }

    // MARK: - TC-UI-09: Image reordering & boundary protection

    @Test("TC-UI-09: Reorders images with moveImage/reorderImage, guards boundaries/submitting, and persists debounced draft")
    func imageReorderingAndPersistence() async throws {
        let tempDir = try TestTempDirectory(prefix: "panel-ui-09")
        defer { tempDir.cleanup() }

        let retryStore = RetryQueueStore(directoryURL: tempDir.url)
        let dests = makeDestinations()
        let state = CapturePanelState(
            destinations: [dests.markdown],
            retryQueueStore: retryStore,
            draftDebounceDuration: .milliseconds(20)
        )

        let images = try (1...5).map { index in
            let url = tempDir.fileURL(named: "reorder-\(index).png")
            try Data("reorder-\(index)".utf8).write(to: url)
            return AttachmentImage(localURL: url, mimeType: "image/png")
        }
        state.addImages(images)
        #expect(state.images == images)

        // 1. Move forward: index 0 -> index 3
        #expect(state.moveImage(id: images[0].id, toIndex: 3) == true)
        #expect(state.images.map(\.id) == [
            images[1].id, images[2].id, images[3].id, images[0].id, images[4].id
        ])

        // 2. Reorder backward via draggingID / targetID: move images[4] to images[1]'s slot (index 0)
        #expect(state.reorderImage(draggingID: images[4].id, targetID: images[1].id) == true)
        #expect(state.images.map(\.id) == [
            images[4].id, images[1].id, images[2].id, images[3].id, images[0].id
        ])

        // 3. Invalid inputs & no-ops return false and preserve order
        let expectedOrder = state.images.map(\.id)
        #expect(state.reorderImage(draggingID: images[4].id, targetID: images[4].id) == false)
        #expect(state.reorderImage(draggingID: UUID(), targetID: images[1].id) == false)
        #expect(state.reorderImage(draggingID: images[4].id, targetID: UUID()) == false)
        #expect(state.moveImage(id: images[4].id, toIndex: 0) == false)
        #expect(state.moveImage(id: images[4].id, toIndex: -1) == false)
        #expect(state.moveImage(id: images[4].id, toIndex: 5) == false)
        #expect(state.moveImage(id: UUID(), toIndex: 1) == false)
        #expect(state.images.map(\.id) == expectedOrder)

        // 4. Debounced draft persistence captures reordered sequence
        try await Task.sleep(for: .milliseconds(60))
        let restored = CapturePanelState(retryQueueStore: retryStore)
        await restored.restoreDraft()
        #expect(restored.images.map(\.id) == expectedOrder)

        // 5. Reordering is blocked while submitting
        state.toggleDestination(id: dests.markdown.id)
        state.beginSubmitting()
        #expect(state.phase == .submitting)
        #expect(state.reorderImage(draggingID: images[4].id, targetID: images[0].id) == false)
        #expect(state.moveImage(id: images[4].id, toIndex: 2) == false)
        #expect(state.images.map(\.id) == expectedOrder)
    }

    // MARK: - TC-UI-14: X over-limit auto-thread counter state

    @Test("TC-UI-14: Exposes long-post strategy guidance for API X modes and preserves over-limit warning for Web Intent")
    func xOverLimitAutoThreadCounterStates() async {
        let xBuffer = DestinationConfig(
            kind: .x,
            name: "X (Buffer)",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 0,
            settings: .x(XDestinationSettings(mode: .bufferAPI, bufferChannelID: "ch_1", longPostStrategy: .autoSplitThread))
        )
        let xFallback = DestinationConfig(
            kind: .x,
            name: "X (Typefully Fallback)",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 1,
            settings: .x(
                XDestinationSettings(
                    mode: .typefullyAPI,
                    typefullySocialSetID: "set_1",
                    longPostStrategy: .singlePostWithThreadFallback
                )
            )
        )
        let xPremiumOnly = DestinationConfig(
            kind: .x,
            name: "X (OAuth Premium)",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 2,
            settings: .x(
                XDestinationSettings(
                    clientID: "cid",
                    mode: .oauth2PKCE,
                    longPostStrategy: .singlePostOnly
                )
            )
        )
        let xIntent = DestinationConfig(
            kind: .x,
            name: "X (Intent)",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 3,
            settings: .x(XDestinationSettings(mode: .webIntent))
        )

        let state = CapturePanelState(
            destinations: [xBuffer, xFallback, xPremiumOnly, xIntent],
            settings: AppSettings(rememberPrivateSelection: false, resetPublicSelectionOnOpen: false)
        )

        // Within limit -> .withinLimit
        state.toggleDestination(id: xBuffer.id)
        state.text = "短推文测试"
        #expect(state.xThreadCounterState == .withinLimit)
        #expect(state.xThreadSegmentCount == 1)

        // Over limit (>280) with Buffer autoSplitThread only -> .autoThread(segmentCount >= 2)
        state.text = String(repeating: "今天来聊聊多出口路由与自动分片设计。", count: 16)
        #expect(state.xTextCount.isOverLimit == true)
        let expectedCount = state.xThreadSegments.count
        #expect(expectedCount >= 2)
        #expect(state.xThreadCounterState == .autoThread(segmentCount: expectedCount))

        // Mixed Buffer autoSplitThread + Web Intent -> .mixedOverLimit
        state.toggleDestination(id: xIntent.id)
        #expect(state.xThreadCounterState == .mixedOverLimit(segmentCount: expectedCount))

        // Web Intent only -> .unsupportedOverLimit
        state.toggleDestination(id: xBuffer.id)
        #expect(state.xThreadCounterState == .unsupportedOverLimit)

        // singlePostWithThreadFallback only -> .singlePostWithFallback
        state.toggleDestination(id: xIntent.id)
        state.toggleDestination(id: xFallback.id)
        #expect(state.xThreadCounterState == .singlePostWithFallback(segmentCount: expectedCount))

        // singlePostWithThreadFallback + Web Intent -> .mixedStrategiesOverLimit(includesWebIntent: true)
        state.toggleDestination(id: xIntent.id)
        #expect(state.xThreadCounterState == .mixedStrategiesOverLimit(segmentCount: expectedCount, includesWebIntent: true))

        // singlePostOnly only -> .singlePostOnly
        state.toggleDestination(id: xIntent.id)
        state.toggleDestination(id: xFallback.id)
        state.toggleDestination(id: xPremiumOnly.id)
        #expect(state.xThreadCounterState == .singlePostOnly)

        // singlePostOnly + autoSplitThread -> .mixedStrategiesOverLimit(includesWebIntent: false)
        state.toggleDestination(id: xBuffer.id)
        #expect(state.xThreadCounterState == .mixedStrategiesOverLimit(segmentCount: expectedCount, includesWebIntent: false))

        // Receipt detail from thread publish propagates cleanly to summary
        state.beginSubmitting()
        await state.applyPublishResults([
            xIntent.id: .success(
                PublishReceipt(
                    destinationID: xIntent.id,
                    status: .published(remoteURL: nil),
                    detail: "已自动拆分为 \(expectedCount) 条 Thread 发布"
                )
            )
        ])
        if case let .allSucceeded(summary) = state.phase {
            #expect(summary.contains("\(expectedCount) 条 Thread"))
        } else {
            Issue.record("Expected .allSucceeded phase")
        }
    }

    // MARK: - TC-UI-15: Jike topic selection lifecycle & .handedOff summary accuracy

    @Test("TC-UI-15: Manages Jike topic selection lifecycle, suggestion state, and distinguishes .handedOff from published summaries")
    func jikeTopicLifecycleAndHandedOffSummary() async {
        let markdown = DestinationConfig(
            kind: .markdown,
            name: "Markdown",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 0,
            settings: .markdown(MarkdownDestinationSettings(rootDirectoryPath: "/tmp/quickroute-vault"))
        )
        let jikeDirect = DestinationConfig(
            kind: .jike,
            name: "即刻",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 1,
            settings: .jike(JikeDestinationSettings(
                mode: .webSessionDirect,
                defaultTopicID: "topic-default",
                defaultTopicName: "默认圈子"
            ))
        )

        let state = CapturePanelState(
            destinations: [markdown, jikeDirect],
            settings: AppSettings(rememberPrivateSelection: false, resetPublicSelectionOnOpen: false)
        )

        // 1) Initial session picks up defaultTopicID
        #expect(state.selectedJikeTopicID == "topic-default")
        #expect(state.isDirectJikeSelected == false)
        #expect(state.payload.jikeTopicID == nil)

        // Selecting direct Jike activates topic exposure in payload
        state.toggleDestination(id: jikeDirect.id)
        #expect(state.isDirectJikeSelected == true)
        #expect(state.payload.jikeTopicID == "topic-default")
        #expect(state.displayedJikeTopics.map(\.id) == ["topic-default"])

        // 2) Suggestions & loading state + deduplication with default topic
        state.setJikeTopicsLoading(true)
        #expect(state.isLoadingJikeTopics == true)
        state.updateJikeSuggestedTopics([
            JikeTopicOption(id: "topic-default", content: "默认圈子"),
            JikeTopicOption(id: "topic-swift", content: "Swift 开发")
        ])
        #expect(state.isLoadingJikeTopics == false)
        #expect(state.displayedJikeTopics.map(\.id) == ["topic-default", "topic-swift"])

        // User picks suggested topic or clears to nil ("不选圈子")
        state.selectJikeTopic(id: "topic-swift")
        #expect(state.payload.jikeTopicID == "topic-swift")
        state.selectJikeTopic(id: nil)
        #expect(state.payload.jikeTopicID == nil)
        state.selectJikeTopic(id: "topic-swift")

        // 3) Partial failure preserves selected topic for retry
        state.text = "带圈子的即刻动态"
        state.toggleDestination(id: markdown.id)
        state.beginSubmitting()
        await state.applyPublishResults([
            markdown.id: .success(PublishReceipt(destinationID: markdown.id, status: .published(remoteURL: nil))),
            jikeDirect.id: .failure(.networkTimeout)
        ])
        #expect(state.phase == .partialFailure(failedCount: 1))
        #expect(state.selectedJikeTopicID == "topic-swift")
        #expect(state.payload.jikeTopicID == "topic-swift")

        // All succeeded resets selected topic back to default and clears suggestions
        state.beginSubmitting()
        await state.applyPublishResults([
            jikeDirect.id: .success(
                PublishReceipt(
                    destinationID: jikeDirect.id,
                    status: .published(remoteURL: URL(string: "https://web.okjike.com/originalPost/post-1"))
                )
            )
        ])
        if case let .allSucceeded(summary) = state.phase {
            #expect(summary.contains("已发送："))
            #expect(summary.contains("即刻"))
        } else {
            Issue.record("Expected .allSucceeded phase")
        }
        #expect(state.selectedJikeTopicID == "topic-default")
        #expect(state.jikeSuggestedTopics.isEmpty)

        // Discard also resets topic selection and suggestions
        state.beginNewSession()
        state.text = "草稿"
        state.selectJikeTopic(id: "topic-other")
        state.updateJikeSuggestedTopics([JikeTopicOption(id: "topic-other", content: "其他圈子")])
        await state.confirmDiscard()
        #expect(state.selectedJikeTopicID == "topic-default")
        #expect(state.jikeSuggestedTopics.isEmpty)

        // 4) .handedOff summary must NOT report "已发送"
        let jikeClipboard = DestinationConfig(
            id: jikeDirect.id,
            kind: .jike,
            name: "即刻",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 1,
            settings: .jike(JikeDestinationSettings(mode: .clipboardHandoff))
        )
        state.beginNewSession(destinations: [markdown, jikeClipboard])
        #expect(state.selectedJikeTopicID == nil)
        #expect(state.isDirectJikeSelected == false)

        // Pure .handedOff
        state.text = "半自动文案"
        state.toggleDestination(id: jikeClipboard.id)
        state.beginSubmitting()
        await state.applyPublishResults([
            jikeClipboard.id: .success(
                PublishReceipt(
                    destinationID: jikeClipboard.id,
                    status: .handedOff(message: "文案已复制，已打开即刻网页版")
                )
            )
        ])
        if case let .allSucceeded(summary) = state.phase {
            #expect(!summary.contains("已发送"))
            #expect(summary.contains("即刻"))
            #expect(summary.contains("文案已复制"))
        } else {
            Issue.record("Expected .allSucceeded phase for handedOff")
        }

        // Mixed .published + .handedOff
        state.beginNewSession(destinations: [markdown, jikeClipboard])
        state.text = "混合发送"
        state.toggleDestination(id: markdown.id)
        state.toggleDestination(id: jikeClipboard.id)
        state.beginSubmitting()
        await state.applyPublishResults([
            markdown.id: .success(PublishReceipt(destinationID: markdown.id, status: .published(remoteURL: nil))),
            jikeClipboard.id: .success(
                PublishReceipt(
                    destinationID: jikeClipboard.id,
                    status: .handedOff(message: "文案已复制，已打开即刻网页版")
                )
            )
        ])
        if case let .allSucceeded(summary) = state.phase {
            #expect(summary.contains("已发送：Markdown"))
            #expect(summary.contains("已移交：即刻"))
        } else {
            Issue.record("Expected .allSucceeded phase for mixed summary")
        }
    }

    // MARK: - TC-UI-16: Jike topic suggestion gating, late-response discard, & reset

    @MainActor
    private final class MockJikeTopicSuggestionRecorder {
        var requestedContents: [String] = []
        var nextResult: Result<[JikeTopicOption], Error> = .success([])
        private var pendingContinuation: CheckedContinuation<[JikeTopicOption], Error>?
        var suspendNextFetch = false

        func fetch(destination: DestinationConfig, content: String, limit: Int) async throws -> [JikeTopicOption] {
            requestedContents.append(content)
            if suspendNextFetch {
                suspendNextFetch = false
                return try await withCheckedThrowingContinuation { continuation in
                    pendingContinuation = continuation
                }
            }
            return try nextResult.get()
        }

        var hasPendingFetch: Bool {
            pendingContinuation != nil
        }

        func resumePending(with result: Result<[JikeTopicOption], Error>) {
            guard let continuation = pendingContinuation else { return }
            pendingContinuation = nil
            continuation.resume(with: result)
        }
    }

    @Test("TC-UI-16: Stops fetching topic suggestions once a topic is selected, preserves selection, and resumes when cleared")
    func jikeTopicSuggestionStopsOnSelectionAndResumesOnClear() async throws {
        let jikeDirect = DestinationConfig(
            kind: .jike,
            name: "即刻",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 0,
            settings: .jike(JikeDestinationSettings(mode: .webSessionDirect))
        )

        let state = CapturePanelState(
            destinations: [jikeDirect],
            settings: AppSettings(rememberPrivateSelection: false, resetPublicSelectionOnOpen: false)
        )
        let recorder = MockJikeTopicSuggestionRecorder()
        let coordinator = JikeTopicSuggestionCoordinator(
            panelState: state,
            immediateDelay: .milliseconds(5),
            debounceDelay: .milliseconds(25),
            fetcher: { destination, content, limit in
                try await recorder.fetch(destination: destination, content: content, limit: limit)
            }
        )

        // 1) Selecting direct Jike with no topic selected triggers initial suggestion fetch
        recorder.nextResult = .success([
            JikeTopicOption(id: "topic-swift", content: "Swift 开发"),
            JikeTopicOption(id: "topic-indie", content: "独立开发")
        ])
        state.toggleDestination(id: jikeDirect.id)
        #expect(state.shouldFetchJikeTopicSuggestions == true)
        coordinator.handleDestinationSelectionChanged()
        try await Task.sleep(for: .milliseconds(40))

        #expect(recorder.requestedContents == [""])
        #expect(state.displayedJikeTopics.map(\.id) == ["topic-swift", "topic-indie"])

        // 2) Typing while unselected triggers debounced fetch
        recorder.nextResult = .success([
            JikeTopicOption(id: "topic-swift", content: "Swift 开发"),
            JikeTopicOption(id: "topic-macos", content: "macOS 开发")
        ])
        state.text = "正在写 macOS 并发工具"
        coordinator.handleTextChanged()
        try await Task.sleep(for: .milliseconds(60))

        #expect(recorder.requestedContents == ["", "正在写 macOS 并发工具"])
        #expect(state.displayedJikeTopics.map(\.id) == ["topic-swift", "topic-macos"])

        // 3) User selects a topic -> further typing must NOT trigger suggestion fetches
        coordinator.selectTopic(id: "topic-swift")
        #expect(state.selectedJikeTopicID == "topic-swift")
        #expect(state.shouldFetchJikeTopicSuggestions == false)
        #expect(state.isLoadingJikeTopics == false)

        let countBeforeTyping = recorder.requestedContents.count
        state.text = "正在写 macOS 并发工具，补齐测试边界"
        coordinator.handleTextChanged()
        try await Task.sleep(for: .milliseconds(60))
        state.text = "再追加一段内容，不应继续请求推荐圈子"
        coordinator.handleTextChanged()
        try await Task.sleep(for: .milliseconds(60))

        #expect(recorder.requestedContents.count == countBeforeTyping)
        #expect(state.selectedJikeTopicID == "topic-swift")
        #expect(state.payload.jikeTopicID == "topic-swift")
        #expect(state.displayedJikeTopics.contains(where: { $0.id == "topic-swift" && $0.displayName == "Swift 开发" }))

        // Even if suggested cache is cleared, selected topic option stays displayed with its name
        state.clearJikeSuggestedTopics()
        #expect(state.displayedJikeTopics.map(\.id) == ["topic-swift"])
        #expect(state.displayedJikeTopics.first?.displayName == "Swift 开发")

        // 4) Clearing back to nil ("不选圈子") immediately resumes suggestion fetching & subsequent typing
        recorder.nextResult = .success([
            JikeTopicOption(id: "topic-tools", content: "效率工具")
        ])
        coordinator.selectTopic(id: nil)
        #expect(state.selectedJikeTopicID == nil)
        #expect(state.shouldFetchJikeTopicSuggestions == true)
        try await Task.sleep(for: .milliseconds(40))

        #expect(recorder.requestedContents.count == countBeforeTyping + 1)
        #expect(recorder.requestedContents.last == "再追加一段内容，不应继续请求推荐圈子")
        #expect(state.displayedJikeTopics.map(\.id) == ["topic-tools"])

        recorder.nextResult = .success([
            JikeTopicOption(id: "topic-app", content: "桌面应用")
        ])
        state.text = "清除圈子后继续输入新内容"
        coordinator.handleTextChanged()
        try await Task.sleep(for: .milliseconds(60))

        #expect(recorder.requestedContents.last == "清除圈子后继续输入新内容")
        #expect(state.displayedJikeTopics.map(\.id) == ["topic-app"])
    }

    @Test("TC-UI-16: Cancels pending debounce and discards late in-flight responses or errors when topic is selected")
    func jikeTopicSuggestionDiscardsLateInFlightResponses() async throws {
        let jikeDirect = DestinationConfig(
            kind: .jike,
            name: "即刻",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 0,
            settings: .jike(JikeDestinationSettings(mode: .webSessionDirect))
        )

        let state = CapturePanelState(
            destinations: [jikeDirect],
            settings: AppSettings(rememberPrivateSelection: false, resetPublicSelectionOnOpen: false)
        )
        state.toggleDestination(id: jikeDirect.id)
        state.updateJikeSuggestedTopics([
            JikeTopicOption(id: "topic-picked", content: "已选圈子")
        ])

        let recorder = MockJikeTopicSuggestionRecorder()
        let coordinator = JikeTopicSuggestionCoordinator(
            panelState: state,
            immediateDelay: .milliseconds(5),
            debounceDelay: .milliseconds(40),
            fetcher: { destination, content, limit in
                try await recorder.fetch(destination: destination, content: content, limit: limit)
            }
        )

        // 1) Pending debounce task cancelled before firing when user selects a topic
        state.text = "防抖尚未触发就被选圈子"
        coordinator.handleTextChanged()
        coordinator.selectTopic(id: "topic-picked")
        try await Task.sleep(for: .milliseconds(80))

        #expect(recorder.requestedContents.isEmpty)
        #expect(state.selectedJikeTopicID == "topic-picked")

        // 2) Clear selection to allow an in-flight request, then pick topic before it finishes
        recorder.suspendNextFetch = true
        coordinator.selectTopic(id: nil)
        try await Task.sleep(for: .milliseconds(30))

        #expect(recorder.hasPendingFetch == true)
        #expect(state.isLoadingJikeTopics == true)

        coordinator.selectTopic(id: "topic-picked")
        #expect(state.selectedJikeTopicID == "topic-picked")
        #expect(state.isLoadingJikeTopics == false)

        // Late response arrives after user selected a topic -> must be discarded
        recorder.resumePending(with: .success([
            JikeTopicOption(id: "topic-late", content: "迟到推荐圈子")
        ]))
        try await Task.sleep(for: .milliseconds(30))

        #expect(state.selectedJikeTopicID == "topic-picked")
        #expect(state.jikeSuggestedTopics.map(\.id) == ["topic-picked"])
        #expect(!state.jikeSuggestedTopics.contains(where: { $0.id == "topic-late" }))
        #expect(state.isLoadingJikeTopics == false)

        // 3) Late in-flight failure after direct state.selectJikeTopic(...) must also be discarded
        state.selectJikeTopic(id: nil)
        recorder.suspendNextFetch = true
        state.text = "测试在途错误丢弃"
        coordinator.handleTextChanged()
        try await Task.sleep(for: .milliseconds(70))

        #expect(recorder.hasPendingFetch == true)
        state.selectJikeTopic(id: "topic-picked")
        recorder.resumePending(with: .failure(AdapterError.networkTimeout))
        try await Task.sleep(for: .milliseconds(30))

        #expect(state.selectedJikeTopicID == "topic-picked")
        #expect(state.jikeTopicsError == nil)
        #expect(state.isLoadingJikeTopics == false)
    }

    @Test("TC-UI-16: Respects preset defaultTopicID, draft switching, discard, and panel close resets")
    func jikeTopicSuggestionDefaultTopicDraftAndResetBoundaries() async throws {
        let tempDir = try TestTempDirectory(prefix: "panel-ui-16-reset")
        defer { tempDir.cleanup() }

        let retryStore = RetryQueueStore(directoryURL: tempDir.url)
        let jikeWithDefault = DestinationConfig(
            kind: .jike,
            name: "即刻",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 0,
            settings: .jike(JikeDestinationSettings(
                mode: .webSessionDirect,
                defaultTopicID: "topic-default",
                defaultTopicName: "默认圈子"
            ))
        )

        let state = CapturePanelState(
            destinations: [jikeWithDefault],
            settings: AppSettings(rememberPrivateSelection: false, resetPublicSelectionOnOpen: false),
            retryQueueStore: retryStore,
            draftDebounceDuration: .milliseconds(20)
        )
        state.toggleDestination(id: jikeWithDefault.id)

        let recorder = MockJikeTopicSuggestionRecorder()
        let coordinator = JikeTopicSuggestionCoordinator(
            panelState: state,
            immediateDelay: .milliseconds(5),
            debounceDelay: .milliseconds(25),
            fetcher: { destination, content, limit in
                try await recorder.fetch(destination: destination, content: content, limit: limit)
            }
        )

        // 1) Preset defaultTopicID means a topic is already selected -> no auto-fetch on open or typing
        #expect(state.selectedJikeTopicID == "topic-default")
        #expect(state.shouldFetchJikeTopicSuggestions == false)
        coordinator.handlePanelPresented()
        state.text = "有默认圈子时的输入"
        coordinator.handleTextChanged()
        try await Task.sleep(for: .milliseconds(60))
        #expect(recorder.requestedContents.isEmpty)
        #expect(state.selectedJikeTopicID == "topic-default")

        // 2) Draft restore with jikeTopicID preserves selected topic & keeps it visible in displayedJikeTopics
        let jikeNoDefault = DestinationConfig(
            id: jikeWithDefault.id,
            kind: .jike,
            name: "即刻",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 0,
            settings: .jike(JikeDestinationSettings(mode: .webSessionDirect))
        )
        state.beginNewSession(destinations: [jikeNoDefault])
        if !state.isDestinationSelected(jikeNoDefault.id) {
            state.toggleDestination(id: jikeNoDefault.id)
        }
        #expect(state.isDirectJikeSelected == true)

        try await retryStore.saveDraft(
            DraftRecoverySnapshot(text: "带圈子草稿", jikeTopicID: "topic-restored")
        )
        await state.restoreDraft()
        #expect(state.selectedJikeTopicID == "topic-restored")
        #expect(state.displayedJikeTopics.map(\.id) == ["topic-restored"])
        #expect(state.shouldFetchJikeTopicSuggestions == false)

        coordinator.handlePanelPresented()
        state.text = "带圈子草稿继续编辑"
        coordinator.handleTextChanged()
        try await Task.sleep(for: .milliseconds(60))
        #expect(recorder.requestedContents.isEmpty)

        // 3) Switching to a draft without jikeTopicID resets topic & suggestion cache cleanly
        try await retryStore.saveDraft(
            DraftRecoverySnapshot(text: "无圈子新草稿", jikeTopicID: nil)
        )
        await state.restoreDraft()
        #expect(state.selectedJikeTopicID == nil)
        #expect(state.jikeSuggestedTopics.isEmpty)
        #expect(state.shouldFetchJikeTopicSuggestions == true)

        // 4) confirmDiscard sets isClosed = true and clears text; text change in closed state must NOT trigger fetch
        recorder.nextResult = .success([JikeTopicOption(id: "topic-fresh", content: "新鲜事")])
        await state.confirmDiscard()
        #expect(state.isClosed == true)
        #expect(state.shouldFetchJikeTopicSuggestions == false)
        coordinator.handleTextChanged()
        try await Task.sleep(for: .milliseconds(60))
        #expect(recorder.requestedContents.isEmpty)
    }
}
