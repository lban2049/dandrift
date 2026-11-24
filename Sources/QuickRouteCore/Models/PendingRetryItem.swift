import Foundation

/// 单个失败出口的错误快照，用于待重试队列展示与局部重试调度。
public struct FailedDestinationEntry: Codable, Equatable, Sendable {
    /// 失败目标出口 ID。
    public let destinationID: UUID

    /// 失败目标出口名称。
    public let destinationName: String

    /// 面向用户的脱敏错误摘要。
    public let errorMessage: String

    /// 本次失败发生时间。
    public let failedAt: Date

    /// 创建一条失败目标记录。
    public init(
        destinationID: UUID,
        destinationName: String,
        errorMessage: String,
        failedAt: Date = Date()
    ) {
        self.destinationID = destinationID
        self.destinationName = destinationName
        self.errorMessage = errorMessage
        self.failedAt = failedAt
    }
}

/// 持久化在本地失败队列中的待重试项。
public struct PendingRetryItem: Identifiable, Codable, Equatable, Sendable {
    /// 待重试项唯一标识。
    public let id: UUID

    /// 原始捕捉载荷（仅保留对应图片与文本用于重试）。
    public var payload: CapturePayload

    /// 本次发送中失败的目标出口列表（绝不包含已成功出口）。
    public var failedDestinations: [FailedDestinationEntry]

    /// 首次入队时间。
    public let createdAt: Date

    /// 已累计重试次数。
    public var retryCount: Int

    /// 创建一条待重试队列记录。
    public init(
        id: UUID = UUID(),
        payload: CapturePayload,
        failedDestinations: [FailedDestinationEntry],
        createdAt: Date = Date(),
        retryCount: Int = 0
    ) {
        self.id = id
        self.payload = payload
        self.failedDestinations = failedDestinations
        self.createdAt = createdAt
        self.retryCount = retryCount
    }
}
