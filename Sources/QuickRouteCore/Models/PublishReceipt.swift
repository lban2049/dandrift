import Foundation

/// 单个出口的发送回执状态。
public enum PublishStatus: Codable, Equatable, Sendable {
    /// 已直接成功发布（可选携带目标直达链接）。
    case published(remoteURL: URL?)
    /// 已移交半自动出口（如即刻剪贴板+网页、X intent 兜底）。
    case handedOff(message: String)
    /// 已发送但伴随降级或注意事项提示（如 flomo P0 仅发文字）。
    case warning(message: String)
}

/// 单个出口执行成功后的回执记录。
public struct PublishReceipt: Codable, Equatable, Sendable {
    /// 对应目标出口 ID。
    public let destinationID: UUID

    /// 发送结果状态。
    public let status: PublishStatus

    /// 完成时间戳。
    public let finishedAt: Date

    /// 可选附加摘要（如超长正文自动拆分为 N 条 Thread 发布的说明）。
    public let detail: String?

    /// 创建一条发送回执。
    public init(
        destinationID: UUID,
        status: PublishStatus,
        finishedAt: Date = Date(),
        detail: String? = nil
    ) {
        self.destinationID = destinationID
        self.status = status
        self.finishedAt = finishedAt
        self.detail = detail
    }
}

/// `QueuePopover` 底部展示的最近回执记录（仅内存保留，上限 10 条，不存正文）。
public struct RecentReceiptRecord: Identifiable, Equatable, Sendable {
    /// 记录唯一标识。
    public let id: UUID

    /// 对应目标出口 ID。
    public let destinationID: UUID

    /// 目标出口显示名称。
    public let destinationName: String

    /// 发送结果状态。
    public let status: PublishStatus

    /// 完成时间戳。
    public let finishedAt: Date

    /// 可选附加摘要（如自动拆分为 N 条 Thread 发布的说明）。
    public let detail: String?

    /// 创建一条内存态最近回执记录。
    public init(
        id: UUID = UUID(),
        destinationID: UUID,
        destinationName: String,
        status: PublishStatus,
        finishedAt: Date = Date(),
        detail: String? = nil
    ) {
        self.id = id
        self.destinationID = destinationID
        self.destinationName = destinationName
        self.status = status
        self.finishedAt = finishedAt
        self.detail = detail
    }
}
