import Foundation

/// 分发出口适配器统一协议。
///
/// 定义在 `QuickRouteCore` 中以供 `PublishCoordinator` 与 `QuickRouteAdapters` 共用，避免模块循环依赖。
public protocol DestinationAdapter: Sendable {
    /// 对应 `DestinationConfig` 实例的唯一标识。
    var id: UUID { get }

    /// 出口类型。
    var kind: DestinationKind { get }

    /// 用户可见出口名称。
    var displayName: String { get }

    /// 是否属于公域社交出口。
    var isPublicChannel: Bool { get }

    /// 当前配置是否支持图片附件直传或移交。
    var supportsImages: Bool { get }

    /// 校验当前配置与凭据完整性；配置异常时抛出明确 `AdapterError`。
    func validateConfiguration() throws

    /// 执行轻量连接或配置可用性检查，并返回状态说明文本。
    func testConnection() async throws -> String

    /// 将捕捉载荷发送至目标出口并返回发送回执。
    func send(payload: CapturePayload) async throws -> PublishReceipt
}
