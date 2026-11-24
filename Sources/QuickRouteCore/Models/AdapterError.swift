import Foundation

/// QuickRoute 标准化适配器与调度错误体系。
public enum AdapterError: Error, Equatable, Sendable, LocalizedError {
    /// 未选择任何目标出口。
    case noDestinationSelected
    /// 载荷正文与图片均为空。
    case emptyPayload
    /// 出口配置不合法或不完整。
    case invalidConfiguration(reason: String)
    /// Keychain 中缺少所需凭据（仅携带键名，绝不携带秘钥原文）。
    case missingCredential(key: String)
    /// 身份鉴权失败或 Token 已失效。
    case unauthorized(message: String)
    /// 触发目标平台限流。
    case rateLimited(retryAfterSeconds: Int?, message: String)
    /// 网络请求超时。
    case networkTimeout
    /// 远端服务返回非预期状态码或错误响应（严禁包含敏感请求头或 Token）。
    case serverError(statusCode: Int, bodySnippet: String)
    /// 媒体文件上传失败。
    case mediaUploadFailed(reason: String)
    /// 半自动外部移交失败（如无法打开目标网页或写入剪贴板）。
    case handoffFailed(reason: String)
    /// 本地文件系统读写异常。
    case fileSystemError(reason: String)
    /// 请求体或文本编码异常。
    case encodingError(reason: String)

    /// 标明是否适合在待重试队列保留并允许一键重试。
    public var isRetryable: Bool {
        switch self {
        case .networkTimeout, .rateLimited, .serverError, .mediaUploadFailed, .handoffFailed, .unauthorized:
            return true
        case .noDestinationSelected, .emptyPayload, .invalidConfiguration, .missingCredential, .fileSystemError, .encodingError:
            return false
        }
    }

    /// 面向用户的安全错误描述（不包含敏感凭据原文）。
    public var errorDescription: String? {
        switch self {
        case .noDestinationSelected:
            return "请至少选择一个目标出口。"
        case .emptyPayload:
            return "内容为空，请输入文字或附加图片后再发送。"
        case let .invalidConfiguration(reason):
            return "配置无效：\(reason)"
        case let .missingCredential(key):
            return "缺少必需凭据（键名：\(key)），请先在设置中完成配置。"
        case let .unauthorized(message):
            return "授权失败或已过期：\(message)"
        case let .rateLimited(retryAfterSeconds, message):
            if let retryAfterSeconds {
                return "请求过于频繁（建议 \(retryAfterSeconds) 秒后重试）：\(message)"
            }
            return "请求过于频繁：\(message)"
        case .networkTimeout:
            return "网络请求超时，请检查网络连接后重试。"
        case let .serverError(statusCode, bodySnippet):
            let trimmed = bodySnippet.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "服务返回异常状态码 HTTP \(statusCode)。"
            }
            return "服务返回异常（HTTP \(statusCode)）：\(trimmed)"
        case let .mediaUploadFailed(reason):
            return "图片上传失败：\(reason)"
        case let .handoffFailed(reason):
            return "外部移交失败：\(reason)"
        case let .fileSystemError(reason):
            return "文件读写失败：\(reason)"
        case let .encodingError(reason):
            return "数据编码失败：\(reason)"
        }
    }
}
