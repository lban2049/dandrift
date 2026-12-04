import Foundation

/// 目标出口解析器：支持按 UUID、名称或唯一 `DestinationKind` 解析，并拦截重名/歧义/已停用出口。
public enum AgentDestinationResolver: Sendable {
    /// 批量解析并按传入顺序去重。
    public static func resolve(
        queries: [String],
        in destinations: [DestinationConfig]
    ) throws -> [DestinationConfig] {
        var seen = Set<UUID>()
        var resolved: [DestinationConfig] = []

        for rawQuery in queries {
            let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                continue
            }
            let matched = try resolveSingle(query: trimmed, in: destinations)
            if seen.insert(matched.id).inserted {
                resolved.append(matched)
            }
        }
        return resolved
    }

    /// 解析单个出口标识符（UUID → 精确名称 → 唯一 `DestinationKind`）。
    public static func resolveSingle(
        query rawQuery: String,
        in destinations: [DestinationConfig]
    ) throws -> DestinationConfig {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            throw AgentBridgeError.invalidRequest("目标出口标识不能为空。")
        }

        // 1. UUID exact match
        if let uuid = UUID(uuidString: query) {
            if let matched = destinations.first(where: { $0.id == uuid }) {
                guard matched.isEnabled else {
                    throw AgentBridgeError.destinationDisabled(matched.name)
                }
                return matched
            }
        }

        // 2. Exact name match (case-insensitive)
        let lowered = query.lowercased()
        let enabledNameMatches = destinations.filter {
            $0.isEnabled && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == lowered
        }
        if enabledNameMatches.count == 1 {
            return enabledNameMatches[0]
        }
        if enabledNameMatches.count > 1 {
            let ids = enabledNameMatches.map { "\($0.name) (\($0.id.uuidString))" }.joined(separator: "、")
            throw AgentBridgeError.ambiguousDestination("存在多个同名出口「\(query)」（\(ids)），请改用出口 ID 指定。")
        }

        let disabledNameMatches = destinations.filter {
            !$0.isEnabled && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == lowered
        }
        if let disabledMatch = disabledNameMatches.first {
            throw AgentBridgeError.destinationDisabled(disabledMatch.name)
        }

        // 3. Kind match (including friendly aliases)
        if let targetKind = parseKindAlias(lowered) {
            let enabledKindMatches = destinations.filter { $0.isEnabled && $0.kind == targetKind }
            if enabledKindMatches.count == 1 {
                return enabledKindMatches[0]
            }
            if enabledKindMatches.count > 1 {
                let names = enabledKindMatches.map { "\($0.name) (\($0.id.uuidString))" }.joined(separator: "、")
                throw AgentBridgeError.ambiguousDestination(
                    "存在多个类型为「\(targetKind.rawValue)」的已启用出口（\(names)），请使用具体名称或出口 ID 指定。"
                )
            }

            if let disabledKindMatch = destinations.first(where: { !$0.isEnabled && $0.kind == targetKind }) {
                throw AgentBridgeError.destinationDisabled(disabledKindMatch.name)
            }
        }

        throw AgentBridgeError.destinationNotFound(query)
    }

    /// 返回出口配置的安全模式摘要（严禁暴露任何 Keychain 键名或 Webhook URL）。
    public static func modeSummary(for destination: DestinationConfig) -> String {
        switch destination.settings {
        case let .markdown(md):
            return md.writeMode.rawValue
        case let .flomo(flomo):
            return flomo.imageFallbackMode == .uploadToMediaHost ? "webhook_with_media_host" : "webhook"
        case let .x(x):
            return x.mode.rawValue
        case let .jike(jike):
            return jike.mode.rawValue
        case let .customWebhook(webhook):
            return webhook.mediaUploadStep.isEnabled ? "custom_http_two_step" : "custom_http"
        }
    }

    /// 构造单个出口的安全能力描述信息。
    public static func destinationInfo(
        for destination: DestinationConfig,
        supportsImages: Bool
    ) -> AgentDestinationInfo {
        var defaultJikeTopicID: String?
        var defaultJikeTopicName: String?
        if case let .jike(jikeSettings) = destination.settings {
            defaultJikeTopicID = jikeSettings.defaultTopicID
            defaultJikeTopicName = jikeSettings.defaultTopicName
        }

        return AgentDestinationInfo(
            id: destination.id.uuidString,
            name: destination.name,
            kind: destination.kind,
            isPublicChannel: destination.isPublicChannel,
            supportsImages: supportsImages,
            modeSummary: modeSummary(for: destination),
            defaultJikeTopicID: defaultJikeTopicID,
            defaultJikeTopicName: defaultJikeTopicName
        )
    }

    private static func parseKindAlias(_ lowered: String) -> DestinationKind? {
        switch lowered {
        case "markdown", "md":
            return .markdown
        case "flomo":
            return .flomo
        case "x", "twitter":
            return .x
        case "jike":
            return .jike
        case "customwebhook", "custom_webhook", "custom-webhook", "webhook":
            return .customWebhook
        default:
            return nil
        }
    }
}

/// Agent 发布权限策略判定结果。
public enum AgentDispatchDecision: Equatable, Sendable {
    /// 允许直接在后台调用 `PublishCoordinator` 发送。
    case directPublish
    /// 必须预填至 `CapturePanel` 弹出由用户确认后发送。
    case stageInPanel
}

/// Agent 发布权限策略判定器。
public enum AgentPolicyEvaluator: Sendable {
    public static func evaluate(
        policy: AgentPublishPolicy,
        mode: AgentPublishMode,
        targets: [DestinationConfig]
    ) -> AgentDispatchDecision {
        if mode == .stage {
            return .stageInPanel
        }
        switch policy {
        case .stageInPanelOnly:
            return .stageInPanel
        case .directPrivateStagePublic:
            let hasPublic = targets.contains(where: \.isPublicChannel)
            return hasPublic ? .stageInPanel : .directPublish
        case .allowDirectAll:
            return .directPublish
        }
    }
}

/// 桥接宿主抽象协议（生产由 `AgentSocketController` / `AppController` 实现，单测注入测试宿主）。
public protocol AgentBridgeHost: Sendable {
    func status() async -> AgentStatusResult
    func listDestinations() async -> [DestinationConfig]
    func adapterSupportsImages(for destination: DestinationConfig) async -> Bool
    func suggestJikeTopics(destination: DestinationConfig, content: String, limit: Int) async throws -> [JikeTopicOption]
    func publish(
        text: String,
        imagePaths: [String],
        targets: [DestinationConfig],
        jikeTopicID: String?
    ) async throws -> PublishExecutionSummary
    func stageDraft(
        text: String,
        imagePaths: [String],
        targets: [DestinationConfig]?,
        jikeTopicID: String?
    ) async throws -> AgentStageDraftResult
    func listRetries() async throws -> [PendingRetryItem]
    func retryFailed(itemID: UUID) async throws -> PublishExecutionSummary
}

/// 本地 Agent 统一路由分发器，执行开关校验、出口解析、策略判定与脱敏响应构造。
public struct AgentBridgeRouter: Sendable {
    private let host: any AgentBridgeHost

    public init(host: any AgentBridgeHost) {
        self.host = host
    }

    public func handle(_ request: AgentBridgeRequest) async -> AgentBridgeResponse {
        do {
            let result = try await execute(request)
            return .success(id: request.id, action: request.action, result: result)
        } catch let bridgeError as AgentBridgeError {
            return .failure(id: request.id, action: request.action, error: bridgeError)
        } catch let adapterError as AdapterError {
            return .failure(
                id: request.id,
                action: request.action,
                error: .executionFailed(adapterError.errorDescription ?? adapterError.localizedDescription)
            )
        } catch {
            return .failure(
                id: request.id,
                action: request.action,
                error: .executionFailed(error.localizedDescription)
            )
        }
    }

    private func execute(_ request: AgentBridgeRequest) async throws -> AgentBridgeResult {
        let currentStatus = await host.status()
        if request.action == .status {
            return .status(currentStatus)
        }

        guard currentStatus.isEnabled else {
            throw AgentBridgeError.disabled()
        }

        let allDestinations = await host.listDestinations()
        let enabledDestinations = allDestinations
            .filter(\.isEnabled)
            .sorted { lhs, rhs in
                if lhs.sortOrder == rhs.sortOrder {
                    return lhs.id.uuidString < rhs.id.uuidString
                }
                return lhs.sortOrder < rhs.sortOrder
            }

        switch request.action {
        case .status:
            return .status(currentStatus)

        case .listDestinations:
            var infos: [AgentDestinationInfo] = []
            infos.reserveCapacity(enabledDestinations.count)
            for dest in enabledDestinations {
                let supportsImages = await host.adapterSupportsImages(for: dest)
                infos.append(AgentDestinationResolver.destinationInfo(for: dest, supportsImages: supportsImages))
            }
            return .destinations(AgentListDestinationsResult(destinations: infos))

        case .suggestJikeTopics:
            let content = (request.params?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else {
                throw AgentBridgeError.invalidRequest("获取即刻推荐圈子需要提供非空正文 text。")
            }
            let target: DestinationConfig
            if let explicitDest = request.params?.destination?.trimmingCharacters(in: .whitespacesAndNewlines),
               !explicitDest.isEmpty {
                target = try AgentDestinationResolver.resolveSingle(query: explicitDest, in: allDestinations)
                guard target.kind == .jike else {
                    throw AgentBridgeError.invalidRequest("目标出口「\(target.name)」不是即刻出口。")
                }
            } else {
                target = try AgentDestinationResolver.resolveSingle(query: "jike", in: allDestinations)
            }
            let limit = max(1, min(20, request.params?.limit ?? 5))
            let topics = try await host.suggestJikeTopics(destination: target, content: content, limit: limit)
            return .jikeTopics(AgentSuggestJikeTopicsResult(topics: topics))

        case .previewXSplit:
            let text = request.params?.text ?? ""
            let counter = XTextCounter.count(text)
            let segments = XThreadSplitter.split(text)
            return .xSplit(
                AgentPreviewXSplitResult(
                    weightedLength: counter.weightedLength,
                    limit: counter.limit,
                    isOverLimit: counter.isOverLimit,
                    segmentCount: segments.count,
                    segments: segments
                )
            )

        case .publish:
            let text = request.params?.text ?? ""
            let imagePaths = try validateLocalImagePaths(request.params?.imagePaths ?? [])
            let hasContent = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !imagePaths.isEmpty
            guard hasContent else {
                throw AgentBridgeError.invalidRequest("正文 text 与图片 image_paths 不能同时为空。")
            }
            let rawQueries = request.params?.destinations ?? []
            let targets = try AgentDestinationResolver.resolve(queries: rawQueries, in: allDestinations)
            guard !targets.isEmpty else {
                throw AgentBridgeError.invalidRequest("publish 请求至少需要指定一个目标出口 destinations。")
            }

            let mode = request.params?.mode ?? .auto
            let decision = AgentPolicyEvaluator.evaluate(
                policy: currentStatus.publishPolicy,
                mode: mode,
                targets: targets
            )
            let topicID = normalizedOptionalString(request.params?.jikeTopicID)

            switch decision {
            case .stageInPanel:
                let staged = try await host.stageDraft(
                    text: text,
                    imagePaths: imagePaths,
                    targets: targets,
                    jikeTopicID: topicID
                )
                return .publish(
                    AgentPublishResult(
                        outcome: .stagedInPanel,
                        results: [],
                        retryItemID: nil,
                        message: "已按策略预填至 Dandrift 悬浮窗（\(staged.destinationIDs.count) 个出口），请在浮窗中确认发送。"
                    )
                )

            case .directPublish:
                let summary = try await host.publish(
                    text: text,
                    imagePaths: imagePaths,
                    targets: targets,
                    jikeTopicID: topicID
                )
                return .publish(
                    Self.buildPublishResult(
                        from: summary,
                        targets: targets
                    )
                )
            }

        case .stageDraft:
            let text = request.params?.text ?? ""
            let imagePaths = try validateLocalImagePaths(request.params?.imagePaths ?? [])
            let hasContent = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !imagePaths.isEmpty
            guard hasContent else {
                throw AgentBridgeError.invalidRequest("正文 text 与图片 image_paths 不能同时为空。")
            }
            let rawQueries = request.params?.destinations ?? []
            let targets: [DestinationConfig]?
            if rawQueries.isEmpty {
                targets = nil
            } else {
                let resolved = try AgentDestinationResolver.resolve(queries: rawQueries, in: allDestinations)
                targets = resolved.isEmpty ? nil : resolved
            }
            let topicID = normalizedOptionalString(request.params?.jikeTopicID)
            let staged = try await host.stageDraft(
                text: text,
                imagePaths: imagePaths,
                targets: targets,
                jikeTopicID: topicID
            )
            return .stageDraft(staged)

        case .listRetries:
            let items = try await host.listRetries()
            let summaries = items.map { item in
                AgentRetryItemSummary(
                    id: item.id.uuidString,
                    textPreview: Self.truncatedTextPreview(item.payload.text),
                    imageCount: item.payload.images.count,
                    jikeTopicID: item.payload.jikeTopicID,
                    createdAt: item.createdAt,
                    retryCount: item.retryCount,
                    failedDestinations: item.failedDestinations.map { failed in
                        AgentFailedDestinationSummary(
                            destinationID: failed.destinationID.uuidString,
                            destinationName: failed.destinationName,
                            errorMessage: failed.errorMessage,
                            failedAt: failed.failedAt
                        )
                    }
                )
            }
            return .retries(AgentListRetriesResult(items: summaries))

        case .retryFailed:
            guard let rawID = normalizedOptionalString(request.params?.itemID),
                  let itemUUID = UUID(uuidString: rawID) else {
                throw AgentBridgeError.invalidRequest("retry_failed 需要提供有效的待重试条目 UUID item_id。")
            }
            let summary = try await host.retryFailed(itemID: itemUUID)
            let targetMap = Dictionary(uniqueKeysWithValues: allDestinations.map { ($0.id, $0) })
            let outcomes = Self.buildOutcomes(from: summary.results, destinationLookup: targetMap)
            return .retry(
                AgentRetryResult(
                    itemID: itemUUID.uuidString,
                    resolved: summary.pendingRetryItem == nil,
                    results: outcomes,
                    retryItemID: summary.pendingRetryItem?.id.uuidString
                )
            )
        }
    }

    private func validateLocalImagePaths(_ rawPaths: [String]) throws -> [String] {
        let fileManager = FileManager.default
        var validated: [String] = []
        var seen = Set<String>()

        for raw in rawPaths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                continue
            }
            let expanded = (trimmed as NSString).expandingTildeInPath
            let standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: standardized, isDirectory: &isDir),
                  !isDir.boolValue,
                  fileManager.isReadableFile(atPath: standardized) else {
                throw AgentBridgeError.invalidRequest("图片文件不存在或不可读：\(trimmed)")
            }
            if seen.insert(standardized).inserted {
                validated.append(standardized)
            }
        }
        return validated
    }

    private func normalizedOptionalString(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func buildPublishResult(
        from summary: PublishExecutionSummary,
        targets: [DestinationConfig]
    ) -> AgentPublishResult {
        let targetMap = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0) })
        let orderedIDs = targets.map(\.id)
        let outcomes = buildOutcomes(from: summary.results, orderedIDs: orderedIDs, destinationLookup: targetMap)

        let successCount = outcomes.filter { $0.status != .failed }.count
        let failCount = outcomes.filter { $0.status == .failed }.count

        let outcomeType: AgentPublishOutcomeType
        if failCount == 0 {
            outcomeType = .published
        } else if successCount > 0 {
            outcomeType = .partialFailure
        } else {
            outcomeType = .failed
        }

        return AgentPublishResult(
            outcome: outcomeType,
            results: outcomes,
            retryItemID: summary.pendingRetryItem?.id.uuidString,
            message: nil
        )
    }

    private static func buildOutcomes(
        from results: [UUID: Result<PublishReceipt, AdapterError>],
        orderedIDs: [UUID]? = nil,
        destinationLookup: [UUID: DestinationConfig]
    ) -> [AgentDestinationOutcome] {
        let keys = orderedIDs ?? Array(results.keys).sorted { $0.uuidString < $1.uuidString }
        var outcomes: [AgentDestinationOutcome] = []
        outcomes.reserveCapacity(keys.count)

        for destID in keys {
            guard let result = results[destID] else {
                continue
            }
            let dest = destinationLookup[destID]
            let destName = dest?.name ?? "未知出口"
            let kind = dest?.kind ?? .customWebhook
            let isPublic = dest?.isPublicChannel ?? false

            switch result {
            case let .success(receipt):
                switch receipt.status {
                case let .published(remoteURL):
                    outcomes.append(
                        AgentDestinationOutcome(
                            destinationID: destID.uuidString,
                            destinationName: destName,
                            kind: kind,
                            isPublicChannel: isPublic,
                            status: .published,
                            remoteURL: remoteURL?.absoluteString,
                            message: nil,
                            detail: receipt.detail
                        )
                    )
                case let .handedOff(message):
                    outcomes.append(
                        AgentDestinationOutcome(
                            destinationID: destID.uuidString,
                            destinationName: destName,
                            kind: kind,
                            isPublicChannel: isPublic,
                            status: .handedOff,
                            remoteURL: nil,
                            message: message,
                            detail: receipt.detail
                        )
                    )
                case let .warning(message):
                    outcomes.append(
                        AgentDestinationOutcome(
                            destinationID: destID.uuidString,
                            destinationName: destName,
                            kind: kind,
                            isPublicChannel: isPublic,
                            status: .warning,
                            remoteURL: nil,
                            message: message,
                            detail: receipt.detail
                        )
                    )
                }
            case let .failure(error):
                outcomes.append(
                    AgentDestinationOutcome(
                        destinationID: destID.uuidString,
                        destinationName: destName,
                        kind: kind,
                        isPublicChannel: isPublic,
                        status: .failed,
                        remoteURL: nil,
                        message: error.errorDescription ?? error.localizedDescription,
                        detail: nil
                    )
                )
            }
        }
        return outcomes
    }

    private static func truncatedTextPreview(_ text: String, maxChars: Int = 120) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.count <= maxChars {
            return collapsed
        }
        return String(collapsed.prefix(maxChars)) + "…"
    }
}
