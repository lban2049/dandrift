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

    // MARK: - TC-UI-03: Image limit (max 4) and path deduplication

    @Test("TC-UI-03: Caps attachments at 4 without truncation, shows limit notice, and deduplicates paths")
    func imageLimitAndPathDeduplication() {
        let state = CapturePanelState()
        let img1 = AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-1.png"), mimeType: "image/png")
        let img1Dup = AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-1.png"), mimeType: "image/png")
        let img2 = AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-2.png"), mimeType: "image/png")
        let img3 = AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-3.png"), mimeType: "image/png")
        let img4 = AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-4.png"), mimeType: "image/png")
        let img5 = AttachmentImage(localURL: URL(fileURLWithPath: "/tmp/quickroute-5.png"), mimeType: "image/png")

        #expect(state.addImage(img1) == true)
        // Duplicate path should be ignored without bumping count or showing limit error
        #expect(state.addImage(img1Dup) == false)
        #expect(state.images.count == 1)
        #expect(state.imageLimitNotice == nil)

        #expect(state.addImage(img2) == true)
        #expect(state.addImage(img3) == true)
        #expect(state.addImage(img4) == true)
        #expect(state.images == [img1, img2, img3, img4])
        #expect(state.imageLimitNotice == nil)

        // 5th image triggers limit notice and preserves first 4 images intact
        #expect(state.addImage(img5) == false)
        #expect(state.images == [img1, img2, img3, img4])
        #expect(state.imageLimitNotice != nil)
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

    // MARK: - TC-UI-06: removeLastImage & debounced draft persistence + cleanup on publish

    @Test("TC-UI-06: removeLastImage drops second image; rapid typing debounces draft save and clears on success")
    func removeLastImageAndDebouncedDraftPersistence() async throws {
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

        let removed = state.removeLastImage()
        #expect(removed == img2)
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
}
