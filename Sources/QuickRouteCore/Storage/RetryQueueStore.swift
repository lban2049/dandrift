import Foundation

/// 持久化在 `draft_recovery.json` 中的未发送草稿快照。
public struct DraftRecoverySnapshot: Codable, Equatable, Sendable {
    /// 草稿正文内容。
    public var text: String

    /// 草稿附带的本地图片引用列表。
    public var images: [AttachmentImage]

    /// 可选即刻草稿目标圈子 ID。
    public var jikeTopicID: String?

    /// 最近一次防抖保存时间。
    public var updatedAt: Date

    /// 创建一个草稿恢复快照。
    public init(
        text: String = "",
        images: [AttachmentImage] = [],
        jikeTopicID: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.text = text
        self.images = images
        let trimmedTopic = jikeTopicID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.jikeTopicID = (trimmedTopic?.isEmpty == false) ? trimmedTopic : nil
        self.updatedAt = updatedAt
    }
}

/// 管理 `pending_retries.json`（失败待重试队列）与 `draft_recovery.json`（崩溃恢复草稿）的 Actor。
public actor RetryQueueStore {
    /// 默认存储目录（按当前 `QuickRouteEnvironment` 自动隔离）。
    public static var defaultDirectoryURL: URL {
        QuickRouteEnvironment.current.applicationSupportDirectoryURL()
    }

    /// 数据存储目录。
    nonisolated public let directoryURL: URL

    /// 失败队列持久化文件路径（`pending_retries.json`）。
    nonisolated public let pendingRetriesFileURL: URL

    /// 崩溃草稿恢复文件路径（`draft_recovery.json`）。
    nonisolated public let draftRecoveryFileURL: URL

    /// 创建重试队列与草稿存储实例。
    /// - Parameter directoryURL: 数据存储目录（单测应注入独立临时目录）。
    public init(directoryURL: URL = RetryQueueStore.defaultDirectoryURL) {
        self.directoryURL = directoryURL
        self.pendingRetriesFileURL = directoryURL.appendingPathComponent("pending_retries.json", isDirectory: false)
        self.draftRecoveryFileURL = directoryURL.appendingPathComponent("draft_recovery.json", isDirectory: false)
    }

    // MARK: - Pending Retry Items CRUD

    /// 读取全部待重试项；若文件尚未创建则返回空数组。
    public func loadRetryItems() throws -> [PendingRetryItem] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: pendingRetriesFileURL.path) else {
            return []
        }

        let data: Data
        do {
            data = try Data(contentsOf: pendingRetriesFileURL)
        } catch {
            throw AdapterError.fileSystemError(reason: "读取待重试队列失败：\(error.localizedDescription)")
        }

        do {
            return try JSONDecoder().decode([PendingRetryItem].self, from: data)
        } catch {
            throw AdapterError.encodingError(reason: "解析待重试队列失败：\(error.localizedDescription)")
        }
    }

    /// 全量覆盖保存待重试项列表。
    public func saveRetryItems(_ items: [PendingRetryItem]) throws {
        try ensureDirectoryExists()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

        let data: Data
        do {
            data = try encoder.encode(items)
        } catch {
            throw AdapterError.encodingError(reason: "编码待重试队列失败：\(error.localizedDescription)")
        }

        do {
            try data.write(to: pendingRetriesFileURL, options: .atomic)
        } catch {
            throw AdapterError.fileSystemError(reason: "写入待重试队列失败：\(error.localizedDescription)")
        }
    }

    /// 新增或按 `id` 更新一条待重试项。
    public func enqueue(_ item: PendingRetryItem) throws {
        var items = try loadRetryItems()
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.append(item)
        }
        try saveRetryItems(items)
    }

    /// 更新已存在的待重试项；若不存在则追加。
    public func update(_ item: PendingRetryItem) throws {
        try enqueue(item)
    }

    /// 按 `id` 查询单条待重试项。
    public func item(id: UUID) throws -> PendingRetryItem? {
        try loadRetryItems().first(where: { $0.id == id })
    }

    /// 按 `id` 删除一条待重试项，并返回被移除的项以便调用方清理关联媒体。
    @discardableResult
    public func remove(id: UUID) throws -> PendingRetryItem? {
        var items = try loadRetryItems()
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let removed = items.remove(at: index)
        try saveRetryItems(items)
        return removed
    }

    /// 清空全部待重试项。
    public func clearRetryItems() throws {
        try saveRetryItems([])
    }

    /// 返回当前所有待重试项仍在引用的本地图片 URL 集合。
    public func referencedRetryMediaURLs() throws -> Set<URL> {
        let items = try loadRetryItems()
        let urls = items.flatMap { $0.payload.images.map(\.localURL) }
        return Set(urls.map { $0.resolvingSymlinksInPath().standardizedFileURL })
    }

    /// 返回待重试队列与当前恢复草稿共同引用的全部本地图片 URL 集合。
    public func allReferencedMediaURLs() throws -> Set<URL> {
        var urls = try referencedRetryMediaURLs()
        if let draft = try loadDraft() {
            for image in draft.images {
                urls.insert(image.localURL.resolvingSymlinksInPath().standardizedFileURL)
            }
        }
        return urls
    }

    // MARK: - Crash Draft Recovery

    /// 持久化保存当前草稿快照至 `draft_recovery.json`。
    public func saveDraft(_ draft: DraftRecoverySnapshot) throws {
        try ensureDirectoryExists()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

        let data: Data
        do {
            data = try encoder.encode(draft)
        } catch {
            throw AdapterError.encodingError(reason: "编码恢复草稿失败：\(error.localizedDescription)")
        }

        do {
            try data.write(to: draftRecoveryFileURL, options: .atomic)
        } catch {
            throw AdapterError.fileSystemError(reason: "写入恢复草稿失败：\(error.localizedDescription)")
        }
    }

    /// 从 `draft_recovery.json` 读取草稿快照，并自动安全过滤磁盘上已不存在的本地图片路径。
    public func loadDraft() throws -> DraftRecoverySnapshot? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: draftRecoveryFileURL.path) else {
            return nil
        }

        let data: Data
        do {
            data = try Data(contentsOf: draftRecoveryFileURL)
        } catch {
            throw AdapterError.fileSystemError(reason: "读取恢复草稿失败：\(error.localizedDescription)")
        }

        let decoded: DraftRecoverySnapshot
        do {
            decoded = try JSONDecoder().decode(DraftRecoverySnapshot.self, from: data)
        } catch {
            throw AdapterError.encodingError(reason: "解析恢复草稿失败：\(error.localizedDescription)")
        }

        let validImages = decoded.images.filter { image in
            fileManager.fileExists(atPath: image.localURL.path)
        }

        return DraftRecoverySnapshot(
            text: decoded.text,
            images: validImages,
            jikeTopicID: decoded.jikeTopicID,
            updatedAt: decoded.updatedAt
        )
    }

    /// 立即删除 `draft_recovery.json`（若不存在则静默成功）。
    public func clearDraft() throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: draftRecoveryFileURL.path) else {
            return
        }
        do {
            try fileManager.removeItem(at: draftRecoveryFileURL)
        } catch {
            throw AdapterError.fileSystemError(reason: "清除恢复草稿失败：\(error.localizedDescription)")
        }
    }

    private func ensureDirectoryExists() throws {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: directoryURL.path) {
            do {
                try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            } catch {
                throw AdapterError.fileSystemError(reason: "创建存储目录失败：\(error.localizedDescription)")
            }
        }
    }
}
