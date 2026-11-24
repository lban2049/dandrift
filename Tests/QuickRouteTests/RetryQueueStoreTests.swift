import Foundation
import QuickRouteCore
import Testing

@Suite("RetryQueueStore and Draft Recovery Tests")
struct RetryQueueStoreTests {
    // MARK: - TC-STORE-04: Crash draft recovery & missing image filtering

    @Test("TC-STORE-04: Restores draft text and existing images while filtering missing image paths")
    func draftCrashRecoveryFiltersMissingImages() async throws {
        let tempDir = try TestTempDirectory(prefix: "retry-store-04")
        defer { tempDir.cleanup() }

        let storageDir = try tempDir.subdirectory("app-support")
        let mediaDir = try tempDir.subdirectory("media")

        let existingImageURL = mediaDir.appendingPathComponent("valid.png")
        try Data("valid-png".utf8).write(to: existingImageURL)
        let missingImageURL = mediaDir.appendingPathComponent("deleted.png")

        let now = Date(timeIntervalSince1970: 1_732_450_123)
        let validAttachment = AttachmentImage(localURL: existingImageURL, mimeType: "image/png", createdAt: now)
        let missingAttachment = AttachmentImage(localURL: missingImageURL, mimeType: "image/png", createdAt: now)

        let writerStore = RetryQueueStore(directoryURL: storageDir)
        try await writerStore.saveDraft(
            DraftRecoverySnapshot(
                text: "崩溃前的草稿 #Swift",
                images: [validAttachment, missingAttachment],
                updatedAt: now
            )
        )

        #expect(FileManager.default.fileExists(atPath: writerStore.draftRecoveryFileURL.path))

        // Simulate new instance after crash/restart
        let readerStore = RetryQueueStore(directoryURL: storageDir)
        let recovered = try #require(try await readerStore.loadDraft())

        #expect(recovered.text == "崩溃前的草稿 #Swift")
        #expect(recovered.images == [validAttachment])
        #expect(recovered.updatedAt == now)

        try await readerStore.clearDraft()
        #expect(!FileManager.default.fileExists(atPath: readerStore.draftRecoveryFileURL.path))
        #expect(try await readerStore.loadDraft() == nil)
    }

    // MARK: - PendingRetryItem Persistence CRUD

    @Test("Persists, updates, queries, and deletes PendingRetryItems across instances")
    func pendingRetryItemPersistenceCRUD() async throws {
        let tempDir = try TestTempDirectory(prefix: "retry-store-crud")
        defer { tempDir.cleanup() }

        let storageDir = try tempDir.subdirectory("app-support")
        let store1 = RetryQueueStore(directoryURL: storageDir)

        #expect(try await store1.loadRetryItems().isEmpty)

        let destA = UUID()
        let destB = UUID()
        let createdAt = Date(timeIntervalSince1970: 1_732_450_200)

        var item1 = PendingRetryItem(
            payload: CapturePayload(text: "First failed note", createdAt: createdAt),
            failedDestinations: [
                FailedDestinationEntry(
                    destinationID: destA,
                    destinationName: "X",
                    errorMessage: "401 Unauthorized",
                    failedAt: createdAt
                )
            ],
            createdAt: createdAt,
            retryCount: 0
        )
        let item2 = PendingRetryItem(
            payload: CapturePayload(text: "Second failed note", createdAt: createdAt),
            failedDestinations: [
                FailedDestinationEntry(
                    destinationID: destB,
                    destinationName: "flomo",
                    errorMessage: "Timeout",
                    failedAt: createdAt
                )
            ],
            createdAt: createdAt,
            retryCount: 0
        )

        try await store1.enqueue(item1)
        try await store1.enqueue(item2)

        // Update item1 retry count & remaining failed destinations
        item1.retryCount = 1
        try await store1.update(item1)

        // Reload via fresh store instance
        let store2 = RetryQueueStore(directoryURL: storageDir)
        let loaded = try await store2.loadRetryItems()
        #expect(loaded == [item1, item2])
        #expect(try await store2.item(id: item1.id) == item1)

        // Remove item1
        let removed = try await store2.remove(id: item1.id)
        #expect(removed == item1)
        #expect(try await store2.loadRetryItems() == [item2])

        // Clear all
        try await store2.clearRetryItems()
        #expect(try await store2.loadRetryItems().isEmpty)
    }
}
