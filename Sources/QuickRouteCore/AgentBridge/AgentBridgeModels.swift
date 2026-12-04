import Foundation

/// 本地 Agent 桥接协议支持的操作动作枚举。
public enum AgentBridgeAction: String, Codable, CaseIterable, Sendable {
    case status
    case listDestinations = "list_destinations"
    case suggestJikeTopics = "suggest_jike_topics"
    case previewXSplit = "preview_x_split"
    case publish
    case stageDraft = "stage_draft"
    case listRetries = "list_retries"
    case retryFailed = "retry_failed"
}

/// Agent 发布请求模式。
public enum AgentPublishMode: String, Codable, CaseIterable, Sendable {
    /// 遵循用户设置页配置的 `AgentPublishPolicy`（默认）。
    case auto
    /// 强制预填至 `CapturePanel` 弹出由用户确认。
    case stage
}

/// 本地 Agent 桥接请求参数载体。
public struct AgentBridgeParams: Codable, Equatable, Sendable {
    public var text: String?
    public var destination: String?
    public var destinations: [String]?
    public var imagePaths: [String]?
    public var jikeTopicID: String?
    public var mode: AgentPublishMode?
    public var limit: Int?
    public var itemID: String?

    private enum CodingKeys: String, CodingKey {
        case text
        case destination
        case destinations
        case imagePaths = "image_paths"
        case jikeTopicID = "jike_topic_id"
        case mode
        case limit
        case itemID = "item_id"
    }

    public init(
        text: String? = nil,
        destination: String? = nil,
        destinations: [String]? = nil,
        imagePaths: [String]? = nil,
        jikeTopicID: String? = nil,
        mode: AgentPublishMode? = nil,
        limit: Int? = nil,
        itemID: String? = nil
    ) {
        self.text = text
        self.destination = destination
        self.destinations = destinations
        self.imagePaths = imagePaths
        self.jikeTopicID = jikeTopicID
        self.mode = mode
        self.limit = limit
        self.itemID = itemID
    }
}

/// 通过 Unix Domain Socket NDJSON 帧传输的请求模型。
public struct AgentBridgeRequest: Codable, Equatable, Sendable {
    public let id: String
    public let action: AgentBridgeAction
    public let params: AgentBridgeParams?

    public init(
        id: String = UUID().uuidString,
        action: AgentBridgeAction,
        params: AgentBridgeParams? = nil
    ) {
        self.id = id
        self.action = action
        self.params = params
    }
}

/// 标准化且严格脱敏的桥接错误模型。
public struct AgentBridgeError: Error, Codable, Equatable, Sendable, LocalizedError {
    public let code: String
    public let message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    public var errorDescription: String? {
        message
    }

    public static func disabled() -> AgentBridgeError {
        AgentBridgeError(
            code: "disabled",
            message: "本地 Agent 接入未开启，请在 Dandrift 设置 → 本地 Agent 接入中打开开关。"
        )
    }

    public static func invalidRequest(_ message: String) -> AgentBridgeError {
        AgentBridgeError(code: "invalid_request", message: message)
    }

    public static func destinationNotFound(_ query: String) -> AgentBridgeError {
        AgentBridgeError(code: "destination_not_found", message: "未找到目标出口「\(query)」。")
    }

    public static func destinationDisabled(_ name: String) -> AgentBridgeError {
        AgentBridgeError(
            code: "destination_disabled",
            message: "目标出口「\(name)」已停用，请先在 Dandrift 设置中启用。"
        )
    }

    public static func ambiguousDestination(_ message: String) -> AgentBridgeError {
        AgentBridgeError(code: "ambiguous_destination", message: message)
    }

    public static func draftConflict() -> AgentBridgeError {
        AgentBridgeError(
            code: "draft_conflict",
            message: "捕捉悬浮窗当前已有未提交的草稿，请先在浮窗中发送或按 Esc 丢弃后再试。"
        )
    }

    public static func notFound(_ message: String) -> AgentBridgeError {
        AgentBridgeError(code: "not_found", message: message)
    }

    public static func executionFailed(_ message: String) -> AgentBridgeError {
        AgentBridgeError(code: "execution_failed", message: message)
    }

    public static func connectionFailed(_ message: String) -> AgentBridgeError {
        AgentBridgeError(code: "connection_failed", message: message)
    }
}

/// `status` 动作返回的宿主运行状态。
public struct AgentStatusResult: Codable, Equatable, Sendable {
    public let environment: String
    public let appVersion: String
    public let isEnabled: Bool
    public let publishPolicy: AgentPublishPolicy
    public let socketPath: String

    private enum CodingKeys: String, CodingKey {
        case environment
        case appVersion = "app_version"
        case isEnabled = "is_enabled"
        case publishPolicy = "publish_policy"
        case socketPath = "socket_path"
    }

    public init(
        environment: String,
        appVersion: String,
        isEnabled: Bool,
        publishPolicy: AgentPublishPolicy,
        socketPath: String
    ) {
        self.environment = environment
        self.appVersion = appVersion
        self.isEnabled = isEnabled
        self.publishPolicy = publishPolicy
        self.socketPath = socketPath
    }
}

/// 单个已启用出口的脱敏能力摘要（绝不包含 Keychain 键、密钥或敏感 URL）。
public struct AgentDestinationInfo: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let kind: DestinationKind
    public let isPublicChannel: Bool
    public let supportsImages: Bool
    public let modeSummary: String
    public let defaultJikeTopicID: String?
    public let defaultJikeTopicName: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case kind
        case isPublicChannel = "is_public_channel"
        case supportsImages = "supports_images"
        case modeSummary = "mode_summary"
        case defaultJikeTopicID = "default_jike_topic_id"
        case defaultJikeTopicName = "default_jike_topic_name"
    }

    public init(
        id: String,
        name: String,
        kind: DestinationKind,
        isPublicChannel: Bool,
        supportsImages: Bool,
        modeSummary: String,
        defaultJikeTopicID: String? = nil,
        defaultJikeTopicName: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isPublicChannel = isPublicChannel
        self.supportsImages = supportsImages
        self.modeSummary = modeSummary
        self.defaultJikeTopicID = defaultJikeTopicID
        self.defaultJikeTopicName = defaultJikeTopicName
    }
}

/// `list_destinations` 返回结构。
public struct AgentListDestinationsResult: Codable, Equatable, Sendable {
    public let destinations: [AgentDestinationInfo]

    public init(destinations: [AgentDestinationInfo]) {
        self.destinations = destinations
    }
}

/// `suggest_jike_topics` 返回结构。
public struct AgentSuggestJikeTopicsResult: Codable, Equatable, Sendable {
    public let topics: [JikeTopicOption]

    public init(topics: [JikeTopicOption]) {
        self.topics = topics
    }
}

/// `preview_x_split` 返回结构。
public struct AgentPreviewXSplitResult: Codable, Equatable, Sendable {
    public let weightedLength: Int
    public let limit: Int
    public let isOverLimit: Bool
    public let segmentCount: Int
    public let segments: [String]

    private enum CodingKeys: String, CodingKey {
        case weightedLength = "weighted_length"
        case limit
        case isOverLimit = "is_over_limit"
        case segmentCount = "segment_count"
        case segments
    }

    public init(
        weightedLength: Int,
        limit: Int,
        isOverLimit: Bool,
        segmentCount: Int,
        segments: [String]
    ) {
        self.weightedLength = weightedLength
        self.limit = limit
        self.isOverLimit = isOverLimit
        self.segmentCount = segmentCount
        self.segments = segments
    }
}

/// 单个目标出口执行状态枚举。
public enum AgentDestinationOutcomeStatus: String, Codable, Sendable {
    case published
    case handedOff = "handed_off"
    case warning
    case failed
}

/// 单个目标出口的执行结果摘要。
public struct AgentDestinationOutcome: Codable, Equatable, Sendable {
    public let destinationID: String
    public let destinationName: String
    public let kind: DestinationKind
    public let isPublicChannel: Bool
    public let status: AgentDestinationOutcomeStatus
    public let remoteURL: String?
    public let message: String?
    public let detail: String?

    private enum CodingKeys: String, CodingKey {
        case destinationID = "destination_id"
        case destinationName = "destination_name"
        case kind
        case isPublicChannel = "is_public_channel"
        case status
        case remoteURL = "remote_url"
        case message
        case detail
    }

    public init(
        destinationID: String,
        destinationName: String,
        kind: DestinationKind,
        isPublicChannel: Bool,
        status: AgentDestinationOutcomeStatus,
        remoteURL: String? = nil,
        message: String? = nil,
        detail: String? = nil
    ) {
        self.destinationID = destinationID
        self.destinationName = destinationName
        self.kind = kind
        self.isPublicChannel = isPublicChannel
        self.status = status
        self.remoteURL = remoteURL
        self.message = message
        self.detail = detail
    }
}

/// `publish` 请求的整体结果分类。
public enum AgentPublishOutcomeType: String, Codable, Sendable {
    case published
    case partialFailure = "partial_failure"
    case failed
    case stagedInPanel = "staged_in_panel"
}

/// `publish` 返回结构。
public struct AgentPublishResult: Codable, Equatable, Sendable {
    public let outcome: AgentPublishOutcomeType
    public let results: [AgentDestinationOutcome]
    public let retryItemID: String?
    public let message: String?

    private enum CodingKeys: String, CodingKey {
        case outcome
        case results
        case retryItemID = "retry_item_id"
        case message
    }

    public init(
        outcome: AgentPublishOutcomeType,
        results: [AgentDestinationOutcome],
        retryItemID: String? = nil,
        message: String? = nil
    ) {
        self.outcome = outcome
        self.results = results
        self.retryItemID = retryItemID
        self.message = message
    }
}

/// `stage_draft` 返回结构。
public struct AgentStageDraftResult: Codable, Equatable, Sendable {
    public let outcome: String
    public let destinationIDs: [String]
    public let imageCount: Int
    public let jikeTopicID: String?

    private enum CodingKeys: String, CodingKey {
        case outcome
        case destinationIDs = "destination_ids"
        case imageCount = "image_count"
        case jikeTopicID = "jike_topic_id"
    }

    public init(
        outcome: String = "staged_in_panel",
        destinationIDs: [String],
        imageCount: Int,
        jikeTopicID: String? = nil
    ) {
        self.outcome = outcome
        self.destinationIDs = destinationIDs
        self.imageCount = imageCount
        self.jikeTopicID = jikeTopicID
    }
}

/// 失败待重试出口脱敏摘要。
public struct AgentFailedDestinationSummary: Codable, Equatable, Sendable {
    public let destinationID: String
    public let destinationName: String
    public let errorMessage: String
    public let failedAt: Date

    private enum CodingKeys: String, CodingKey {
        case destinationID = "destination_id"
        case destinationName = "destination_name"
        case errorMessage = "error_message"
        case failedAt = "failed_at"
    }

    public init(
        destinationID: String,
        destinationName: String,
        errorMessage: String,
        failedAt: Date
    ) {
        self.destinationID = destinationID
        self.destinationName = destinationName
        self.errorMessage = errorMessage
        self.failedAt = failedAt
    }
}

/// 待重试条目脱敏摘要。
public struct AgentRetryItemSummary: Codable, Equatable, Sendable {
    public let id: String
    public let textPreview: String
    public let imageCount: Int
    public let jikeTopicID: String?
    public let createdAt: Date
    public let retryCount: Int
    public let failedDestinations: [AgentFailedDestinationSummary]

    private enum CodingKeys: String, CodingKey {
        case id
        case textPreview = "text_preview"
        case imageCount = "image_count"
        case jikeTopicID = "jike_topic_id"
        case createdAt = "created_at"
        case retryCount = "retry_count"
        case failedDestinations = "failed_destinations"
    }

    public init(
        id: String,
        textPreview: String,
        imageCount: Int,
        jikeTopicID: String? = nil,
        createdAt: Date,
        retryCount: Int,
        failedDestinations: [AgentFailedDestinationSummary]
    ) {
        self.id = id
        self.textPreview = textPreview
        self.imageCount = imageCount
        self.jikeTopicID = jikeTopicID
        self.createdAt = createdAt
        self.retryCount = retryCount
        self.failedDestinations = failedDestinations
    }
}

/// `list_retries` 返回结构。
public struct AgentListRetriesResult: Codable, Equatable, Sendable {
    public let items: [AgentRetryItemSummary]

    public init(items: [AgentRetryItemSummary]) {
        self.items = items
    }
}

/// `retry_failed` 返回结构。
public struct AgentRetryResult: Codable, Equatable, Sendable {
    public let itemID: String
    public let resolved: Bool
    public let results: [AgentDestinationOutcome]
    public let retryItemID: String?

    private enum CodingKeys: String, CodingKey {
        case itemID = "item_id"
        case resolved
        case results
        case retryItemID = "retry_item_id"
    }

    public init(
        itemID: String,
        resolved: Bool,
        results: [AgentDestinationOutcome],
        retryItemID: String? = nil
    ) {
        self.itemID = itemID
        self.resolved = resolved
        self.results = results
        self.retryItemID = retryItemID
    }
}

/// 强类型桥接响应负载联合体。
public enum AgentBridgeResult: Equatable, Sendable {
    case status(AgentStatusResult)
    case destinations(AgentListDestinationsResult)
    case jikeTopics(AgentSuggestJikeTopicsResult)
    case xSplit(AgentPreviewXSplitResult)
    case publish(AgentPublishResult)
    case stageDraft(AgentStageDraftResult)
    case retries(AgentListRetriesResult)
    case retry(AgentRetryResult)

    func encodeResult(into encoder: Encoder) throws {
        switch self {
        case let .status(value):
            try value.encode(to: encoder)
        case let .destinations(value):
            try value.encode(to: encoder)
        case let .jikeTopics(value):
            try value.encode(to: encoder)
        case let .xSplit(value):
            try value.encode(to: encoder)
        case let .publish(value):
            try value.encode(to: encoder)
        case let .stageDraft(value):
            try value.encode(to: encoder)
        case let .retries(value):
            try value.encode(to: encoder)
        case let .retry(value):
            try value.encode(to: encoder)
        }
    }

    static func decodeResult(for action: AgentBridgeAction, from decoder: Decoder) throws -> AgentBridgeResult {
        switch action {
        case .status:
            return .status(try AgentStatusResult(from: decoder))
        case .listDestinations:
            return .destinations(try AgentListDestinationsResult(from: decoder))
        case .suggestJikeTopics:
            return .jikeTopics(try AgentSuggestJikeTopicsResult(from: decoder))
        case .previewXSplit:
            return .xSplit(try AgentPreviewXSplitResult(from: decoder))
        case .publish:
            return .publish(try AgentPublishResult(from: decoder))
        case .stageDraft:
            return .stageDraft(try AgentStageDraftResult(from: decoder))
        case .listRetries:
            return .retries(try AgentListRetriesResult(from: decoder))
        case .retryFailed:
            return .retry(try AgentRetryResult(from: decoder))
        }
    }
}

/// Unix Domain Socket NDJSON 响应帧。
public struct AgentBridgeResponse: Codable, Equatable, Sendable {
    public let id: String
    public let action: AgentBridgeAction?
    public let ok: Bool
    public let result: AgentBridgeResult?
    public let error: AgentBridgeError?

    private enum CodingKeys: String, CodingKey {
        case id
        case action
        case ok
        case result
        case error
    }

    public init(
        id: String,
        action: AgentBridgeAction? = nil,
        ok: Bool,
        result: AgentBridgeResult? = nil,
        error: AgentBridgeError? = nil
    ) {
        self.id = id
        self.action = action
        self.ok = ok
        self.result = result
        self.error = error
    }

    public static func success(
        id: String,
        action: AgentBridgeAction,
        result: AgentBridgeResult
    ) -> AgentBridgeResponse {
        AgentBridgeResponse(id: id, action: action, ok: true, result: result, error: nil)
    }

    public static func failure(
        id: String,
        action: AgentBridgeAction? = nil,
        error: AgentBridgeError
    ) -> AgentBridgeResponse {
        AgentBridgeResponse(id: id, action: action, ok: false, result: nil, error: error)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.action = try container.decodeIfPresent(AgentBridgeAction.self, forKey: .action)
        self.ok = try container.decode(Bool.self, forKey: .ok)
        self.error = try container.decodeIfPresent(AgentBridgeError.self, forKey: .error)

        if let action = self.action, container.contains(.result), try !container.decodeNil(forKey: .result) {
            let resultDecoder = try container.superDecoder(forKey: .result)
            self.result = try AgentBridgeResult.decodeResult(for: action, from: resultDecoder)
        } else {
            self.result = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(action, forKey: .action)
        try container.encode(ok, forKey: .ok)
        if let result {
            let resultEncoder = container.superEncoder(forKey: .result)
            try result.encodeResult(into: resultEncoder)
        }
        try container.encodeIfPresent(error, forKey: .error)
    }
}

/// 对底层 `AgentBridgeResult` 进行独立 JSON 编码的工具（用于 CLI `--json` 与 MCP 工具返回）。
public enum AgentBridgeJSONCoder: Sendable {
    public static func makeEncoder(prettyPrinted: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if prettyPrinted {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        } else {
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        }
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func encodeResult(_ result: AgentBridgeResult, prettyPrinted: Bool = false) throws -> Data {
        switch result {
        case let .status(value):
            return try makeEncoder(prettyPrinted: prettyPrinted).encode(value)
        case let .destinations(value):
            return try makeEncoder(prettyPrinted: prettyPrinted).encode(value)
        case let .jikeTopics(value):
            return try makeEncoder(prettyPrinted: prettyPrinted).encode(value)
        case let .xSplit(value):
            return try makeEncoder(prettyPrinted: prettyPrinted).encode(value)
        case let .publish(value):
            return try makeEncoder(prettyPrinted: prettyPrinted).encode(value)
        case let .stageDraft(value):
            return try makeEncoder(prettyPrinted: prettyPrinted).encode(value)
        case let .retries(value):
            return try makeEncoder(prettyPrinted: prettyPrinted).encode(value)
        case let .retry(value):
            return try makeEncoder(prettyPrinted: prettyPrinted).encode(value)
        }
    }
}
