import Foundation
import QuickRouteAdapters
import QuickRouteCore
import Testing

@Suite("MarkdownAdapter Tests")
struct MarkdownAdapterTests {
    // MARK: - Helpers

    private func makeLocalDate(
        year: Int = 2026,
        month: Int = 11,
        day: Int = 24,
        hour: Int = 9,
        minute: Int = 5,
        second: Int = 30
    ) -> Date {
        var components = DateComponents()
        components.calendar = Calendar.current
        components.timeZone = TimeZone.current
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return components.date ?? Date(timeIntervalSince1970: 1_795_482_330)
    }

    private func makeSampleImage(
        in directory: URL,
        name: String = "capture.png",
        contents: String = "fake-png-bytes"
    ) throws -> AttachmentImage {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent(name)
        try Data(contents.utf8).write(to: fileURL)
        return AttachmentImage(localURL: fileURL, mimeType: "image/png", createdAt: makeLocalDate())
    }

    // MARK: - TC-MD-01: Configuration Validation & Connection Test

    @Test("TC-MD-01: Rejects empty, missing, non-directory, and read-only root directories")
    func validateConfigurationRejectsInvalidRoots() async throws {
        let tempDir = try TestTempDirectory(prefix: "md-tc01")
        let dateProvider = FixedDateProvider(now: makeLocalDate())

        // 1. Empty root directory
        let emptyAdapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(rootDirectoryPath: "   "),
            dateProvider: dateProvider
        )
        #expect(throws: AdapterError.self) {
            try emptyAdapter.validateConfiguration()
        }

        // 2. Non-existent directory
        let missingPath = tempDir.url.appendingPathComponent("does-not-exist").path
        let missingAdapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(rootDirectoryPath: missingPath),
            dateProvider: dateProvider
        )
        #expect(throws: AdapterError.self) {
            try missingAdapter.validateConfiguration()
        }

        // 3. Regular file instead of directory
        let regularFile = tempDir.fileURL(named: "not-a-directory.txt")
        try Data("hello".utf8).write(to: regularFile)
        let fileAdapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(rootDirectoryPath: regularFile.path),
            dateProvider: dateProvider
        )
        #expect(throws: AdapterError.self) {
            try fileAdapter.validateConfiguration()
        }

        // 4. Non-writable directory
        let readOnlyDir = try tempDir.subdirectory("readonly")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyDir.path)
        }
        let readOnlyAdapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(rootDirectoryPath: readOnlyDir.path),
            dateProvider: dateProvider
        )
        #expect(throws: AdapterError.self) {
            try readOnlyAdapter.validateConfiguration()
        }

        // 5. Valid writable directory passes validateConfiguration & testConnection
        let validDir = try tempDir.subdirectory("vault")
        let validAdapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(rootDirectoryPath: validDir.path),
            dateProvider: dateProvider
        )
        try validAdapter.validateConfiguration()
        let summary = try await validAdapter.testConnection()
        #expect(!summary.isEmpty)
        #expect(summary.contains(validDir.path))
        // Ensure testConnection cleans up any temporary probe artifacts
        let contents = try FileManager.default.contentsOfDirectory(atPath: validDir.path)
        #expect(contents.isEmpty)
    }

    // MARK: - TC-MD-02: Daily Note Auto-Create & Append with Newline Normalization

    @Test("TC-MD-02: Creates missing nested Daily Note directories and inserts newline before appending when needed")
    func dailyNoteAutoCreateAndAppend() async throws {
        let tempDir = try TestTempDirectory(prefix: "md-tc02")
        let vaultDir = try tempDir.subdirectory("vault")
        let fixedDate = makeLocalDate(year: 2026, month: 11, day: 24, hour: 9, minute: 5)
        let dateProvider = FixedDateProvider(now: fixedDate)

        let adapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(
                rootDirectoryPath: vaultDir.path,
                writeMode: .appendDailyNote,
                dailyFilePattern: "journals/yyyy-MM/yyyy-MM-dd.md"
            ),
            dateProvider: dateProvider
        )

        // First send creates missing subdirectories and Daily Note
        let receipt1 = try await adapter.send(payload: CapturePayload(text: "第一条想法"))
        let expectedFile = vaultDir
            .appendingPathComponent("journals/2026-11/2026-11-24.md")
        #expect(FileManager.default.fileExists(atPath: expectedFile.path))
        #expect(receipt1.status == .published(remoteURL: expectedFile))

        let afterFirst = try String(contentsOf: expectedFile, encoding: .utf8)
        #expect(afterFirst == "- 09:05 第一条想法\n")

        // Simulate an existing file without trailing newline
        try Data("# 2026-11-24 日志".utf8).write(to: expectedFile)

        dateProvider.advance(by: 600) // 09:15
        _ = try await adapter.send(payload: CapturePayload(text: "补齐换行后追加"))

        let afterSecond = try String(contentsOf: expectedFile, encoding: .utf8)
        #expect(afterSecond == "# 2026-11-24 日志\n- 09:15 补齐换行后追加\n")
    }

    // MARK: - TC-MD-03: New File Per Capture & Conflict Suffix

    @Test("TC-MD-03: Creates independent files and appends -2/-3 suffixes on filename collisions without overwriting")
    func newFilePerCaptureAvoidsOverwriting() async throws {
        let tempDir = try TestTempDirectory(prefix: "md-tc03")
        let vaultDir = try tempDir.subdirectory("vault")
        let fixedDate = makeLocalDate(year: 2026, month: 11, day: 24, hour: 14, minute: 20, second: 5)
        let dateProvider = FixedDateProvider(now: fixedDate)

        let adapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(
                rootDirectoryPath: vaultDir.path,
                writeMode: .newFilePerCapture,
                newFilePattern: "yyyy-MM-dd-HHmmss'.md'"
            ),
            dateProvider: dateProvider
        )

        _ = try await adapter.send(payload: CapturePayload(text: "第一篇独立笔记"))
        _ = try await adapter.send(payload: CapturePayload(text: "第二篇同秒笔记"))
        _ = try await adapter.send(payload: CapturePayload(text: "第三篇同秒笔记"))

        let file1 = vaultDir.appendingPathComponent("2026-11-24-142005.md")
        let file2 = vaultDir.appendingPathComponent("2026-11-24-142005-2.md")
        let file3 = vaultDir.appendingPathComponent("2026-11-24-142005-3.md")

        #expect(FileManager.default.fileExists(atPath: file1.path))
        #expect(FileManager.default.fileExists(atPath: file2.path))
        #expect(FileManager.default.fileExists(atPath: file3.path))

        #expect(try String(contentsOf: file1, encoding: .utf8) == "- 14:20 第一篇独立笔记\n")
        #expect(try String(contentsOf: file2, encoding: .utf8) == "- 14:20 第二篇同秒笔记\n")
        #expect(try String(contentsOf: file3, encoding: .utf8) == "- 14:20 第三篇同秒笔记\n")
    }

    // MARK: - TC-MD-04: Attachment Copy & Standard Markdown / Obsidian Wikilink

    @Test("TC-MD-04: Copies images to attachmentsSubdir and formats standardMarkdown and obsidianWikilink links")
    func attachmentCopyAndLinkStyles() async throws {
        let tempDir = try TestTempDirectory(prefix: "md-tc04")
        let sourceDir = try tempDir.subdirectory("sources")
        let vaultStandard = try tempDir.subdirectory("vault-standard")
        let vaultWiki = try tempDir.subdirectory("vault-wiki")
        let dateProvider = FixedDateProvider(now: makeLocalDate(hour: 10, minute: 30))

        let img1 = try makeSampleImage(in: sourceDir, name: "diagram.png", contents: "png-data-1")
        let img2 = try makeSampleImage(in: sourceDir, name: "photo.jpg", contents: "jpg-data-2")

        // 1. Standard Markdown
        let standardAdapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(
                rootDirectoryPath: vaultStandard.path,
                writeMode: .appendDailyNote,
                dailyFilePattern: "yyyy-MM-dd'.md'",
                attachmentsSubdir: "attachments",
                imageLinkStyle: .standardMarkdown
            ),
            dateProvider: dateProvider
        )
        _ = try await standardAdapter.send(payload: CapturePayload(text: "带图标准语法", images: [img1, img2]))

        let copied1 = vaultStandard.appendingPathComponent("attachments/diagram.png")
        let copied2 = vaultStandard.appendingPathComponent("attachments/photo.jpg")
        #expect(try Data(contentsOf: copied1) == Data("png-data-1".utf8))
        #expect(try Data(contentsOf: copied2) == Data("jpg-data-2".utf8))

        let standardNote = try String(
            contentsOf: vaultStandard.appendingPathComponent("2026-11-24.md"),
            encoding: .utf8
        )
        #expect(standardNote == "- 10:30 带图标准语法\n![](attachments/diagram.png)\n![](attachments/photo.jpg)\n")

        // 2. Obsidian Wikilink
        let wikiAdapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(
                rootDirectoryPath: vaultWiki.path,
                writeMode: .appendDailyNote,
                dailyFilePattern: "yyyy-MM-dd'.md'",
                attachmentsSubdir: "assets/images",
                imageLinkStyle: .obsidianWikilink
            ),
            dateProvider: dateProvider
        )
        _ = try await wikiAdapter.send(payload: CapturePayload(text: "带图 Wikilink", images: [img1]))

        let wikiCopied = vaultWiki.appendingPathComponent("assets/images/diagram.png")
        #expect(try Data(contentsOf: wikiCopied) == Data("png-data-1".utf8))

        let wikiNote = try String(
            contentsOf: vaultWiki.appendingPathComponent("2026-11-24.md"),
            encoding: .utf8
        )
        #expect(wikiNote == "- 10:30 带图 Wikilink\n![[diagram.png]]\n")
    }

    // MARK: - TC-MD-05: Attachment Filename Deduplication

    @Test("TC-MD-05: Deduplicates colliding attachment filenames and updates Markdown links accordingly")
    func attachmentNameDeduplication() async throws {
        let tempDir = try TestTempDirectory(prefix: "md-tc05")
        let srcA = try tempDir.subdirectory("src-a")
        let srcB = try tempDir.subdirectory("src-b")
        let vaultDir = try tempDir.subdirectory("vault")
        let attachmentsDir = try tempDir.subdirectory("vault/attachments")
        let dateProvider = FixedDateProvider(now: makeLocalDate(hour: 11, minute: 0))

        // Pre-existing file in attachments directory must remain intact
        let preExistingURL = attachmentsDir.appendingPathComponent("shot.png")
        try Data("pre-existing".utf8).write(to: preExistingURL)

        let imgA = try makeSampleImage(in: srcA, name: "shot.png", contents: "new-a")
        let imgB = try makeSampleImage(in: srcB, name: "shot.png", contents: "new-b")

        let adapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(
                rootDirectoryPath: vaultDir.path,
                writeMode: .appendDailyNote,
                dailyFilePattern: "yyyy-MM-dd'.md'",
                attachmentsSubdir: "attachments",
                imageLinkStyle: .standardMarkdown
            ),
            dateProvider: dateProvider
        )

        _ = try await adapter.send(payload: CapturePayload(text: "重名图片测试", images: [imgA, imgB]))

        #expect(try Data(contentsOf: preExistingURL) == Data("pre-existing".utf8))
        #expect(try Data(contentsOf: attachmentsDir.appendingPathComponent("shot-2.png")) == Data("new-a".utf8))
        #expect(try Data(contentsOf: attachmentsDir.appendingPathComponent("shot-3.png")) == Data("new-b".utf8))

        let note = try String(
            contentsOf: vaultDir.appendingPathComponent("2026-11-24.md"),
            encoding: .utf8
        )
        #expect(note == "- 11:00 重名图片测试\n![](attachments/shot-2.png)\n![](attachments/shot-3.png)\n")
    }

    // MARK: - TC-MD-06: Concurrent Write Consistency

    @Test("TC-MD-06: Concurrent 10 sends to same Daily Note preserve all 10 entries without corruption")
    func concurrentWritesPreserveAllEntries() async throws {
        let tempDir = try TestTempDirectory(prefix: "md-tc06")
        let vaultDir = try tempDir.subdirectory("vault")
        let dateProvider = FixedDateProvider(now: makeLocalDate(hour: 16, minute: 45))

        let adapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(
                rootDirectoryPath: vaultDir.path,
                writeMode: .appendDailyNote,
                dailyFilePattern: "yyyy-MM-dd'.md'"
            ),
            dateProvider: dateProvider
        )

        let receipts = try await withThrowingTaskGroup(of: PublishReceipt.self) { group in
            for index in 0..<10 {
                let marker = String(format: "[CONCURRENT-%02d]", index)
                group.addTask {
                    try await adapter.send(payload: CapturePayload(text: "并发记录 \(marker)"))
                }
            }
            var collected: [PublishReceipt] = []
            for try await receipt in group {
                collected.append(receipt)
            }
            return collected
        }

        #expect(receipts.count == 10)

        let dailyFile = vaultDir.appendingPathComponent("2026-11-24.md")
        let content = try String(contentsOf: dailyFile, encoding: .utf8)
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        #expect(lines.count == 10)

        for index in 0..<10 {
            let expectedLine = String(format: "- 16:45 并发记录 [CONCURRENT-%02d]", index)
            let matches = lines.filter { String($0) == expectedLine }
            #expect(matches.count == 1)
        }
    }

    // MARK: - TC-MD-07: Blank Line Folding, Frontmatter, Tags & Image-Only Writes

    @Test("TC-MD-07: Folds empty {{images}} lines, writes Frontmatter only on creation, appends tags, and handles image-only payloads")
    func templateFoldingFrontmatterTagsAndImageOnly() async throws {
        let tempDir = try TestTempDirectory(prefix: "md-tc07")
        let sourceDir = try tempDir.subdirectory("sources")
        let vaultDir = try tempDir.subdirectory("vault")
        let dateProvider = FixedDateProvider(now: makeLocalDate(hour: 20, minute: 10))

        let adapter = MarkdownAdapter(
            settings: MarkdownDestinationSettings(
                rootDirectoryPath: vaultDir.path,
                writeMode: .appendDailyNote,
                dailyFilePattern: "yyyy-MM-dd'.md'",
                attachmentsSubdir: "attachments",
                imageLinkStyle: .standardMarkdown,
                entryTemplate: "- {{HH:mm}} {{text}}\n{{images}}",
                frontmatterTemplate: "---\ndate: {{yyyy-MM-dd}}\ntype: daily\n---",
                appendTagsLine: true
            ),
            dateProvider: dateProvider
        )

        // 1. Text-only on new file: writes frontmatter once, folds {{images}} blank line, appends tags line
        _ = try await adapter.send(payload: CapturePayload(text: "阅读笔记 #Swift #Obsidian"))

        let dailyFile = vaultDir.appendingPathComponent("2026-11-24.md")
        let afterFirst = try String(contentsOf: dailyFile, encoding: .utf8)
        let expectedFirst = """
        ---
        date: 2026-11-24
        type: daily
        ---

        - 20:10 阅读笔记 #Swift #Obsidian
        #Swift #Obsidian

        """
        #expect(afterFirst == expectedFirst)

        // 2. Image-only on existing file: no duplicate frontmatter, no trailing space after time prefix, no redundant blank lines
        let image = try makeSampleImage(in: sourceDir, name: "clip.png", contents: "clip-bytes")
        dateProvider.advance(by: 300) // 20:15
        _ = try await adapter.send(payload: CapturePayload(text: "   \n ", images: [image]))

        let afterSecond = try String(contentsOf: dailyFile, encoding: .utf8)
        let expectedSecond = """
        ---
        date: 2026-11-24
        type: daily
        ---

        - 20:10 阅读笔记 #Swift #Obsidian
        #Swift #Obsidian
        - 20:15
        ![](attachments/clip.png)

        """
        #expect(afterSecond == expectedSecond)
    }
}
