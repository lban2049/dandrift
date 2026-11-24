import Foundation
import QuickRouteCore
import Testing

@Suite("TempMediaStore Lifecycle Tests")
struct TempMediaStoreTests {
    // MARK: - TC-STORE-01: Temporary image write & cleanup toggle

    @Test("TC-STORE-01: Writes temp images and respects cleanupTempMediaOnSuccess toggle")
    func writeAndConditionalCleanup() async throws {
        let tempDir = try TestTempDirectory(prefix: "temp-media-01")
        defer { tempDir.cleanup() }

        let tmpMediaDir = try tempDir.subdirectory("tmp-media")
        let retryMediaDir = try tempDir.subdirectory("retry-media")
        let store = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)

        let imageA = try await store.saveTemporaryImage(data: Data("png-a".utf8), fileExtension: "png")
        let imageB = try await store.saveTemporaryImage(data: Data("png-b".utf8), fileExtension: "png")

        #expect(FileManager.default.fileExists(atPath: imageA.path))
        #expect(FileManager.default.fileExists(atPath: imageB.path))
        #expect(imageA.deletingLastPathComponent().standardizedFileURL == tmpMediaDir.standardizedFileURL)
        #expect(imageB.deletingLastPathComponent().standardizedFileURL == tmpMediaDir.standardizedFileURL)

        // When cleanup is disabled, files are preserved
        try await store.cleanupTemporaryFiles(
            [imageA, imageB],
            referencedURLs: [],
            cleanupEnabled: false
        )
        #expect(FileManager.default.fileExists(atPath: imageA.path))
        #expect(FileManager.default.fileExists(atPath: imageB.path))

        // When cleanup is enabled and no retry references exist, both files are removed
        try await store.cleanupTemporaryFiles(
            [imageA, imageB],
            referencedURLs: [],
            cleanupEnabled: true
        )
        #expect(!FileManager.default.fileExists(atPath: imageA.path))
        #expect(!FileManager.default.fileExists(atPath: imageB.path))
    }

    // MARK: - TC-STORE-02: Migrate temp media to retry-media on failure

    @Test("TC-STORE-02: Moves failed media from tmp-media to retry-media and updates payload paths")
    func migrateTempMediaToRetryMedia() async throws {
        let tempDir = try TestTempDirectory(prefix: "temp-media-02")
        defer { tempDir.cleanup() }

        let tmpMediaDir = try tempDir.subdirectory("tmp-media")
        let retryMediaDir = try tempDir.subdirectory("retry-media")
        let store = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)

        let originalURL = try await store.saveTemporaryImage(
            data: Data("screenshot-bytes".utf8),
            fileExtension: "png",
            preferredFileName: "a.png"
        )
        #expect(FileManager.default.fileExists(atPath: originalURL.path))

        let payload = CapturePayload(
            text: "失败重试保护",
            images: [
                AttachmentImage(localURL: originalURL, mimeType: "image/png")
            ]
        )

        let migratedPayload = try await store.movePayloadImagesToRetryStorage(payload)
        let migratedURL = try #require(migratedPayload.images.first?.localURL)

        #expect(migratedURL.deletingLastPathComponent().standardizedFileURL == retryMediaDir.standardizedFileURL)
        #expect(!FileManager.default.fileExists(atPath: originalURL.path))
        #expect(FileManager.default.fileExists(atPath: migratedURL.path))
        #expect(try Data(contentsOf: migratedURL) == Data("screenshot-bytes".utf8))
    }

    // MARK: - TC-STORE-03: Reference-counted shared media cleanup

    @Test("TC-STORE-03: Keeps shared retry media until the final referencing retry item is removed")
    func sharedReferenceCountCleanup() async throws {
        let tempDir = try TestTempDirectory(prefix: "temp-media-03")
        defer { tempDir.cleanup() }

        let tmpMediaDir = try tempDir.subdirectory("tmp-media")
        let retryMediaDir = try tempDir.subdirectory("retry-media")
        let queueDir = try tempDir.subdirectory("queue")

        let mediaStore = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)
        let retryStore = RetryQueueStore(directoryURL: queueDir)

        let tempURL = try await mediaStore.saveTemporaryImage(
            data: Data("shared-image".utf8),
            fileExtension: "png",
            preferredFileName: "shared.png"
        )
        let mapping = try await mediaStore.moveToRetryStorage([tempURL])
        let retryURL = try #require(mapping[tempURL])
        #expect(FileManager.default.fileExists(atPath: retryURL.path))

        let attachment = AttachmentImage(localURL: retryURL, mimeType: "image/png")
        let item1 = PendingRetryItem(
            payload: CapturePayload(text: "item 1", images: [attachment]),
            failedDestinations: [
                FailedDestinationEntry(destinationID: UUID(), destinationName: "X", errorMessage: "429")
            ]
        )
        let item2 = PendingRetryItem(
            payload: CapturePayload(text: "item 2", images: [attachment]),
            failedDestinations: [
                FailedDestinationEntry(destinationID: UUID(), destinationName: "flomo", errorMessage: "500")
            ]
        )

        try await retryStore.enqueue(item1)
        try await retryStore.enqueue(item2)

        // Remove first item: image must stay because item2 still references it
        let removed1 = try await retryStore.remove(id: item1.id)
        let removedURLs1 = removed1?.payload.images.map(\.localURL) ?? []
        let remainingRefsAfterFirst = try await retryStore.referencedRetryMediaURLs()
        try await mediaStore.cleanupMediaFiles(removedURLs1, referencedURLs: remainingRefsAfterFirst)

        #expect(FileManager.default.fileExists(atPath: retryURL.path))

        // Remove second (last) item: image must now be deleted
        let removed2 = try await retryStore.remove(id: item2.id)
        let removedURLs2 = removed2?.payload.images.map(\.localURL) ?? []
        let remainingRefsAfterSecond = try await retryStore.referencedRetryMediaURLs()
        try await mediaStore.cleanupMediaFiles(removedURLs2, referencedURLs: remainingRefsAfterSecond)

        #expect(!FileManager.default.fileExists(atPath: retryURL.path))
    }
}
