import Foundation
import QuickRouteCore

/// 将 `AgentBridgeHost` 桥接到运行中 `AppController` 单一宿主的适配器。
struct AppAgentBridgeHost: AgentBridgeHost, @unchecked Sendable {
    private weak var controller: AppController?

    init(controller: AppController) {
        self.controller = controller
    }

    func status() async -> AgentStatusResult {
        await MainActor.run {
            guard let controller else {
                return AgentStatusResult(
                    environment: QuickRouteEnvironment.current == .release ? "release" : "dev",
                    appVersion: QuickRouteCoreInfo.version,
                    isEnabled: false,
                    publishPolicy: .directPrivateStagePublic,
                    socketPath: QuickRouteEnvironment.current.agentSocketURL().path
                )
            }
            return AgentStatusResult(
                environment: controller.environment == .release ? "release" : "dev",
                appVersion: QuickRouteCoreInfo.version,
                isEnabled: controller.appSettings.agentAccess.isEnabled,
                publishPolicy: controller.appSettings.agentAccess.publishPolicy,
                socketPath: controller.agentSocketPath
            )
        }
    }

    func listDestinations() async -> [DestinationConfig] {
        await MainActor.run {
            controller?.destinations ?? []
        }
    }

    func adapterSupportsImages(for destination: DestinationConfig) async -> Bool {
        await MainActor.run {
            controller?.adapterRegistry.makeAdapter(for: destination)?.supportsImages ?? false
        }
    }

    func suggestJikeTopics(
        destination: DestinationConfig,
        content: String,
        limit: Int
    ) async throws -> [JikeTopicOption] {
        guard let controller else {
            throw AgentBridgeError.executionFailed("主应用尚未就绪。")
        }
        return try await controller.fetchJikeDraftSuggestions(
            for: destination,
            content: content,
            limit: limit
        )
    }

    func publish(
        text: String,
        imagePaths: [String],
        targets: [DestinationConfig],
        jikeTopicID: String?
    ) async throws -> PublishExecutionSummary {
        guard let controller else {
            throw AgentBridgeError.executionFailed("主应用尚未就绪。")
        }
        return try await controller.publishFromAgent(
            text: text,
            imagePaths: imagePaths,
            targets: targets,
            jikeTopicID: jikeTopicID
        )
    }

    func stageDraft(
        text: String,
        imagePaths: [String],
        targets: [DestinationConfig]?,
        jikeTopicID: String?
    ) async throws -> AgentStageDraftResult {
        guard let controller else {
            throw AgentBridgeError.executionFailed("主应用尚未就绪。")
        }
        return try await controller.stageDraftFromAgent(
            text: text,
            imagePaths: imagePaths,
            targets: targets,
            jikeTopicID: jikeTopicID
        )
    }

    func listRetries() async throws -> [PendingRetryItem] {
        guard let controller else {
            throw AgentBridgeError.executionFailed("主应用尚未就绪。")
        }
        return try await controller.retryQueueStore.loadRetryItems()
    }

    func retryFailed(itemID: UUID) async throws -> PublishExecutionSummary {
        guard let controller else {
            throw AgentBridgeError.executionFailed("主应用尚未就绪。")
        }
        return try await controller.retryFromAgent(itemID: itemID)
    }
}

/// 管理主 App Unix Domain Socket 服务端的生命周期控制器。
@MainActor
final class AgentSocketController {
    private var server: AgentSocketServer?

    func sync(
        isEnabled: Bool,
        socketURL: URL,
        controller: AppController
    ) -> (isRunning: Bool, errorMessage: String?) {
        guard isEnabled else {
            stop()
            return (false, nil)
        }

        if let existing = server, existing.isListening, existing.socketURL == socketURL {
            return (true, nil)
        }

        stop()
        let router = AgentBridgeRouter(host: AppAgentBridgeHost(controller: controller))
        let newServer = AgentSocketServer(socketURL: socketURL) { request in
            await router.handle(request)
        }

        do {
            try newServer.start()
            self.server = newServer
            return (true, nil)
        } catch {
            self.server = nil
            return (false, error.localizedDescription)
        }
    }

    func stop() {
        server?.stop()
        server = nil
    }
}
