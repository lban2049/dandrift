import Foundation
import QuickRouteCore

/// 线程安全的 `HTTPTransport` 测试替身，隔离真实网络请求并记录所有发出的 `URLRequest`。
final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    typealias RequestHandler = @Sendable (URLRequest) async throws -> HTTPResponseData

    private let lock = NSLock()
    private var queuedResults: [Result<HTTPResponseData, Error>] = []
    private var handler: RequestHandler?
    private var requests: [URLRequest] = []

    init(handler: RequestHandler? = nil) {
        self.handler = handler
    }

    /// 依次记录的请求列表。
    var recordedRequests: [URLRequest] {
        lock.withLock { requests }
    }

    /// 预置一条成功响应进入 FIFO 队列。
    func enqueue(response: HTTPResponseData) {
        lock.withLock {
            queuedResults.append(.success(response))
        }
    }

    /// 预置一条成功 JSON/文本响应进入 FIFO 队列。
    func enqueue(
        statusCode: Int,
        headers: [String: String] = [:],
        bodyString: String = ""
    ) {
        enqueue(
            response: HTTPResponseData(
                statusCode: statusCode,
                headers: headers,
                body: Data(bodyString.utf8)
            )
        )
    }

    /// 预置一条错误进入 FIFO 队列。
    func enqueue(error: Error) {
        lock.withLock {
            queuedResults.append(.failure(error))
        }
    }

    /// 设置兜底响应闭包（当响应队列为空时调用）。
    func setHandler(_ handler: RequestHandler?) {
        lock.withLock {
            self.handler = handler
        }
    }

    /// 清空已记录请求与预设响应队列。
    func reset() {
        lock.withLock {
            requests.removeAll()
            queuedResults.removeAll()
            handler = nil
        }
    }

    func send(_ request: URLRequest) async throws -> HTTPResponseData {
        let nextAction: (Result<HTTPResponseData, Error>?, RequestHandler?) = lock.withLock {
            requests.append(request)
            let queued = queuedResults.isEmpty ? nil : queuedResults.removeFirst()
            return (queued, handler)
        }

        if let queued = nextAction.0 {
            return try queued.get()
        }
        if let activeHandler = nextAction.1 {
            return try await activeHandler(request)
        }
        throw AdapterError.serverError(statusCode: 500, bodySnippet: "MockHTTPTransport has no stubbed response")
    }
}
