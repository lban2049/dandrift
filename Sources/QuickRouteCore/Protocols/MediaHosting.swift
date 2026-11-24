import Foundation

/// 图床上传扩展协议。
///
/// P0 默认注入 `NoopMediaHost`；P1 可接入 S3/R2 兼容实现，单测可注入 Mock 验证转链逻辑。
public protocol MediaHosting: Sendable {
    /// 当前图床服务是否已配置可用。
    var isConfigured: Bool { get }

    /// 上传本地图片文件并返回可公开访问的 URL。
    func uploadImage(at fileURL: URL, mimeType: String) async throws -> URL
}

/// P0 默认空图床实现，明确标识未配置外部图床。
public struct NoopMediaHost: MediaHosting {
    /// 创建空图床占位实现。
    public init() {}

    /// 恒为 `false`。
    public var isConfigured: Bool {
        false
    }

    /// 始终抛出配置无效错误，提示尚未配置外部图床服务。
    public func uploadImage(at fileURL: URL, mimeType: String) async throws -> URL {
        throw AdapterError.invalidConfiguration(reason: "未配置外部图床服务")
    }
}
