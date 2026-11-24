import AppKit
import Foundation
import QuickRouteCapture
import QuickRouteCore
import Testing

@Suite("ScreenshotService Isolated Tests")
struct ScreenshotServiceTests {
    // MARK: - Helpers

    private final class MockProcessRunner: ProcessRunning, @unchecked Sendable {
        struct Invocation: Sendable {
            let executableURL: URL
            let arguments: [String]
        }

        private let lock = NSLock()
        private var recordedInvocations: [Invocation] = []
        private let handler: @Sendable (URL, [String]) async throws -> ProcessExecutionResult

        init(handler: @escaping @Sendable (URL, [String]) async throws -> ProcessExecutionResult) {
            self.handler = handler
        }

        var invocations: [Invocation] {
            lock.withLock { recordedInvocations }
        }

        func run(executableURL: URL, arguments: [String]) async throws -> ProcessExecutionResult {
            lock.withLock {
                recordedInvocations.append(Invocation(executableURL: executableURL, arguments: arguments))
            }
            return try await handler(executableURL, arguments)
        }
    }

    private static func makeSamplePNGData() throws -> Data {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 2,
            pixelsHigh: 2,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw AdapterError.encodingError(reason: "Failed to create test bitmap")
        }
        rep.setColor(NSColor(deviceRed: 0.1, green: 0.4, blue: 0.9, alpha: 1.0), atX: 0, y: 0)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw AdapterError.encodingError(reason: "Failed to encode test PNG")
        }
        return pngData
    }

    private static func directoryContents(at directory: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return []
        }
        return try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
    }

    // MARK: - Tests

    @Test("Successful interactive capture returns .captured(AttachmentImage) inside TempMediaStore tmp directory")
    func successfulInteractiveCapture() async throws {
        let tempDir = try TestTempDirectory(prefix: "screenshot-success")
        defer { tempDir.cleanup() }

        let tmpMediaDir = tempDir.url.appendingPathComponent("tmp-media", isDirectory: true)
        let retryMediaDir = tempDir.url.appendingPathComponent("retry-media", isDirectory: true)
        let mediaStore = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)
        let fixedDate = Date(timeIntervalSince1970: 1_732_500_000)
        let dateProvider = FixedDateProvider(now: fixedDate)
        let samplePNG = try Self.makeSamplePNGData()

        let mockRunner = MockProcessRunner { executableURL, arguments in
            #expect(executableURL.path == "/usr/sbin/screencapture")
            #expect(arguments.count == 2)
            #expect(arguments.first == "-i")

            let targetPath = try #require(arguments.last)
            let targetURL = URL(fileURLWithPath: targetPath)
            try samplePNG.write(to: targetURL, options: .atomic)
            return ProcessExecutionResult(terminationStatus: 0, standardError: "")
        }

        let service = ScreenshotService(
            tempMediaStore: mediaStore,
            processRunner: mockRunner,
            dateProvider: dateProvider
        )

        let result = try await service.captureInteractive()

        #expect(mockRunner.invocations.count == 1)
        guard case let .captured(attachment) = result else {
            Issue.record("Expected .captured result, got \(result)")
            return
        }

        #expect(attachment.mimeType == "image/png")
        #expect(attachment.createdAt == fixedDate)
        #expect(attachment.localURL.pathExtension == "png")
        #expect(
            attachment.localURL.deletingLastPathComponent().standardizedFileURL
                == tmpMediaDir.standardizedFileURL
        )
        #expect(FileManager.default.fileExists(atPath: attachment.localURL.path))
        #expect(try Data(contentsOf: attachment.localURL) == samplePNG)
    }

    @Test("Cancelling via Esc with no output file returns .cancelled and leaves no files")
    func cancelledCaptureWithoutOutputFile() async throws {
        for status in [Int32(0), Int32(1)] {
            let tempDir = try TestTempDirectory(prefix: "screenshot-cancel-nofile")
            defer { tempDir.cleanup() }

            let tmpMediaDir = try tempDir.subdirectory("tmp-media")
            let retryMediaDir = try tempDir.subdirectory("retry-media")
            let mediaStore = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)

            let mockRunner = MockProcessRunner { _, _ in
                ProcessExecutionResult(terminationStatus: status, standardError: "")
            }

            let service = ScreenshotService(
                tempMediaStore: mediaStore,
                processRunner: mockRunner,
                dateProvider: FixedDateProvider()
            )

            let result = try await service.captureInteractive()
            #expect(result == .cancelled)
            #expect(try Self.directoryContents(at: tmpMediaDir).isEmpty)
        }
    }

    @Test("Cancelling via Esc when 0-byte file exists returns .cancelled and deletes empty file")
    func cancelledCaptureDeletesZeroByteFile() async throws {
        for status in [Int32(0), Int32(1)] {
            let tempDir = try TestTempDirectory(prefix: "screenshot-cancel-emptyfile")
            defer { tempDir.cleanup() }

            let tmpMediaDir = try tempDir.subdirectory("tmp-media")
            let retryMediaDir = try tempDir.subdirectory("retry-media")
            let mediaStore = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)

            let mockRunner = MockProcessRunner { _, arguments in
                let targetPath = try #require(arguments.last)
                try Data().write(to: URL(fileURLWithPath: targetPath), options: .atomic)
                return ProcessExecutionResult(terminationStatus: status, standardError: "")
            }

            let service = ScreenshotService(
                tempMediaStore: mediaStore,
                processRunner: mockRunner,
                dateProvider: FixedDateProvider()
            )

            let result = try await service.captureInteractive()
            #expect(result == .cancelled)
            #expect(try Self.directoryContents(at: tmpMediaDir).isEmpty)
        }
    }

    @Test("Process launch failure throws AdapterError and leaves no empty file")
    func processLaunchFailureThrowsAdapterError() async throws {
        let tempDir = try TestTempDirectory(prefix: "screenshot-launch-error")
        defer { tempDir.cleanup() }

        let tmpMediaDir = try tempDir.subdirectory("tmp-media")
        let retryMediaDir = try tempDir.subdirectory("retry-media")
        let mediaStore = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)

        let mockRunner = MockProcessRunner { _, arguments in
            let targetPath = try #require(arguments.last)
            try Data().write(to: URL(fileURLWithPath: targetPath), options: .atomic)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT), userInfo: [
                NSLocalizedDescriptionKey: "screencapture binary not found"
            ])
        }

        let service = ScreenshotService(
            tempMediaStore: mediaStore,
            processRunner: mockRunner,
            dateProvider: FixedDateProvider()
        )

        await #expect(throws: AdapterError.self) {
            _ = try await service.captureInteractive()
        }
        #expect(try Self.directoryContents(at: tmpMediaDir).isEmpty)
    }

    @Test("Process non-zero exit with stderr throws AdapterError and cleans up any created file")
    func processExecutionErrorWithStderrThrowsAdapterError() async throws {
        for status in [Int32(1), Int32(2)] {
            let tempDir = try TestTempDirectory(prefix: "screenshot-exec-error")
            defer { tempDir.cleanup() }

            let tmpMediaDir = try tempDir.subdirectory("tmp-media")
            let retryMediaDir = try tempDir.subdirectory("retry-media")
            let mediaStore = TempMediaStore(tmpDirectory: tmpMediaDir, retryDirectory: retryMediaDir)

            let mockRunner = MockProcessRunner { _, arguments in
                let targetPath = try #require(arguments.last)
                try Data().write(to: URL(fileURLWithPath: targetPath), options: .atomic)
                return ProcessExecutionResult(
                    terminationStatus: status,
                    standardError: "could not create image from display"
                )
            }

            let service = ScreenshotService(
                tempMediaStore: mediaStore,
                processRunner: mockRunner,
                dateProvider: FixedDateProvider()
            )

            await #expect(throws: AdapterError.self) {
                _ = try await service.captureInteractive()
            }
            #expect(try Self.directoryContents(at: tmpMediaDir).isEmpty)
        }
    }
}
