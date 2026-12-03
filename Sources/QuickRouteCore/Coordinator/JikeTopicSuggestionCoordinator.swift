import Foundation

/// 负责即刻推荐圈子的防抖调度、已选圈子屏蔽、并发代际隔离与迟到响应丢弃的纯 Swift 协调器。
///
/// 设计边界：
/// - 隶属 `QuickRouteCore`，不依赖 AppKit 或 SwiftUI，可通过注入拉取闭包进行确定性异步单元测试。
/// - 仅在 `CapturePanelState.shouldFetchJikeTopicSuggestions` 为 `true`
///   （面板未关闭、处于 `.editing`、已勾选直发即刻且尚未选中任何圈子）时拉取推荐圈子。
/// - 一旦用户选中具体圈子或预设默认圈子生效，立即取消未完成推荐任务并递增代际计数；
///   任何迟到的在途响应或错误均会被静默丢弃，不会覆盖已选圈子或干扰加载态。
@MainActor
public final class JikeTopicSuggestionCoordinator {
    /// 异步拉取推荐圈子的闭包类型：`(destination, content, limit)`。
    public typealias SuggestionFetcher = @MainActor @Sendable (DestinationConfig, String, Int) async throws -> [JikeTopicOption]

    /// 关联的浮窗状态机。
    public let panelState: CapturePanelState

    private let immediateDelay: Duration
    private let debounceDelay: Duration
    private let limit: Int
    private let fetcher: SuggestionFetcher

    private var fetchTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    /// 创建即刻推荐圈子协调器。
    /// - Parameters:
    ///   - panelState: 关联的 `CapturePanelState` 实例。
    ///   - immediateDelay: 面板打开或勾选直发即刻时的快速触发延迟，默认 `80ms`。
    ///   - debounceDelay: 正文连续编辑时的防抖延迟，默认 `450ms`。
    ///   - limit: 单次请求推荐圈子上限，默认 `5`。
    ///   - fetcher: 异步推荐圈子拉取闭包。
    public init(
        panelState: CapturePanelState,
        immediateDelay: Duration = .milliseconds(80),
        debounceDelay: Duration = .milliseconds(450),
        limit: Int = 5,
        fetcher: @escaping SuggestionFetcher
    ) {
        self.panelState = panelState
        self.immediateDelay = immediateDelay
        self.debounceDelay = debounceDelay
        self.limit = limit
        self.fetcher = fetcher
    }

    /// 立即取消待执行或正在进行的推荐圈子任务，递增代际并关闭加载态。
    public func cancel() {
        fetchTask?.cancel()
        fetchTask = nil
        generation &+= 1
        panelState.setJikeTopicsLoading(false)
    }

    /// 面板呈现或重新聚焦时调用：仅在满足推荐前置条件时快速触发，否则取消遗留任务。
    public func handlePanelPresented() {
        guard panelState.shouldFetchJikeTopicSuggestions else {
            cancel()
            return
        }
        scheduleRefresh(immediate: true)
    }

    /// 出口勾选变更后调用：满足推荐前置条件时快速触发，否则取消既有推荐任务。
    public func handleDestinationSelectionChanged() {
        guard panelState.shouldFetchJikeTopicSuggestions else {
            cancel()
            return
        }
        scheduleRefresh(immediate: true)
    }

    /// 正文输入变化时调用：若已选圈子或不满足推荐条件则取消既有任务并直接跳过，否则防抖刷新推荐圈子。
    public func handleTextChanged() {
        guard panelState.shouldFetchJikeTopicSuggestions else {
            cancel()
            return
        }
        scheduleRefresh(immediate: false)
    }

    /// 切换当前会话选中的即刻圈子：
    /// - 选中具体圈子时立即取消未完成推荐任务并递增代际，保留所选圈子；
    /// - 从已选态主动清除为 `nil`（不选圈子）且满足推荐前置条件时，立即恢复推荐拉取。
    public func selectTopic(id: String?) {
        let previousTopicID = panelState.selectedJikeTopicID
        panelState.selectJikeTopic(id: id)
        let currentTopicID = panelState.selectedJikeTopicID

        if currentTopicID != nil {
            cancel()
        } else if previousTopicID != nil, panelState.shouldFetchJikeTopicSuggestions {
            scheduleRefresh(immediate: true)
        } else if !panelState.shouldFetchJikeTopicSuggestions {
            cancel()
        }
    }

    /// 调度一次推荐圈子拉取（自动取消上一代待执行或进行中的任务）。
    public func scheduleRefresh(immediate: Bool) {
        guard panelState.shouldFetchJikeTopicSuggestions,
              let destination = panelState.selectedDirectJikeDestination else {
            cancel()
            return
        }

        fetchTask?.cancel()
        generation &+= 1
        let requestGeneration = generation
        let textSnapshot = panelState.text
        let delay = immediate ? immediateDelay : debounceDelay

        fetchTask = Task { @MainActor [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard let self else {
                return
            }
            guard !Task.isCancelled,
                  requestGeneration == self.generation,
                  self.panelState.shouldFetchJikeTopicSuggestions,
                  let activeDestination = self.panelState.selectedDirectJikeDestination else {
                if requestGeneration == self.generation || !self.panelState.shouldFetchJikeTopicSuggestions {
                    self.panelState.setJikeTopicsLoading(false)
                }
                return
            }

            let targetDestination = activeDestination.id == destination.id ? destination : activeDestination
            self.panelState.setJikeTopicsLoading(true)

            do {
                let topics = try await self.fetcher(targetDestination, textSnapshot, self.limit)
                guard !Task.isCancelled,
                      requestGeneration == self.generation,
                      self.panelState.shouldFetchJikeTopicSuggestions else {
                    if requestGeneration == self.generation || !self.panelState.shouldFetchJikeTopicSuggestions {
                        self.panelState.setJikeTopicsLoading(false)
                    }
                    return
                }
                self.panelState.updateJikeSuggestedTopics(topics, error: nil)
            } catch is CancellationError {
                if requestGeneration == self.generation || !self.panelState.shouldFetchJikeTopicSuggestions {
                    self.panelState.setJikeTopicsLoading(false)
                }
                return
            } catch {
                guard !Task.isCancelled,
                      requestGeneration == self.generation,
                      self.panelState.shouldFetchJikeTopicSuggestions else {
                    if requestGeneration == self.generation || !self.panelState.shouldFetchJikeTopicSuggestions {
                        self.panelState.setJikeTopicsLoading(false)
                    }
                    return
                }
                // 静默兜底：未登录或网络波动时不弹窗打断输入，保留「不选圈子」与已缓存选项
                self.panelState.updateJikeSuggestedTopics(
                    self.panelState.jikeSuggestedTopics,
                    error: nil
                )
            }
        }
    }
}
