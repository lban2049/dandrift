import Foundation

/// 基于系统 `URLSession` 的 `HTTPTransport` 默认实现。
///
/// 默认将请求超时与资源超时均设为 `30` 秒，并将 `URLError.timedOut` 映射为 `AdapterError.networkTimeout`。
public final class URLSessionHTTPTransport: HTTPTransport, @unchecked Sendable {
    /// 默认单次请求及资源总超时时间（秒）。
    public static let defaultTimeoutInterval: TimeInterval = 30

    /// 底层使用的 `URLSession` 实例。
    public let session: URLSession

    /// 使用默认临时会话配置创建一个传输实例（请求超时与资源超时均为 `30` 秒）。
    public convenience init(
        timeoutIntervalForRequest: TimeInterval = URLSessionHTTPTransport.defaultTimeoutInterval,
        timeoutIntervalForResource: TimeInterval = URLSessionHTTPTransport.defaultTimeoutInterval
    ) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeoutIntervalForRequest
        configuration.timeoutIntervalForResource = timeoutIntervalForResource
        configuration.waitsForConnectivity = false
        self.init(session: URLSession(configuration: configuration))
    }

    /// 使用注入的自定义 `URLSession` 实例初始化（适用于 `URLProtocol` 测试隔离）。
    public init(session: URLSession) {
        self.session = session
    }

    /// 发送 HTTP 请求并返回标准化响应数据；超时及非 HTTP 异常映射为 `AdapterError`。
    public func send(_ request: URLRequest) async throws -> HTTPResponseData {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AdapterError {
            throw error
        } catch let urlError as URLError {
            if urlError.code == .timedOut {
                throw AdapterError.networkTimeout
            }
            if urlError.code == .cancelled {
                throw CancellationError()
            }
            throw AdapterError.serverError(
                statusCode: -1,
                bodySnippet: "网络请求失败（URLError \(urlError.code.rawValue)）：\(urlError.localizedDescription)"
            )
        } catch {
            throw AdapterError.serverError(statusCode: -1, bodySnippet: error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AdapterError.serverError(statusCode: -1, bodySnippet: "收到非 HTTP 响应。")
        }

        var headers: [String: String] = [:]
        headers.reserveCapacity(httpResponse.allHeaderFields.count)
        for (key, value) in httpResponse.allHeaderFields {
            headers[String(describing: key)] = String(describing: value)
        }

        return HTTPResponseData(
            statusCode: httpResponse.statusCode,
            headers: headers,
            body: data
        )
    }
}
