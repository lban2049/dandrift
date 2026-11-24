import Foundation

/// HTTP 响应基础数据结构。
public struct HTTPResponseData: Equatable, Sendable {
    /// HTTP 响应状态码。
    public let statusCode: Int

    /// 响应头字典。
    public let headers: [String: String]

    /// 响应体原始字节数据。
    public let body: Data

    /// 创建一个 HTTP 响应数据实例。
    public init(
        statusCode: Int,
        headers: [String: String] = [:],
        body: Data = Data()
    ) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }
}

/// 网络请求传输抽象协议，用于在单测中注入 Mock 实现并隔离真实外网。
public protocol HTTPTransport: Sendable {
    /// 发送一条 HTTP 请求并返回响应数据。
    func send(_ request: URLRequest) async throws -> HTTPResponseData
}
