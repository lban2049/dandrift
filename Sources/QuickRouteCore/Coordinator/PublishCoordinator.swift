import Foundation

/// 单次并发发布或失败重试调度的执行汇总结果。
public struct PublishExecutionSummary: Equatable, Sendable {
    /// 目标出口 ID 到执行结果（成功回执或标准化错误）的映射。
    public let results: [UUID: Result<PublishReceipt, AdapterError>]

    /// 若本次存在失败出口，则为持久化更新或生成的待重试项；全部成功时为 `nil`。
    public let pendingRetryItem: PendingRetryItem?

    /// 本次执行对应的捕捉载荷（若触发失败媒体保护迁移，图片路径已同步更新为 `retry-media` 路径）。
    public let updatedPayload: CapturePayload

    /// 创建一个发布调度执行汇总实例。
    public init(
        results: [UUID: Result<PublishReceipt, AdapterError>],
        pendingRetryItem: PendingRetryItem?,
        updatedPayload: CapturePayload
    ) {
        self.results = results
        self.pendingRetryItem = pendingRetryItem
        self.updatedPayload = updatedPayload
    }
}

/// 多出口并发分发调度器。
///
/// 负责：
/// 1. 校验空目标与空载荷前置防护条件；
/// 2. 使用结构化并发 (`withTaskGroup`) 独立派发到各目标适配器，单个出口异常绝不影响其他出口；
/// 3. 将成功回执记录到内存态 `recentReceipts`（上限 10 条，不存正文）；
/// 4. 将失败出口持久化到 `RetryQueueStore`，并在失败时通过 `TempMediaStore` 将临时图片迁入 `retry-media` 保护目录；
/// 5. 仅对失败出口执行增量重试，避免已成功出口重复发送。
public actor PublishCoordinator {
    /// 内存态最近回执列表保留的最大条数。
    public static let maxRecentReceipts = 10

    /// 最近发送成功或半自动移交的回执列表（仅内存保留，按最新优先排序，上限 10 条）。
    public private(set) var recentReceipts: [RecentReceiptRecord] = []

    private var adapters: [UUID: any DestinationAdapter]
    private let retryQueueStore: RetryQueueStore
    private let tempMediaStore: TempMediaStore
    private let dateProvider: any DateProviding

    /// 创建一个多出口并发分发调度器。
    /// - Parameters:
    ///   - adapters: 初始注册的出口适配器集合。
    ///   - retryQueueStore: 失败待重试队列持久化存储。
    ///   - tempMediaStore: 临时截图与失败媒体生命周期管理存储。
    ///   - dateProvider: 确定性时间提供者。
    public init(
        adapters: [any DestinationAdapter] = [],
        retryQueueStore: RetryQueueStore = RetryQueueStore(),
        tempMediaStore: TempMediaStore = TempMediaStore(),
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        self.adapters = Dictionary(uniqueKeysWithValues: adapters.map { ($0.id, $0) })
        self.retryQueueStore = retryQueueStore
        self.tempMediaStore = tempMediaStore
        self.dateProvider = dateProvider
    }

    /// 注册或覆盖单个出口适配器。
    public func register(adapter: any DestinationAdapter) {
        adapters[adapter.id] = adapter
    }

    /// 全量替换当前已注册的出口适配器集合。
    public func replaceAdapters(_ newAdapters: [any DestinationAdapter]) {
        adapters = Dictionary(uniqueKeysWithValues: newAdapters.map { ($0.id, $0) })
    }

    /// 并发向指定的多个出口发送捕捉载荷。
    /// - Parameters:
    ///   - payload: 本次捕捉载荷。
    ///   - destinationIDs: 待派发的目标出口 ID 列表。
    ///   - cleanupTempMediaOnSuccess: 全部成功时是否自动清理无引用的临时媒体文件。
    /// - Returns: 包含每个出口结果、待重试项（若有失败）与更新后载荷的汇总对象。
    public func publish(
        payload: CapturePayload,
        destinationIDs: [UUID],
        cleanupTempMediaOnSuccess: Bool = true
    ) async throws -> PublishExecutionSummary {
        let uniqueIDs = deduplicatedIDs(destinationIDs)
        guard !uniqueIDs.isEmpty else {
            throw AdapterError.noDestinationSelected
        }
        guard payload.hasContent else {
            throw AdapterError.emptyPayload
        }

        let batchResult = await executeConcurrently(payload: payload, destinationIDs: uniqueIDs)
        appendRecentReceipts(batchResult.successRecords)

        if batchResult.failedEntries.isEmpty {
            let referencedURLs = try await retryQueueStore.allReferencedMediaURLs()
            try await tempMediaStore.cleanupTemporaryFiles(
                payload.images.map(\.localURL),
                referencedURLs: referencedURLs,
                cleanupEnabled: cleanupTempMediaOnSuccess
            )
            return PublishExecutionSummary(
                results: batchResult.results,
                pendingRetryItem: nil,
                updatedPayload: payload
            )
        }

        let migratedPayload = try await tempMediaStore.movePayloadImagesToRetryStorage(payload)
        let retryItem = PendingRetryItem(
            payload: migratedPayload,
            failedDestinations: batchResult.failedEntries,
            createdAt: dateProvider.now,
            retryCount: 0
        )
        try await retryQueueStore.enqueue(retryItem)

        return PublishExecutionSummary(
            results: batchResult.results,
            pendingRetryItem: retryItem,
            updatedPayload: migratedPayload
        )
    }

    /// 按 `PendingRetryItem` ID 仅重发其中仍处于失败状态的出口。
    /// - Parameters:
    ///   - itemID: 待重试项唯一标识。
    ///   - cleanupTempMediaOnSuccess: 全部失败项重试成功后是否清理不再被引用的媒体文件。
    public func retry(
        itemID: UUID,
        cleanupTempMediaOnSuccess: Bool = true
    ) async throws -> PublishExecutionSummary {
        guard let item = try await retryQueueStore.item(id: itemID) else {
            throw AdapterError.invalidConfiguration(reason: "未找到待重试项（ID：\(itemID.uuidString)）。")
        }
        return try await retryFailed(item: item, cleanupTempMediaOnSuccess: cleanupTempMediaOnSuccess)
    }

    /// 针对给定 `PendingRetryItem` 仅重发 `failedDestinations` 中的目标出口，绝不重发已成功出口。
    /// - Parameters:
    ///   - item: 待重试项快照。
    ///   - cleanupTempMediaOnSuccess: 全部失败项重试成功后是否清理不再被引用的媒体文件。
    public func retryFailed(
        item: PendingRetryItem,
        cleanupTempMediaOnSuccess: Bool = true
    ) async throws -> PublishExecutionSummary {
        let targetIDs = deduplicatedIDs(item.failedDestinations.map(\.destinationID))
        guard !targetIDs.isEmpty else {
            throw AdapterError.noDestinationSelected
        }
        guard item.payload.hasContent else {
            throw AdapterError.emptyPayload
        }

        let batchResult = await executeConcurrently(payload: item.payload, destinationIDs: targetIDs)
        appendRecentReceipts(batchResult.successRecords)

        if batchResult.failedEntries.isEmpty {
            let removed = try await retryQueueStore.remove(id: item.id)
            let candidateURLs = (removed?.payload.images ?? item.payload.images).map(\.localURL)
            let referencedURLs = try await retryQueueStore.allReferencedMediaURLs()
            try await tempMediaStore.cleanupMediaFiles(
                candidateURLs,
                referencedURLs: referencedURLs,
                cleanupEnabled: cleanupTempMediaOnSuccess
            )
            return PublishExecutionSummary(
                results: batchResult.results,
                pendingRetryItem: nil,
                updatedPayload: item.payload
            )
        }

        let protectedPayload = try await tempMediaStore.movePayloadImagesToRetryStorage(item.payload)
        let updatedItem = PendingRetryItem(
            id: item.id,
            payload: protectedPayload,
            failedDestinations: batchResult.failedEntries,
            createdAt: item.createdAt,
            retryCount: item.retryCount + 1
        )
        try await retryQueueStore.update(updatedItem)

        return PublishExecutionSummary(
            results: batchResult.results,
            pendingRetryItem: updatedItem,
            updatedPayload: protectedPayload
        )
    }

    /// 删除指定待重试项，并按活跃引用计数清理不再被其他项或草稿引用的 `retry-media` 文件。
    @discardableResult
    public func deleteRetryItem(id: UUID) async throws -> PendingRetryItem? {
        guard let removed = try await retryQueueStore.remove(id: id) else {
            return nil
        }

        let candidateURLs = removed.payload.images.map(\.localURL)
        let remainingRefs = try await retryQueueStore.allReferencedMediaURLs()
        try await tempMediaStore.cleanupMediaFiles(
            candidateURLs,
            referencedURLs: remainingRefs,
            cleanupEnabled: true
        )
        return removed
    }

    // MARK: - Private Helpers

    private struct BatchExecutionResult {
        let results: [UUID: Result<PublishReceipt, AdapterError>]
        let successRecords: [RecentReceiptRecord]
        let failedEntries: [FailedDestinationEntry]
    }

    private struct TaskOutcome: Sendable {
        let destinationID: UUID
        let destinationName: String
        let result: Result<PublishReceipt, AdapterError>
    }

    private func executeConcurrently(
        payload: CapturePayload,
        destinationIDs: [UUID]
    ) async -> BatchExecutionResult {
        let snapshotAdapters = adapters
        let fallbackFailureDate = dateProvider.now

        let outcomes = await withTaskGroup(of: TaskOutcome.self, returning: [UUID: TaskOutcome].self) { group in
            for destinationID in destinationIDs {
                let adapter = snapshotAdapters[destinationID]
                group.addTask {
                    guard let adapter else {
                        return TaskOutcome(
                            destinationID: destinationID,
                            destinationName: "未知出口",
                            result: .failure(.invalidConfiguration(reason: "未找到已注册的目标出口（ID：\(destinationID.uuidString)）。"))
                        )
                    }

                    do {
                        let receipt = try await adapter.send(payload: payload)
                        return TaskOutcome(
                            destinationID: destinationID,
                            destinationName: adapter.displayName,
                            result: .success(receipt)
                        )
                    } catch let adapterError as AdapterError {
                        return TaskOutcome(
                            destinationID: destinationID,
                            destinationName: adapter.displayName,
                            result: .failure(adapterError)
                        )
                    } catch {
                        return TaskOutcome(
                            destinationID: destinationID,
                            destinationName: adapter.displayName,
                            result: .failure(.serverError(statusCode: -1, bodySnippet: error.localizedDescription))
                        )
                    }
                }
            }

            var collected: [UUID: TaskOutcome] = [:]
            for await outcome in group {
                collected[outcome.destinationID] = outcome
            }
            return collected
        }

        var results: [UUID: Result<PublishReceipt, AdapterError>] = [:]
        var successRecords: [RecentReceiptRecord] = []
        var failedEntries: [FailedDestinationEntry] = []

        for destinationID in destinationIDs {
            guard let outcome = outcomes[destinationID] else {
                continue
            }
            results[destinationID] = outcome.result

            switch outcome.result {
            case let .success(receipt):
                successRecords.append(
                    RecentReceiptRecord(
                        destinationID: destinationID,
                        destinationName: outcome.destinationName,
                        status: receipt.status,
                        finishedAt: receipt.finishedAt,
                        detail: receipt.detail
                    )
                )
            case let .failure(error):
                failedEntries.append(
                    FailedDestinationEntry(
                        destinationID: destinationID,
                        destinationName: outcome.destinationName,
                        errorMessage: error.errorDescription ?? error.localizedDescription,
                        failedAt: fallbackFailureDate
                    )
                )
            }
        }

        return BatchExecutionResult(
            results: results,
            successRecords: successRecords,
            failedEntries: failedEntries
        )
    }

    private func appendRecentReceipts(_ newRecords: [RecentReceiptRecord]) {
        guard !newRecords.isEmpty else {
            return
        }
        let orderedNewestFirst = newRecords.sorted { lhs, rhs in
            lhs.finishedAt > rhs.finishedAt
        }
        recentReceipts.insert(contentsOf: orderedNewestFirst, at: 0)
        if recentReceipts.count > Self.maxRecentReceipts {
            recentReceipts = Array(recentReceipts.prefix(Self.maxRecentReceipts))
        }
    }

    private func deduplicatedIDs(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        var result: [UUID] = []
        for id in ids where seen.insert(id).inserted {
            result.append(id)
        }
        return result
    }
}
