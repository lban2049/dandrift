import Foundation
import Observation

/// 浮窗捕捉面板（`CapturePanel`）的纯 Swift 状态机，严禁依赖 AppKit 或 SwiftUI。
///
/// 负责管理：
/// - 文本与图片附件状态（无硬张数上限、按 `id`/规范化路径去重与顺序重排）；
/// - `300ms` 防抖草稿持久化与崩溃恢复；
/// - 私域记忆与公域重置防误发勾选策略；
/// - `Esc` / 失焦防丢确认与局部失败后的出口锁定重试状态。
@MainActor
@Observable
public final class CapturePanelState {
    /// 浮窗 X 出口在超出 280 权重字符时的长文策略与拆分提示状态。
    public enum XThreadCounterState: Equatable, Sendable {
        /// 未超出单条 280 权重上限。
        case withinLimit
        /// 超限且当前所选 X 出口均配置为自动拆分为 Thread。
        case autoThread(segmentCount: Int)
        /// 超限且当前所选 X 出口均配置为优先单条长文（失败时自动降级拆分为 Thread）。
        case singlePostWithFallback(segmentCount: Int)
        /// 超限且当前所选 X 出口均配置为仅发单条长文（X Premium）。
        case singlePostOnly
        /// 超限且当前所选 X 出口均不支持自动拆分（如网页 Intent）。
        case unsupportedOverLimit
        /// 超限且同时选中了自动拆条 API 模式与不支持自动拆分的网页 Intent 模式。
        case mixedOverLimit(segmentCount: Int)
        /// 超限且同时选中了多种不同长文策略的 X 出口。
        case mixedStrategiesOverLimit(segmentCount: Int, includesWebIntent: Bool)
    }

    /// 浮窗当前所处的交互阶段。
    public enum Phase: Equatable, Sendable {
        /// 常规输入与编辑态。
        case editing
        /// 正在并发派发发送请求。
        case submitting
        /// 所有勾选出口均已成功完成。
        case allSucceeded(summary: String)
        /// 部分出口失败，已成功出口进入锁定态，等待仅重试失败项或暂存队列。
        case partialFailure(failedCount: Int)
    }

    /// 用户输入正文内容；变更后按防抖间隔触发本地恢复草稿落盘。
    public var text: String {
        didSet {
            guard oldValue != text, !suppressDraftDebounce else {
                return
            }
            scheduleDraftPersistence()
        }
    }

    /// 当前已附加的图片列表（按发布/展示顺序排列）。
    public private(set) var images: [AttachmentImage]

    /// 全部已配置的出口列表。
    public private(set) var destinations: [DestinationConfig]

    /// 应用通用设置与勾选记忆状态。
    public private(set) var settings: AppSettings

    /// 全局外部图床是否已就绪。
    public private(set) var isMediaHostConfigured: Bool

    /// 当前被勾选的出口 ID 集合。
    public private(set) var selectedDestinationIDs: Set<UUID>

    /// 本次会话中已发送成功并进入锁定禁用态的出口 ID 集合。
    public private(set) var succeededDestinationIDs: Set<UUID>

    /// 本次发送失败的出口错误摘要映射（`[DestinationID: ErrorMessage]`）。
    public private(set) var failedDestinationErrors: [UUID: String]

    /// 待重试队列中的失败条目数量提示。
    public private(set) var pendingRetryCount: Int

    /// 浮窗当前交互阶段。
    public private(set) var phase: Phase

    /// 是否处于非空按 `Esc` 触发的“丢弃 / 保留继续”二次确认状态。
    public private(set) var pendingDiscardConfirmation: Bool

    /// 当前会话选中的即刻目标圈子 ID（`nil` 表示不选圈子）。
    public private(set) var selectedJikeTopicID: String?

    /// 当前会话拉取到的即刻推荐圈子列表。
    public private(set) var jikeSuggestedTopics: [JikeTopicOption]

    /// 当前会话最近一次选中的圈子完整选项（用于在推荐缓存清空或草稿恢复后仍可稳定展示所选胶囊）。
    private var selectedJikeTopicOption: JikeTopicOption?

    /// 即刻推荐圈子是否正在加载。
    public private(set) var isLoadingJikeTopics: Bool

    /// 即刻推荐圈子最近一次静默加载失败摘要（可选，仅辅助展示）。
    public private(set) var jikeTopicsError: String?

    /// 面板当前是否已处于关闭请求完成状态。
    public private(set) var isClosed: Bool

    /// 累计发出的关闭面板请求次数（便于无头单测验证关闭事件触发）。
    public private(set) var closeRequestCount: Int

    /// 当前按 `sortOrder` 排序的已启用出口列表（决定浮窗芯片展示顺序）。
    public var enabledDestinations: [DestinationConfig] {
        destinations
            .filter(\.isEnabled)
            .sorted { lhs, rhs in
                if lhs.sortOrder == rhs.sortOrder {
                    return lhs.id.uuidString < rhs.id.uuidString
                }
                return lhs.sortOrder < rhs.sortOrder
            }
    }

    /// 是否存在尚未提交的有效内容（去空白文本非空或含图片）。
    public var hasContent: Bool {
        payload.hasContent
    }

    /// 当前输入构建出的捕捉载荷模型。
    public var payload: CapturePayload {
        CapturePayload(
            id: sessionPayloadID,
            text: text,
            images: images,
            jikeTopicID: isDirectJikeSelected ? selectedJikeTopicID : nil,
            createdAt: sessionCreatedAt
        )
    }

    /// 当前已勾选的即刻直发模式出口配置（仅当启用且已勾选的即刻出口为 `.webSessionDirect` 时非空）。
    public var selectedDirectJikeDestination: DestinationConfig? {
        for destination in enabledDestinations where destination.kind == .jike && selectedDestinationIDs.contains(destination.id) {
            if case let .jike(jikeSettings) = destination.settings,
               jikeSettings.mode == .webSessionDirect {
                return destination
            }
        }
        return nil
    }

    /// 当前已勾选的即刻直发模式配置（仅当启用且已勾选的即刻出口为 `.webSessionDirect` 时非空）。
    public var selectedDirectJikeSettings: JikeDestinationSettings? {
        guard let destination = selectedDirectJikeDestination,
              case let .jike(jikeSettings) = destination.settings else {
            return nil
        }
        return jikeSettings
    }

    /// 当前是否勾选了处于 `.webSessionDirect` 直发模式的即刻出口。
    public var isDirectJikeSelected: Bool {
        selectedDirectJikeSettings != nil
    }

    /// 当前是否满足自动拉取即刻推荐圈子的前置条件：
    /// 仅当面板未关闭、处于 `.editing`、已勾选直发即刻且尚未选择任何圈子（`selectedJikeTopicID == nil`）时为 `true`。
    public var shouldFetchJikeTopicSuggestions: Bool {
        !isClosed && isDirectJikeSelected && phase == .editing && selectedJikeTopicID == nil
    }

    /// 当前生效的即刻直发默认圈子选项（若已配置 `defaultTopicID`）。
    public var jikeDefaultTopicOption: JikeTopicOption? {
        guard let jikeSettings = activeDirectJikeSettings(),
              let defaultID = jikeSettings.defaultTopicID else {
            return nil
        }
        return JikeTopicOption(
            id: defaultID,
            content: jikeSettings.defaultTopicName ?? defaultID
        )
    }

    /// 浮窗即刻圈子选择条应展示的去重有序圈子列表（默认圈子置前 + 推荐圈子 + 已选圈子兜底保留）。
    public var displayedJikeTopics: [JikeTopicOption] {
        var result: [JikeTopicOption] = []
        var seenIDs = Set<String>()

        if let defaultTopic = jikeDefaultTopicOption, seenIDs.insert(defaultTopic.id).inserted {
            result.append(defaultTopic)
        }
        for topic in jikeSuggestedTopics where !topic.id.isEmpty && seenIDs.insert(topic.id).inserted {
            result.append(topic)
        }
        if let selectedID = selectedJikeTopicID,
           !selectedID.isEmpty,
           seenIDs.insert(selectedID).inserted {
            let preserved = (selectedJikeTopicOption?.id == selectedID)
                ? selectedJikeTopicOption!
                : JikeTopicOption(id: selectedID, content: selectedID)
            result.append(preserved)
        }
        return result
    }

    /// 按 X 平台权重规则计算的实时字数统计。
    public var xTextCount: XTextCountResult {
        XTextCounter.count(text)
    }

    /// 按 X 智能分片器计算出的有序 Thread 片段列表。
    public var xThreadSegments: [String] {
        XThreadSplitter.split(text)
    }

    /// 按 X 智能分片器计算出的预计发布条数。
    public var xThreadSegmentCount: Int {
        xThreadSegments.count
    }

    /// 当前是否勾选了任意 X 出口。
    public var isXSelected: Bool {
        enabledDestinations.contains { destination in
            destination.kind == .x && selectedDestinationIDs.contains(destination.id)
        }
    }

    /// 当前已勾选的 X 出口在超长时的提示状态（结合模式与长文发布策略）。
    public var xThreadCounterState: XThreadCounterState {
        guard xTextCount.isOverLimit else {
            return .withinLimit
        }
        let selectedXSettings = enabledDestinations.compactMap { destination -> XDestinationSettings? in
            guard destination.kind == .x,
                  selectedDestinationIDs.contains(destination.id),
                  case let .x(xSettings) = destination.settings else {
                return nil
            }
            return xSettings
        }
        guard !selectedXSettings.isEmpty else {
            return .withinLimit
        }

        var hasAutoThread = false
        var hasSingleFallback = false
        var hasSingleOnly = false
        var hasWebIntent = false

        for xSettings in selectedXSettings {
            switch xSettings.mode {
            case .webIntent:
                hasWebIntent = true
            case .oauth2PKCE, .typefullyAPI, .bufferAPI:
                switch xSettings.longPostStrategy {
                case .autoSplitThread:
                    hasAutoThread = true
                case .singlePostWithThreadFallback:
                    hasSingleFallback = true
                case .singlePostOnly:
                    hasSingleOnly = true
                }
            }
        }

        let segmentCount = max(2, xThreadSegmentCount)
        let activeKindsCount = [hasAutoThread, hasSingleFallback, hasSingleOnly, hasWebIntent]
            .filter { $0 }
            .count

        if activeKindsCount == 1 {
            if hasAutoThread {
                return .autoThread(segmentCount: segmentCount)
            }
            if hasSingleFallback {
                return .singlePostWithFallback(segmentCount: segmentCount)
            }
            if hasSingleOnly {
                return .singlePostOnly
            }
            return .unsupportedOverLimit
        }

        if hasAutoThread && hasWebIntent && !hasSingleFallback && !hasSingleOnly {
            return .mixedOverLimit(segmentCount: segmentCount)
        }

        return .mixedStrategiesOverLimit(segmentCount: segmentCount, includesWebIntent: hasWebIntent)
    }

    /// 当浮窗已附加图片且全局图床未就绪时，收集已勾选且无法携带图片的出口名称（按 `sortOrder` 排序）。
    public var imageDegradedDestinationNames: [String] {
        guard !images.isEmpty, !isMediaHostConfigured else {
            return []
        }
        return enabledDestinations.compactMap { destination in
            guard selectedDestinationIDs.contains(destination.id) else {
                return nil
            }
            switch destination.settings {
            case .flomo:
                return destination.name
            case let .x(xSettings):
                return xSettings.mode == .bufferAPI ? destination.name : nil
            case let .customWebhook(webhookSettings):
                return webhookSettings.mediaUploadStep.isEnabled ? nil : destination.name
            case .markdown, .jike:
                return nil
            }
        }
    }

    /// 当前状态是否允许触发主按钮提交或重试。
    public var isSubmittable: Bool {
        switch phase {
        case .editing:
            return hasContent && !destinationsToDispatch.isEmpty
        case .partialFailure:
            return hasContent && !destinationsToDispatch.isEmpty
        case .submitting, .allSucceeded:
            return false
        }
    }

    /// 底部主操作按钮标题（局部失败时自动切换为 `重试失败项 (N)`）。
    public var primaryButtonTitle: String {
        switch phase {
        case .editing, .allSucceeded:
            return "发送"
        case .submitting:
            return "发送中..."
        case let .partialFailure(failedCount):
            return "重试失败项 (\(failedCount))"
        }
    }

    /// 下一次点击提交或重试时实际需要调度的出口 ID 列表（按 `sortOrder` 排序，绝不包含已成功锁定项）。
    public var destinationsToDispatch: [UUID] {
        switch phase {
        case .partialFailure:
            return enabledDestinations
                .map(\.id)
                .filter { failedDestinationErrors[$0] != nil && !succeededDestinationIDs.contains($0) }
        case .editing:
            return enabledDestinations
                .map(\.id)
                .filter { selectedDestinationIDs.contains($0) && !succeededDestinationIDs.contains($0) }
        case .submitting, .allSucceeded:
            return []
        }
    }

    private let retryQueueStore: RetryQueueStore?
    private let dateProvider: any DateProviding
    private let draftDebounceDuration: Duration
    private var sessionPayloadID: UUID
    private var sessionCreatedAt: Date
    private var suppressDraftDebounce = false
    private var draftDebounceTask: Task<Void, Never>?

    /// 创建浮窗纯状态机实例。
    /// - Parameters:
    ///   - destinations: 已配置的出口列表。
    ///   - settings: 应用通用设置（含私域记忆与公域重置策略）。
    ///   - retryQueueStore: 可选草稿恢复持久化存储（单测可注入临时目录实例）。
    ///   - dateProvider: 确定性时间提供者。
    ///   - draftDebounceDuration: 草稿写入防抖间隔，默认 `300ms`（单测可注入更短时长）。
    public init(
        destinations: [DestinationConfig] = [],
        settings: AppSettings = AppSettings(),
        retryQueueStore: RetryQueueStore? = nil,
        dateProvider: any DateProviding = SystemDateProvider(),
        draftDebounceDuration: Duration = .milliseconds(300),
        isMediaHostConfigured: Bool = false
    ) {
        self.text = ""
        self.images = []
        self.destinations = destinations
        self.settings = settings
        self.isMediaHostConfigured = isMediaHostConfigured
        self.selectedDestinationIDs = []
        self.succeededDestinationIDs = []
        self.failedDestinationErrors = [:]
        self.pendingRetryCount = 0
        self.phase = .editing
        self.pendingDiscardConfirmation = false
        self.selectedJikeTopicID = nil
        self.jikeSuggestedTopics = []
        self.selectedJikeTopicOption = nil
        self.isLoadingJikeTopics = false
        self.jikeTopicsError = nil
        self.isClosed = false
        self.closeRequestCount = 0
        self.retryQueueStore = retryQueueStore
        self.dateProvider = dateProvider
        self.draftDebounceDuration = draftDebounceDuration
        self.sessionPayloadID = UUID()
        self.sessionCreatedAt = dateProvider.now

        self.selectedJikeTopicID = initialJikeTopicID()
        applyInitialSelectionPolicy()
    }

    // MARK: - Session & Destination Selection

    /// 动态更新全局外部图床就绪状态（例如设置页保存 R2 配置后即时反映到当前浮窗）。
    public func setMediaHostConfigured(_ configured: Bool) {
        isMediaHostConfigured = configured
    }

    /// 开启一次新的捕捉会话：重置发送状态与确认状态，并按私域记忆/公域重置策略预设出口勾选。
    public func beginNewSession(
        destinations: [DestinationConfig]? = nil,
        settings: AppSettings? = nil,
        isMediaHostConfigured: Bool? = nil
    ) {
        if let destinations {
            self.destinations = destinations
        }
        if let settings {
            self.settings = settings
        }
        if let isMediaHostConfigured {
            self.isMediaHostConfigured = isMediaHostConfigured
        }

        succeededDestinationIDs = []
        failedDestinationErrors = [:]
        pendingDiscardConfirmation = false
        phase = .editing
        isClosed = false
        sessionPayloadID = UUID()
        sessionCreatedAt = dateProvider.now
        resetJikeTopicState()

        applyInitialSelectionPolicy()
    }

    // MARK: - Local Agent Staging & Draft Conflict Protection

    /// 本地 Agent 预填草稿错误。
    public enum AgentStageDraftError: Error, Equatable, Sendable {
        /// 浮窗当前已有未提交内容或正在提交，拒绝静默覆盖。
        case draftConflict
        /// 预填正文与图片均为空。
        case emptyPayload
    }

    /// 当前是否允许本地 Agent 预填草稿到浮窗（仅空闲态或 `.allSucceeded` 已完成态允许，有未提交草稿或提交中返回 `false`）。
    public var canAcceptAgentStagedDraft: Bool {
        switch phase {
        case .allSucceeded:
            return true
        case .submitting:
            return false
        case .editing, .partialFailure:
            return !hasContent
        }
    }

    /// 由本地 Agent 预填草稿到浮窗状态机，并严格校验草稿冲突保护。
    public func stageAgentDraft(
        text: String,
        images: [AttachmentImage],
        selectedDestinationIDs explicitDestinationIDs: [UUID]?,
        jikeTopicID: String?,
        destinations: [DestinationConfig],
        settings: AppSettings,
        isMediaHostConfigured: Bool
    ) throws {
        guard canAcceptAgentStagedDraft else {
            throw AgentStageDraftError.draftConflict
        }
        let hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasText || !images.isEmpty else {
            throw AgentStageDraftError.emptyPayload
        }

        beginNewSession(
            destinations: destinations,
            settings: settings,
            isMediaHostConfigured: isMediaHostConfigured
        )

        suppressDraftDebounce = true
        self.text = text
        self.images = []
        for image in images {
            let normalizedNewPath = normalizeFileURL(image.localURL)
            let isDuplicate = self.images.contains { existing in
                existing.id == image.id || normalizeFileURL(existing.localURL) == normalizedNewPath
            }
            if !isDuplicate {
                self.images.append(image)
            }
        }
        if let explicitDestinationIDs {
            let enabledIDSet = Set(enabledDestinations.map(\.id))
            self.selectedDestinationIDs = Set(explicitDestinationIDs.filter { enabledIDSet.contains($0) })
        }
        if let trimmedTopic = jikeTopicID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedTopic.isEmpty,
           isDirectJikeSelected {
            self.selectedJikeTopicID = trimmedTopic
            self.selectedJikeTopicOption = resolveJikeTopicOption(forID: trimmedTopic)
            self.isLoadingJikeTopics = false
        }
        suppressDraftDebounce = false
        scheduleDraftPersistence()
    }

    // MARK: - Jike Topic Selection

    /// 切换当前会话选中的即刻圈子 ID（传入 `nil` 或空串表示不选圈子）。
    public func selectJikeTopic(id: String?) {
        let trimmed = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty == false) ? trimmed : nil
        guard selectedJikeTopicID != normalized else {
            return
        }
        selectedJikeTopicID = normalized
        if let normalized {
            selectedJikeTopicOption = resolveJikeTopicOption(forID: normalized)
            isLoadingJikeTopics = false
        } else {
            selectedJikeTopicOption = nil
        }
        scheduleDraftPersistence()
    }

    /// 更新即刻推荐圈子加载态。
    public func setJikeTopicsLoading(_ loading: Bool) {
        isLoadingJikeTopics = loading
        if loading {
            jikeTopicsError = nil
        }
    }

    /// 更新即刻推荐圈子列表并结束加载态。
    public func updateJikeSuggestedTopics(_ topics: [JikeTopicOption], error: String? = nil) {
        var seen = Set<String>()
        var deduplicated: [JikeTopicOption] = []
        for topic in topics where !topic.id.isEmpty && topic.enableForUserPost && seen.insert(topic.id).inserted {
            deduplicated.append(topic)
        }
        jikeSuggestedTopics = deduplicated
        isLoadingJikeTopics = false
        jikeTopicsError = error
    }

    /// 清空即刻推荐圈子缓存。
    public func clearJikeSuggestedTopics() {
        jikeSuggestedTopics = []
        isLoadingJikeTopics = false
        jikeTopicsError = nil
    }

    /// 判断指定出口当前是否处于选中状态。
    public func isDestinationSelected(_ id: UUID) -> Bool {
        selectedDestinationIDs.contains(id)
    }

    /// 判断指定出口是否因局部成功或正在发送而处于锁定禁用态。
    public func isDestinationLocked(_ id: UUID) -> Bool {
        if phase == .submitting {
            return true
        }
        return succeededDestinationIDs.contains(id)
    }

    /// 切换指定出口 ID 的勾选状态；若该出口已被锁定禁用或未启用则忽略。
    public func toggleDestination(id: UUID) {
        guard !isDestinationLocked(id) else {
            return
        }
        guard enabledDestinations.contains(where: { $0.id == id }) else {
            return
        }

        if selectedDestinationIDs.contains(id) {
            selectedDestinationIDs.remove(id)
        } else {
            selectedDestinationIDs.insert(id)
        }
        syncSelectionMemory()
    }

    /// 用户手动拖拽设定的输入框高度（`nil` 表示随文本自动撑开）。
    public var manualEditorHeight: Double? {
        settings.preferredEditorHeight
    }

    /// 设置用户手动拖拽的输入框高度并按安全边界夹紧；传入 `nil` 时恢复自动撑开模式。
    public func setManualEditorHeight(
        _ height: Double?,
        maxHeight: Double = CaptureEditorResizeMetrics.defaultManualMaxHeight
    ) {
        if let height {
            settings.preferredEditorHeight = CaptureEditorResizeMetrics.clampManualHeight(
                height,
                maxHeight: maxHeight
            )
        } else {
            settings.preferredEditorHeight = nil
        }
    }

    /// 重置用户手动输入框高度，恢复随内容自动撑开模式。
    public func resetManualEditorHeight() {
        settings.preferredEditorHeight = nil
    }

    /// 结合自动测量的文本高度与当前手动偏好高度，计算应呈现的输入框高度。
    public func resolvedEditorHeight(
        measuredTextHeight: Double,
        maxHeight: Double = CaptureEditorResizeMetrics.defaultManualMaxHeight
    ) -> Double {
        CaptureEditorResizeMetrics.resolvedHeight(
            measuredTextHeight: measuredTextHeight,
            manualHeight: manualEditorHeight,
            maxHeight: maxHeight
        )
    }

    /// 按 `enabledDestinations` 的 0 基索引切换出口勾选状态。
    public func toggleDestination(atIndex index: Int) {
        let enabled = enabledDestinations
        guard index >= 0, index < enabled.count else {
            return
        }
        toggleDestination(id: enabled[index].id)
    }

    // MARK: - Attachments

    /// 尝试追加单张图片附件；若 `id` 或规范化路径重复则返回 `false`。
    @discardableResult
    public func addImage(_ image: AttachmentImage) -> Bool {
        let normalizedNewPath = normalizeFileURL(image.localURL)
        let isDuplicate = images.contains { existing in
            existing.id == image.id || normalizeFileURL(existing.localURL) == normalizedNewPath
        }
        if isDuplicate {
            return false
        }

        images.append(image)
        scheduleDraftPersistence()
        return true
    }

    /// 依次批量尝试追加多张图片附件。
    public func addImages(_ newImages: [AttachmentImage]) {
        for image in newImages {
            _ = addImage(image)
        }
    }

    /// 将指定 `id` 的图片移动到目标下标 `toIndex`，并触发草稿防抖持久化。
    /// - Returns: 成功调整顺序时返回 `true`；处于提交中、图片不存在、目标越界或下标未变化时返回 `false`。
    @discardableResult
    public func moveImage(id: UUID, toIndex targetIndex: Int) -> Bool {
        guard phase != .submitting else {
            return false
        }
        guard let sourceIndex = images.firstIndex(where: { $0.id == id }) else {
            return false
        }
        guard targetIndex >= 0, targetIndex < images.count, sourceIndex != targetIndex else {
            return false
        }

        let moved = images.remove(at: sourceIndex)
        images.insert(moved, at: targetIndex)
        scheduleDraftPersistence()
        return true
    }

    /// 将正在拖拽的图片 `draggingID` 移动到目标图片 `targetID` 所在位置，并触发草稿防抖持久化。
    /// - Returns: 成功换位时返回 `true`；处于提交中、ID 相同或任一图片不存在时返回 `false`。
    @discardableResult
    public func reorderImage(draggingID: UUID, targetID: UUID) -> Bool {
        guard phase != .submitting, draggingID != targetID else {
            return false
        }
        guard let targetIndex = images.firstIndex(where: { $0.id == targetID }) else {
            return false
        }
        return moveImage(id: draggingID, toIndex: targetIndex)
    }

    /// 按附件 `id` 移除指定图片。
    public func removeImage(id: UUID) {
        let beforeCount = images.count
        images.removeAll { $0.id == id }
        if images.count != beforeCount {
            scheduleDraftPersistence()
        }
    }

    // MARK: - Escape, Click Outside & Discard Confirmation

    /// 处理浮窗内按下 `Esc`：空面板直接关闭，非空面板进入二次丢弃确认态。
    public func handleEscape() {
        if case .allSucceeded = phase {
            requestImmediateClose()
            return
        }

        guard hasContent else {
            pendingDiscardConfirmation = false
            requestImmediateClose()
            return
        }

        pendingDiscardConfirmation = true
    }

    /// 处理点击浮窗外部失焦事件：空面板自动收起，有未发送内容时保持打开防误触。
    public func handleClickOutside() {
        guard !hasContent else {
            return
        }
        pendingDiscardConfirmation = false
        requestImmediateClose()
    }

    /// 取消丢弃确认（“保留继续”），保留当前草稿并关闭确认框。
    public func cancelDiscard() {
        pendingDiscardConfirmation = false
    }

    /// 确认丢弃当前草稿：取消防抖、清空正文与图片、删除 `draft_recovery.json` 并请求关闭面板。
    public func confirmDiscard() async {
        cancelDraftDebounce()
        clearDraftContentWithoutDebounce()
        succeededDestinationIDs = []
        failedDestinationErrors = [:]
        pendingDiscardConfirmation = false
        phase = .editing
        resetJikeTopicState()

        try? await retryQueueStore?.clearDraft()
        requestImmediateClose()
    }

    // MARK: - Submission Lifecycle

    /// 标记进入并发发送中状态。
    public func beginSubmitting() {
        guard isSubmittable else {
            return
        }
        pendingDiscardConfirmation = false
        phase = .submitting
    }

    /// 应用发送或局部重试的结果字典，更新成功锁定态、失败错误摘要及恢复文件清理。
    /// - Parameters:
    ///   - results: 本次调度各出口的返回结果。
    ///   - pendingRetryCount: 可选外部待重试队列总条数；未传时默认取当前失败出口数。
    public func applyPublishResults(
        _ results: [UUID: Result<PublishReceipt, AdapterError>],
        pendingRetryCount: Int? = nil
    ) async {
        var publishedNames: [String] = []
        var handedOffItems: [(name: String, message: String)] = []

        for destination in enabledDestinations {
            guard let result = results[destination.id] else {
                continue
            }
            switch result {
            case let .success(receipt):
                succeededDestinationIDs.insert(destination.id)
                failedDestinationErrors.removeValue(forKey: destination.id)
                switch receipt.status {
                case .published, .warning:
                    if let detail = receipt.detail?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !detail.isEmpty {
                        publishedNames.append("\(destination.name)（\(detail)）")
                    } else {
                        publishedNames.append(destination.name)
                    }
                case let .handedOff(message):
                    let trimmedMsg = message.trimmingCharacters(in: .whitespacesAndNewlines)
                    handedOffItems.append((name: destination.name, message: trimmedMsg))
                }
            case let .failure(error):
                failedDestinationErrors[destination.id] = error.errorDescription ?? String(describing: error)
                selectedDestinationIDs.insert(destination.id)
            }
        }

        // 处理未在 enabledDestinations 中出现的 results 键（防御性兜底）
        for (destinationID, result) in results {
            guard !enabledDestinations.contains(where: { $0.id == destinationID }) else {
                continue
            }
            switch result {
            case let .success(receipt):
                succeededDestinationIDs.insert(destinationID)
                failedDestinationErrors.removeValue(forKey: destinationID)
                switch receipt.status {
                case .published, .warning:
                    if let detail = receipt.detail?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !detail.isEmpty {
                        publishedNames.append("出口（\(detail)）")
                    } else {
                        publishedNames.append("出口")
                    }
                case let .handedOff(message):
                    let trimmedMsg = message.trimmingCharacters(in: .whitespacesAndNewlines)
                    handedOffItems.append((name: "出口", message: trimmedMsg))
                }
            case let .failure(error):
                failedDestinationErrors[destinationID] = error.errorDescription ?? String(describing: error)
            }
        }

        if failedDestinationErrors.isEmpty {
            let summary = Self.formatAllSucceededSummary(
                publishedNames: publishedNames,
                handedOffItems: handedOffItems
            )
            self.pendingRetryCount = pendingRetryCount ?? 0
            phase = .allSucceeded(summary: summary)
            resetJikeTopicState()
            cancelDraftDebounce()
            try? await retryQueueStore?.clearDraft()
        } else {
            let failedCount = failedDestinationErrors.count
            self.pendingRetryCount = pendingRetryCount ?? failedCount
            phase = .partialFailure(failedCount: failedCount)
        }
    }

    /// 用户在局部失败态选择“暂存队列并关闭”：清除草稿恢复文件并请求关闭面板。
    public func stashToQueueAndClose() async {
        cancelDraftDebounce()
        clearDraftContentWithoutDebounce()
        succeededDestinationIDs = []
        failedDestinationErrors = [:]
        pendingDiscardConfirmation = false
        phase = .editing
        resetJikeTopicState()
        try? await retryQueueStore?.clearDraft()
        requestImmediateClose()
    }

    // MARK: - Draft Recovery & Debounce

    /// 启动时从 `RetryQueueStore` 恢复尚未发送的草稿内容与有效图片路径。
    public func restoreDraft() async {
        guard let retryQueueStore,
              let snapshot = try? await retryQueueStore.loadDraft() else {
            return
        }

        let trimmed = snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !snapshot.images.isEmpty else {
            return
        }

        suppressDraftDebounce = true
        text = snapshot.text
        images = snapshot.images
        resetJikeTopicState()
        if let topicID = snapshot.jikeTopicID, activeDirectJikeSettings() != nil {
            selectedJikeTopicID = topicID
            selectedJikeTopicOption = resolveJikeTopicOption(forID: topicID)
        }
        suppressDraftDebounce = false
    }

    /// 立即取消防抖等待并将当前草稿写入 `RetryQueueStore`（或空内容时清除）。
    public func flushPendingDraftSave() async {
        cancelDraftDebounce()
        await persistCurrentDraftState()
    }

    // MARK: - Private Helpers

    private func applyInitialSelectionPolicy() {
        let enabled = enabledDestinations
        let enabledByID = Dictionary(uniqueKeysWithValues: enabled.map { ($0.id, $0) })

        var initialSelection = Set<UUID>()

        if settings.rememberPrivateSelection {
            for id in settings.lastPrivateSelectedIDs {
                if let dest = enabledByID[id], !dest.isPublicChannel {
                    initialSelection.insert(id)
                }
            }
        }

        if !settings.resetPublicSelectionOnOpen {
            for id in settings.lastPublicSelectedIDs {
                if let dest = enabledByID[id], dest.isPublicChannel {
                    initialSelection.insert(id)
                }
            }
        }

        selectedDestinationIDs = initialSelection
    }

    private func syncSelectionMemory() {
        let enabled = enabledDestinations
        settings.lastPrivateSelectedIDs = enabled
            .filter { !$0.isPublicChannel && selectedDestinationIDs.contains($0.id) }
            .map(\.id)
        settings.lastPublicSelectedIDs = enabled
            .filter { $0.isPublicChannel && selectedDestinationIDs.contains($0.id) }
            .map(\.id)
    }

    private func scheduleDraftPersistence() {
        guard retryQueueStore != nil else {
            return
        }

        cancelDraftDebounce()
        let delay = draftDebounceDuration
        draftDebounceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else {
                return
            }
            await self.persistCurrentDraftState()
        }
    }

    private func cancelDraftDebounce() {
        draftDebounceTask?.cancel()
        draftDebounceTask = nil
    }

    private func persistCurrentDraftState() async {
        guard let retryQueueStore else {
            return
        }

        if hasContent {
            let snapshot = DraftRecoverySnapshot(
                text: text,
                images: images,
                jikeTopicID: isDirectJikeSelected ? selectedJikeTopicID : nil,
                updatedAt: dateProvider.now
            )
            try? await retryQueueStore.saveDraft(snapshot)
        } else {
            try? await retryQueueStore.clearDraft()
        }
    }

    private func activeDirectJikeSettings() -> JikeDestinationSettings? {
        for destination in enabledDestinations where destination.kind == .jike {
            if case let .jike(jikeSettings) = destination.settings,
               jikeSettings.mode == .webSessionDirect {
                return jikeSettings
            }
        }
        return nil
    }

    private func initialJikeTopicID() -> String? {
        activeDirectJikeSettings()?.defaultTopicID
    }

    private func resolveJikeTopicOption(forID id: String) -> JikeTopicOption {
        if let matched = jikeSuggestedTopics.first(where: { $0.id == id }) {
            return matched
        }
        if let defaultTopic = jikeDefaultTopicOption, defaultTopic.id == id {
            return defaultTopic
        }
        if let current = selectedJikeTopicOption, current.id == id {
            return current
        }
        return JikeTopicOption(id: id, content: id)
    }

    private func resetJikeTopicState() {
        selectedJikeTopicID = initialJikeTopicID()
        selectedJikeTopicOption = nil
        jikeSuggestedTopics = []
        isLoadingJikeTopics = false
        jikeTopicsError = nil
    }

    private static func formatAllSucceededSummary(
        publishedNames: [String],
        handedOffItems: [(name: String, message: String)]
    ) -> String {
        switch (publishedNames.isEmpty, handedOffItems.isEmpty) {
        case (true, true):
            return "发送成功"
        case (false, true):
            return "已发送：\(publishedNames.joined(separator: "、"))"
        case (true, false):
            if handedOffItems.count == 1 {
                let item = handedOffItems[0]
                return item.message.isEmpty
                    ? "已移交网页端：\(item.name)"
                    : "已移交网页端（\(item.name)）：\(item.message)"
            }
            let parts = handedOffItems.map { item in
                item.message.isEmpty ? item.name : "\(item.name)（\(item.message)）"
            }
            return "已移交网页端：\(parts.joined(separator: "；"))"
        case (false, false):
            let handoffParts = handedOffItems.map { item in
                item.message.isEmpty ? item.name : "\(item.name)（\(item.message)）"
            }
            return "已发送：\(publishedNames.joined(separator: "、"))；已移交：\(handoffParts.joined(separator: "；"))"
        }
    }

    private func clearDraftContentWithoutDebounce() {
        suppressDraftDebounce = true
        text = ""
        images = []
        suppressDraftDebounce = false
    }

    private func requestImmediateClose() {
        isClosed = true
        closeRequestCount += 1
    }

    private func normalizeFileURL(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }
}
