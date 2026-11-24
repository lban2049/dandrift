import Foundation
import QuickRouteCore

/// 本地 Markdown / Obsidian 出口适配器。
///
/// 支持按日追加 Daily Note（`.appendDailyNote`）与每条捕捉独立文件（`.newFilePerCapture`），
/// 自动创建缺失目录、复制与去重图片附件、渲染标准 Markdown 或 Obsidian Wikilink 图片链接，
/// 并通过内部串行 `actor` 与 `NSFileCoordinator` 保障并发写入一致性。
public struct MarkdownAdapter: DestinationAdapter, Sendable {
    /// 对应 `DestinationConfig` 实例的唯一标识。
    public let id: UUID

    /// 出口类型（固定为 `.markdown`）。
    public let kind: DestinationKind = .markdown

    /// 用户可见出口名称。
    public let displayName: String

    /// 是否属于公域社交出口。
    public let isPublicChannel: Bool

    /// 本地 Markdown 目录支持直接复制并引用图片附件。
    public var supportsImages: Bool { true }

    /// 本地 Markdown 写入配置。
    public let settings: MarkdownDestinationSettings

    private let dateProvider: any DateProviding
    private let writeCoordinator = MarkdownFileWriteCoordinator()

    /// 创建本地 Markdown 适配器。
    /// - Parameters:
    ///   - id: 出口配置唯一标识。
    ///   - displayName: 显示名称。
    ///   - isPublicChannel: 是否属于公域社交出口（通常为 `false`）。
    ///   - settings: 本地 Markdown 配置项。
    ///   - dateProvider: 时间提供者（默认使用系统时间）。
    public init(
        id: UUID = UUID(),
        displayName: String = "Markdown",
        isPublicChannel: Bool = false,
        settings: MarkdownDestinationSettings,
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        self.id = id
        self.displayName = displayName
        self.isPublicChannel = isPublicChannel
        self.settings = settings
        self.dateProvider = dateProvider
    }

    /// 从通用 `DestinationConfig` 构造 `MarkdownAdapter`；若类型或配置体不匹配则返回 `nil`。
    public init?(
        config: DestinationConfig,
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        guard config.kind == .markdown,
              case let .markdown(markdownSettings) = config.settings
        else {
            return nil
        }
        self.init(
            id: config.id,
            displayName: config.name,
            isPublicChannel: config.isPublicChannel,
            settings: markdownSettings,
            dateProvider: dateProvider
        )
    }

    /// 校验根目录路径/书签、写入权限与命名模板有效性。
    public func validateConfiguration() throws {
        try withValidatedRootDirectory { _ in }
    }

    /// 执行轻量目录与写权限探测，并返回可用性摘要文本。
    public func testConnection() async throws -> String {
        try withValidatedRootDirectory { rootURL in
            let probeURL = rootURL.appendingPathComponent(".quickroute-probe-\(UUID().uuidString)")
            do {
                try Data().write(to: probeURL, options: .atomic)
                try FileManager.default.removeItem(at: probeURL)
            } catch {
                try? FileManager.default.removeItem(at: probeURL)
                throw AdapterError.fileSystemError(reason: "目录写入测试失败：\(error.localizedDescription)")
            }
            return "Markdown 目录可读写：\(rootURL.path)"
        }
    }

    /// 将捕捉载荷写入本地 Markdown 文件并按需复制图片附件。
    public func send(payload: CapturePayload) async throws -> PublishReceipt {
        guard payload.hasContent else {
            throw AdapterError.emptyPayload
        }

        let now = dateProvider.now
        let writtenFileURL = try await writeCoordinator.write(
            payload: payload,
            settings: settings,
            now: now,
            rootDirectoryResolver: { try resolveValidatedRootDirectory() }
        )

        return PublishReceipt(
            destinationID: id,
            status: .published(remoteURL: writtenFileURL),
            finishedAt: dateProvider.now
        )
    }

    // MARK: - Root Directory & Validation Helpers

    private func withValidatedRootDirectory<T>(
        _ body: (URL) throws -> T
    ) throws -> T {
        let resolved = try resolveValidatedRootDirectory()
        defer {
            if resolved.didStartSecurityScopedAccess {
                resolved.url.stopAccessingSecurityScopedResource()
            }
        }
        return try body(resolved.url)
    }

    private func resolveValidatedRootDirectory() throws -> ResolvedRootDirectory {
        let rootURL: URL
        var didStartSecurityAccess = false

        if let bookmarkData = settings.bookmarkData {
            var isStale = false
            if let bookmarkedURL = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                didStartSecurityAccess = bookmarkedURL.startAccessingSecurityScopedResource()
                rootURL = bookmarkedURL
            } else {
                let fallbackPath = settings.rootDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !fallbackPath.isEmpty else {
                    throw AdapterError.invalidConfiguration(reason: "Markdown 根目录授权书签无效或已过期，请重新选择目录。")
                }
                rootURL = URL(fileURLWithPath: fallbackPath, isDirectory: true)
            }
        } else {
            let trimmedPath = settings.rootDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedPath.isEmpty else {
                throw AdapterError.invalidConfiguration(reason: "未选择 Markdown 根目录。")
            }
            rootURL = URL(fileURLWithPath: trimmedPath, isDirectory: true)
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDirectory) else {
            if didStartSecurityAccess {
                rootURL.stopAccessingSecurityScopedResource()
            }
            throw AdapterError.invalidConfiguration(reason: "Markdown 根目录不存在：\(rootURL.path)")
        }

        guard isDirectory.boolValue else {
            if didStartSecurityAccess {
                rootURL.stopAccessingSecurityScopedResource()
            }
            throw AdapterError.invalidConfiguration(reason: "Markdown 根路径不是有效的文件夹：\(rootURL.path)")
        }

        guard FileManager.default.isWritableFile(atPath: rootURL.path) else {
            if didStartSecurityAccess {
                rootURL.stopAccessingSecurityScopedResource()
            }
            throw AdapterError.invalidConfiguration(reason: "Markdown 根目录不可写：\(rootURL.path)")
        }

        do {
            try validateSettingsPatterns(against: rootURL)
        } catch {
            if didStartSecurityAccess {
                rootURL.stopAccessingSecurityScopedResource()
            }
            throw error
        }

        return ResolvedRootDirectory(url: rootURL, didStartSecurityScopedAccess: didStartSecurityAccess)
    }

    private func validateSettingsPatterns(against rootURL: URL) throws {
        let activePattern: String
        switch settings.writeMode {
        case .appendDailyNote:
            activePattern = settings.dailyFilePattern
        case .newFilePerCapture:
            activePattern = settings.newFilePattern
        }

        let trimmedPattern = activePattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPattern.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "Markdown 文件命名模板不能为空。")
        }

        let formattedPath = MarkdownTemplateEngine.formatRelativeFilePath(pattern: trimmedPattern, date: dateProvider.now)
        _ = try MarkdownTemplateEngine.resolveContainedURL(relativePath: formattedPath, under: rootURL)

        let trimmedSubdir = settings.attachmentsSubdir.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSubdir.isEmpty {
            _ = try MarkdownTemplateEngine.resolveContainedURL(relativePath: trimmedSubdir, under: rootURL)
        }
    }
}

// MARK: - Internal Supporting Types

private struct ResolvedRootDirectory {
    let url: URL
    let didStartSecurityScopedAccess: Bool
}

private actor MarkdownFileWriteCoordinator {
    func write(
        payload: CapturePayload,
        settings: MarkdownDestinationSettings,
        now: Date,
        rootDirectoryResolver: () throws -> ResolvedRootDirectory
    ) throws -> URL {
        let resolved = try rootDirectoryResolver()
        defer {
            if resolved.didStartSecurityScopedAccess {
                resolved.url.stopAccessingSecurityScopedResource()
            }
        }
        let rootURL = resolved.url
        let fileManager = FileManager.default

        // 1. 解析目标 Markdown 文件路径
        let rawPattern: String = switch settings.writeMode {
        case .appendDailyNote:
            settings.dailyFilePattern
        case .newFilePerCapture:
            settings.newFilePattern
        }

        let relativeNotePath = MarkdownTemplateEngine.formatRelativeFilePath(pattern: rawPattern, date: now)
        let baseNoteURL = try MarkdownTemplateEngine.resolveContainedURL(relativePath: relativeNotePath, under: rootURL)

        let noteParentDir = baseNoteURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: noteParentDir, withIntermediateDirectories: true)
        } catch {
            throw AdapterError.fileSystemError(reason: "无法创建目标目录：\(error.localizedDescription)")
        }

        let targetNoteURL: URL
        switch settings.writeMode {
        case .appendDailyNote:
            targetNoteURL = baseNoteURL
        case .newFilePerCapture:
            targetNoteURL = nextAvailableFileURL(startingAt: baseNoteURL, fileManager: fileManager)
        }

        // 2. 如有图片附件，复制到 attachmentsSubdir 并生成引用语法
        let imageLinks = try copyAttachmentsAndBuildLinks(
            images: payload.images,
            settings: settings,
            rootURL: rootURL,
            noteFileURL: targetNoteURL,
            fileManager: fileManager
        )

        // 3. 渲染条目文本与可选 Frontmatter
        let renderedEntry = MarkdownTemplateEngine.renderEntry(
            template: settings.entryTemplate,
            text: payload.text,
            imageLinks: imageLinks,
            tags: payload.extractedTags,
            date: now,
            appendTagsLine: settings.appendTagsLine
        )

        let renderedFrontmatter = settings.frontmatterTemplate.flatMap {
            MarkdownTemplateEngine.renderFrontmatter(
                template: $0,
                tags: payload.extractedTags,
                date: now
            )
        }

        // 4. 通过 NSFileCoordinator 执行原子化读写
        try coordinateWrite(
            to: targetNoteURL,
            writeMode: settings.writeMode,
            entry: renderedEntry,
            frontmatter: renderedFrontmatter,
            fileManager: fileManager
        )

        return targetNoteURL
    }

    private func copyAttachmentsAndBuildLinks(
        images: [AttachmentImage],
        settings: MarkdownDestinationSettings,
        rootURL: URL,
        noteFileURL: URL,
        fileManager: FileManager
    ) throws -> [String] {
        guard !images.isEmpty else { return [] }

        let trimmedSubdir = settings.attachmentsSubdir.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachmentsDir: URL
        if trimmedSubdir.isEmpty {
            attachmentsDir = noteFileURL.deletingLastPathComponent()
        } else {
            attachmentsDir = try MarkdownTemplateEngine.resolveContainedURL(relativePath: trimmedSubdir, under: rootURL)
        }

        do {
            try fileManager.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        } catch {
            throw AdapterError.fileSystemError(reason: "无法创建附件目录：\(error.localizedDescription)")
        }

        let noteDirectory = noteFileURL.deletingLastPathComponent()
        var links: [String] = []
        links.reserveCapacity(images.count)

        for image in images {
            guard fileManager.fileExists(atPath: image.localURL.path) else {
                throw AdapterError.fileSystemError(reason: "找不到图片附件文件：\(image.localURL.path)")
            }

            let preferredFileName = resolvedFileName(for: image)
            let preferredTargetURL = attachmentsDir.appendingPathComponent(preferredFileName, isDirectory: false)
            let destinationURL = nextAvailableFileURL(startingAt: preferredTargetURL, fileManager: fileManager)

            do {
                try fileManager.copyItem(at: image.localURL, to: destinationURL)
            } catch {
                throw AdapterError.fileSystemError(reason: "复制图片附件失败：\(error.localizedDescription)")
            }

            let finalFileName = destinationURL.lastPathComponent
            switch settings.imageLinkStyle {
            case .standardMarkdown:
                let relativeLink = MarkdownTemplateEngine.relativePath(from: noteDirectory, to: destinationURL)
                let escapedLink = relativeLink.replacingOccurrences(of: " ", with: "%20")
                links.append("![](\(escapedLink))")
            case .obsidianWikilink:
                links.append("![[\(finalFileName)]]")
            }
        }

        return links
    }

    private func resolvedFileName(for image: AttachmentImage) -> String {
        let candidate = image.localURL.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !candidate.isEmpty, candidate != "/" {
            return candidate
        }
        let ext = switch image.mimeType.lowercased() {
        case "image/jpeg", "image/jpg": "jpg"
        case "image/gif": "gif"
        case "image/webp": "webp"
        case "image/heic": "heic"
        default: "png"
        }
        return "image-\(image.id.uuidString.prefix(8)).\(ext)"
    }

    private func nextAvailableFileURL(startingAt baseURL: URL, fileManager: FileManager) -> URL {
        if !fileManager.fileExists(atPath: baseURL.path) {
            return baseURL
        }

        let directory = baseURL.deletingLastPathComponent()
        let pathExtension = baseURL.pathExtension
        let stem = baseURL.deletingPathExtension().lastPathComponent

        var suffix = 2
        while true {
            let candidateName = pathExtension.isEmpty
                ? "\(stem)-\(suffix)"
                : "\(stem)-\(suffix).\(pathExtension)"
            let candidateURL = directory.appendingPathComponent(candidateName, isDirectory: false)
            if !fileManager.fileExists(atPath: candidateURL.path) {
                return candidateURL
            }
            suffix += 1
        }
    }

    private func coordinateWrite(
        to targetURL: URL,
        writeMode: MarkdownDestinationSettings.WriteMode,
        entry: String,
        frontmatter: String?,
        fileManager: FileManager
    ) throws {
        var coordinatorError: NSError?
        var innerError: Error?

        let fileCoordinator = NSFileCoordinator(filePresenter: nil)
        fileCoordinator.coordinate(writingItemAt: targetURL, options: .forMerging, error: &coordinatorError) { coordinatedURL in
            do {
                let fileExists = fileManager.fileExists(atPath: coordinatedURL.path)
                let updatedContent: String

                if writeMode == .appendDailyNote, fileExists {
                    let existing = try String(contentsOf: coordinatedURL, encoding: .utf8)
                    if existing.isEmpty {
                        updatedContent = entry + "\n"
                    } else if existing.hasSuffix("\n") {
                        updatedContent = existing + entry + "\n"
                    } else {
                        updatedContent = existing + "\n" + entry + "\n"
                    }
                } else {
                    if let frontmatter, !frontmatter.isEmpty {
                        updatedContent = frontmatter + "\n\n" + entry + "\n"
                    } else {
                        updatedContent = entry + "\n"
                    }
                }

                guard let data = updatedContent.data(using: .utf8) else {
                    throw AdapterError.encodingError(reason: "无法将 Markdown 内容编码为 UTF-8。")
                }
                try data.write(to: coordinatedURL, options: .atomic)
            } catch {
                innerError = error
            }
        }

        if let innerError {
            if let adapterError = innerError as? AdapterError {
                throw adapterError
            }
            throw AdapterError.fileSystemError(reason: innerError.localizedDescription)
        }

        if let coordinatorError {
            throw AdapterError.fileSystemError(reason: coordinatorError.localizedDescription)
        }
    }
}

// MARK: - Template & Path Formatting Engine

private enum MarkdownTemplateEngine {
    private static let dateTokenRegex = try! NSRegularExpression(
        pattern: #"^(yyyy|yy|MMMM|MMM|MM|M|dd|d|HH|H|mm|m|ss|s|SSS|EEEE|EEE)+$"#
    )

    private static let placeholderRegex = try! NSRegularExpression(
        pattern: #"\{\{([^{}]+)\}\}"#
    )

    static func formatRelativeFilePath(pattern: String, date: Date) -> String {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        var output = ""
        var index = trimmed.startIndex
        var inSingleQuote = false

        while index < trimmed.endIndex {
            let char = trimmed[index]

            if char == "'" {
                let nextIndex = trimmed.index(after: index)
                if inSingleQuote, nextIndex < trimmed.endIndex, trimmed[nextIndex] == "'" {
                    output.append("'")
                    index = trimmed.index(after: nextIndex)
                } else {
                    inSingleQuote.toggle()
                    index = nextIndex
                }
                continue
            }

            if inSingleQuote {
                output.append(char)
                index = trimmed.index(after: index)
                continue
            }

            // 保留末尾常见文件扩展名（如 .md / .markdown / .txt），防止被 DateFormatter 当作 m/d 格式化
            if char == "." {
                let remaining = String(trimmed[index...])
                let lowerRemaining = remaining.lowercased()
                if lowerRemaining == ".md" || lowerRemaining == ".markdown" || lowerRemaining == ".txt" {
                    output.append(remaining)
                    break
                }
            }

            if char.isASCII, char.isLetter {
                var end = trimmed.index(after: index)
                while end < trimmed.endIndex, trimmed[end].isASCII, trimmed[end].isLetter {
                    end = trimmed.index(after: end)
                }
                let word = String(trimmed[index..<end])
                if isPureDateTokenSequence(word) {
                    output.append(formatDate(date, format: word))
                } else {
                    output.append(word)
                }
                index = end
                continue
            }

            output.append(char)
            index = trimmed.index(after: index)
        }

        let cleaned = output
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .replacingOccurrences(of: "//", with: "/")

        let url = URL(fileURLWithPath: cleaned)
        if url.pathExtension.isEmpty {
            return cleaned + ".md"
        }
        return cleaned
    }

    static func resolveContainedURL(relativePath: String, under rootURL: URL) throws -> URL {
        let components = relativePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        guard !components.isEmpty else {
            throw AdapterError.invalidConfiguration(reason: "相对路径不能为空。")
        }

        for component in components {
            if component == "." || component == ".." {
                throw AdapterError.invalidConfiguration(reason: "路径模板包含非法上级目录引用：\(relativePath)")
            }
        }

        var current = rootURL
        for (idx, component) in components.enumerated() {
            let isLast = idx == components.count - 1
            current = current.appendingPathComponent(component, isDirectory: !isLast)
        }

        let standardizedRoot = rootURL.standardizedFileURL.path
        let standardizedTarget = current.standardizedFileURL.path
        guard standardizedTarget == standardizedRoot || standardizedTarget.hasPrefix(standardizedRoot + "/") else {
            throw AdapterError.invalidConfiguration(reason: "目标路径越界根目录：\(relativePath)")
        }

        return current
    }

    static func relativePath(from baseDirectory: URL, to targetFile: URL) -> String {
        let baseComponents = baseDirectory.standardizedFileURL.pathComponents
        let targetComponents = targetFile.standardizedFileURL.pathComponents

        var commonCount = 0
        while commonCount < baseComponents.count,
              commonCount < targetComponents.count,
              baseComponents[commonCount] == targetComponents[commonCount]
        {
            commonCount += 1
        }

        let upComponents = Array(repeating: "..", count: max(0, baseComponents.count - commonCount))
        let downComponents = Array(targetComponents.dropFirst(commonCount))
        return (upComponents + downComponents).joined(separator: "/")
    }

    static func renderEntry(
        template: String,
        text: String,
        imageLinks: [String],
        tags: [String],
        date: Date,
        appendTagsLine: Bool
    ) -> String {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let tagsLine = tags.map { "#\($0)" }.joined(separator: " ")
        let imagesBlock = imageLinks.joined(separator: "\n")

        let templateContainsTagsPlaceholder = template.contains("{{tags}}")
        let normalizedTemplate = template.replacingOccurrences(of: "\r\n", with: "\n")
        let rawLines = normalizedTemplate.components(separatedBy: "\n")

        var renderedLines: [String] = []

        for rawLine in rawLines {
            let hasImagesToken = rawLine.contains("{{images}}")
            let hasTextToken = rawLine.contains("{{text}}")
            let hasTagsToken = rawLine.contains("{{tags}}")

            // 先检查整行是否仅用于占位的空字段
            if hasImagesToken, imagesBlock.isEmpty {
                let withoutImages = rawLine.replacingOccurrences(of: "{{images}}", with: "")
                if withoutImages.trimmingCharacters(in: .whitespaces).isEmpty {
                    continue
                }
            }

            let values: [String: String] = [
                "text": trimmedText,
                "images": imagesBlock,
                "tags": tagsLine
            ]

            var line = substitutePlaceholders(in: rawLine, values: values, date: date)

            let hadEmptySubstitution =
                (hasTextToken && trimmedText.isEmpty) ||
                (hasImagesToken && imagesBlock.isEmpty) ||
                (hasTagsToken && tagsLine.isEmpty)

            if hadEmptySubstitution {
                if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    continue
                }
                line = collapseExtraHorizontalSpaces(in: line)
            }

            renderedLines.append(line)
        }

        // 折叠连续多余空行（如模板在 {{images}} 前保留了空行）
        var collapsedLines: [String] = []
        for line in renderedLines {
            let isBlank = line.trimmingCharacters(in: .whitespaces).isEmpty
            if isBlank, collapsedLines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
                continue
            }
            collapsedLines.append(line)
        }

        while collapsedLines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            collapsedLines.removeFirst()
        }
        while collapsedLines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            collapsedLines.removeLast()
        }

        var result = collapsedLines.joined(separator: "\n")

        if appendTagsLine, !tagsLine.isEmpty, !templateContainsTagsPlaceholder {
            if result.isEmpty {
                result = tagsLine
            } else {
                result += "\n" + tagsLine
            }
        }

        return result
    }

    static func renderFrontmatter(
        template: String,
        tags: [String],
        date: Date
    ) -> String? {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let tagsLine = tags.map { "#\($0)" }.joined(separator: " ")
        let rendered = substitutePlaceholders(
            in: trimmed.replacingOccurrences(of: "\r\n", with: "\n"),
            values: ["tags": tagsLine],
            date: date
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        guard !rendered.isEmpty else { return nil }

        if rendered.hasPrefix("---") {
            return rendered
        }
        return "---\n\(rendered)\n---"
    }

    private static func substitutePlaceholders(
        in input: String,
        values: [String: String],
        date: Date
    ) -> String {
        let nsInput = input as NSString
        let fullRange = NSRange(location: 0, length: nsInput.length)
        let matches = placeholderRegex.matches(in: input, range: fullRange)
        guard !matches.isEmpty else { return input }

        let result = NSMutableString(string: input)
        for match in matches.reversed() {
            guard match.numberOfRanges > 1 else { continue }
            let key = nsInput.substring(with: match.range(at: 1))
                .trimmingCharacters(in: .whitespaces)

            let replacement: String
            if let direct = values[key] {
                replacement = direct
            } else if key == "date" {
                replacement = formatDate(date, format: "yyyy-MM-dd")
            } else if key == "time" {
                replacement = formatDate(date, format: "HH:mm")
            } else if key == "iso8601" {
                replacement = ISO8601DateFormatter().string(from: date)
            } else {
                replacement = formatDate(date, format: key)
            }

            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }

    private static func collapseExtraHorizontalSpaces(in line: String) -> String {
        var cleaned = line
        while cleaned.contains("  ") {
            cleaned = cleaned.replacingOccurrences(of: "  ", with: " ")
        }
        while cleaned.hasSuffix(" ") || cleaned.hasSuffix("\t") {
            cleaned.removeLast()
        }
        return cleaned
    }

    private static func isPureDateTokenSequence(_ word: String) -> Bool {
        let range = NSRange(location: 0, length: (word as NSString).length)
        return dateTokenRegex.firstMatch(in: word, range: range) != nil
    }

    private static func formatDate(_ date: Date, format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
