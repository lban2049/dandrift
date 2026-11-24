import Foundation
import QuickRouteCore

/// 可编程配置返回状态与错误、并记录调用轨迹的 `DestinationAdapter` 测试替身。
final class MockDestinationAdapter: DestinationAdapter, @unchecked Sendable {
    typealias SendHandler = @Sendable (CapturePayload) async throws -> PublishReceipt

    let id: UUID
    let kind: DestinationKind
    let displayName: String
    let isPublicChannel: Bool
    let supportsImages: Bool

    private let lock = NSLock()
    private var validateError: Error?
    private var testConnectionResult: Result<String, Error> = .success("OK")
    private var sendResult: Result<PublishStatus, Error> = .success(.published(remoteURL: nil))
    private var sendHandler: SendHandler?
    private var dateProvider: any DateProviding

    private var recordedPayloads: [CapturePayload] = []
    private var _validateCallCount = 0
    private var _testConnectionCallCount = 0

    init(
        id: UUID = UUID(),
        kind: DestinationKind = .markdown,
        displayName: String = "Mock Destination",
        isPublicChannel: Bool = false,
        supportsImages: Bool = true,
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.isPublicChannel = isPublicChannel
        self.supportsImages = supportsImages
        self.dateProvider = dateProvider
    }

    var sendCallCount: Int {
        lock.withLock { recordedPayloads.count }
    }

    var receivedPayloads: [CapturePayload] {
        lock.withLock { recordedPayloads }
    }

    var validateCallCount: Int {
        lock.withLock { _validateCallCount }
    }

    var testConnectionCallCount: Int {
        lock.withLock { _testConnectionCallCount }
    }

    func setValidateError(_ error: Error?) {
        lock.withLock {
            validateError = error
        }
    }

    func setTestConnectionResult(_ result: Result<String, Error>) {
        lock.withLock {
            testConnectionResult = result
        }
    }

    func setSendStatus(_ status: PublishStatus) {
        lock.withLock {
            sendHandler = nil
            sendResult = .success(status)
        }
    }

    func setSendError(_ error: Error) {
        lock.withLock {
            sendHandler = nil
            sendResult = .failure(error)
        }
    }

    func setSendHandler(_ handler: SendHandler?) {
        lock.withLock {
            sendHandler = handler
        }
    }

    func validateConfiguration() throws {
        let error: Error? = lock.withLock {
            _validateCallCount += 1
            return validateError
        }
        if let error {
            throw error
        }
    }

    func testConnection() async throws -> String {
        let result: Result<String, Error> = lock.withLock {
            _testConnectionCallCount += 1
            return testConnectionResult
        }
        return try result.get()
    }

    func send(payload: CapturePayload) async throws -> PublishReceipt {
        let snapshot: (SendHandler?, Result<PublishStatus, Error>, Date) = lock.withLock {
            recordedPayloads.append(payload)
            return (sendHandler, sendResult, dateProvider.now)
        }

        if let handler = snapshot.0 {
            return try await handler(payload)
        }

        let status = try snapshot.1.get()
        return PublishReceipt(
            destinationID: id,
            status: status,
            finishedAt: snapshot.2
        )
    }
}
