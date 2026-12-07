import Darwin
import Foundation
import QuickRouteAdapters
import QuickRouteCore
import Testing

@Suite("Local Agent Bridge, CLI & MCP Tests")
struct AgentBridgeTests {
    // MARK: - Helpers

    private func makeDestinations() -> (
        markdown: DestinationConfig,
        flomo: DestinationConfig,
        x: DestinationConfig,
        jike: DestinationConfig,
        disabledWebhook: DestinationConfig
    ) {
        let markdown = DestinationConfig(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            kind: .markdown,
            name: "Markdown",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 0,
            settings: .markdown(MarkdownDestinationSettings(rootDirectoryPath: "/tmp/qr-vault"))
        )
        let flomo = DestinationConfig(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            kind: .flomo,
            name: "flomo",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 1,
            settings: .flomo(FlomoDestinationSettings())
        )
        let x = DestinationConfig(
            id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
            kind: .x,
            name: "X",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 2,
            settings: .x(XDestinationSettings(mode: .typefullyAPI, typefullySocialSetID: "set-1"))
        )
        let jike = DestinationConfig(
            id: UUID(uuidString: "44444444-4444-4444-4444-444444444444")!,
            kind: .jike,
            name: "即刻",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 3,
            settings: .jike(
                JikeDestinationSettings(
                    mode: .webSessionDirect,
                    defaultTopicID: "topic-default",
                    defaultTopicName: "默认圈子"
                )
            )
        )
        let disabledWebhook = DestinationConfig(
            id: UUID(uuidString: "55555555-5555-5555-5555-555555555555")!,
            kind: .customWebhook,
            name: "Disabled Hook",
            isEnabled: false,
            isPublicChannel: false,
            sortOrder: 4,
            settings: .customWebhook(
                CustomWebhookSettings(
                    method: .post,
                    endpointURL: "https://secret.example.com/hook?token=super-secret-token"
                )
            )
        )
        return (markdown, flomo, x, jike, disabledWebhook)
    }

    private func makeShortSocketURL(prefix: String = "qr") throws -> (dirURL: URL, socketURL: URL) {
        let shortID = String(UUID().uuidString.prefix(8))
        let dirURL = URL(fileURLWithPath: "/tmp/\(prefix)-\(shortID)", isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        return (dirURL, dirURL.appendingPathComponent("a.sock", isDirectory: false))
    }

    // MARK: - TC-AGENT-01: Settings Backward Compatibility & Socket Path Isolation

    @Test("TC-AGENT-01: AgentAccessSettings defaults and decodes legacy config.json without agentAccess")
    func agentAccessSettingsDefaultsAndLegacyDecode() throws {
        let defaultSettings = AppSettings()
        #expect(defaultSettings.agentAccess.isEnabled == false)
        #expect(defaultSettings.agentAccess.publishPolicy == .directPrivateStagePublic)

        let legacyJSON = """
        {
          "launchAtLogin": true,
          "rememberPrivateSelection": true,
          "resetPublicSelectionOnOpen": true,
          "cleanupTempMediaOnSuccess": true,
          "lastPrivateSelectedIDs": [],
          "lastPublicSelectedIDs": [],
          "hasCompletedOnboarding": true
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.launchAtLogin == true)
        #expect(decoded.agentAccess.isEnabled == false)
        #expect(decoded.agentAccess.publishPolicy == .directPrivateStagePublic)

        var updated = decoded
        updated.agentAccess = AgentAccessSettings(isEnabled: true, publishPolicy: .allowDirectAll)
        let reencoded = try JSONEncoder().encode(updated)
        let roundTrip = try JSONDecoder().decode(AppSettings.self, from: reencoded)
        #expect(roundTrip.agentAccess.isEnabled == true)
        #expect(roundTrip.agentAccess.publishPolicy == .allowDirectAll)
    }

    // MARK: - TC-AGENT-02: AgentPublishPolicy Evaluation

    @Test("TC-AGENT-02: AgentPublishPolicy evaluates private, public, mixed, and forced stage modes")
    func policyEvaluatorMatrix() {
        let dests = makeDestinations()
        let privateTargets = [dests.markdown, dests.flomo]
        let publicTargets = [dests.x]
        let mixedTargets = [dests.markdown, dests.jike]

        // 1. stageInPanelOnly
        #expect(AgentPolicyEvaluator.evaluate(policy: .stageInPanelOnly, mode: .auto, targets: privateTargets) == .stageInPanel)
        #expect(AgentPolicyEvaluator.evaluate(policy: .stageInPanelOnly, mode: .auto, targets: publicTargets) == .stageInPanel)
        #expect(AgentPolicyEvaluator.evaluate(policy: .stageInPanelOnly, mode: .stage, targets: privateTargets) == .stageInPanel)

        // 2. directPrivateStagePublic (recommended default)
        #expect(AgentPolicyEvaluator.evaluate(policy: .directPrivateStagePublic, mode: .auto, targets: privateTargets) == .directPublish)
        #expect(AgentPolicyEvaluator.evaluate(policy: .directPrivateStagePublic, mode: .auto, targets: publicTargets) == .stageInPanel)
        #expect(AgentPolicyEvaluator.evaluate(policy: .directPrivateStagePublic, mode: .auto, targets: mixedTargets) == .stageInPanel)
        #expect(AgentPolicyEvaluator.evaluate(policy: .directPrivateStagePublic, mode: .stage, targets: privateTargets) == .stageInPanel)

        // 3. allowDirectAll
        #expect(AgentPolicyEvaluator.evaluate(policy: .allowDirectAll, mode: .auto, targets: privateTargets) == .directPublish)
        #expect(AgentPolicyEvaluator.evaluate(policy: .allowDirectAll, mode: .auto, targets: publicTargets) == .directPublish)
        #expect(AgentPolicyEvaluator.evaluate(policy: .allowDirectAll, mode: .auto, targets: mixedTargets) == .directPublish)
        #expect(AgentPolicyEvaluator.evaluate(policy: .allowDirectAll, mode: .stage, targets: publicTargets) == .stageInPanel)
    }

    // MARK: - TC-AGENT-03: Destination Resolver

    @Test("TC-AGENT-03: Resolves destinations by UUID, name, and unique kind while rejecting ambiguous, disabled, or missing")
    func destinationResolverCases() throws {
        let dests = makeDestinations()
        let list = [dests.markdown, dests.flomo, dests.x, dests.jike, dests.disabledWebhook]

        // UUID, case-insensitive name, and kind
        let resolved = try AgentDestinationResolver.resolve(
            queries: [
                dests.markdown.id.uuidString.lowercased(),
                "FLOMO",
                "jike",
                "flomo" // duplicate query should deduplicate
            ],
            in: list
        )
        #expect(resolved.map(\.id) == [dests.markdown.id, dests.flomo.id, dests.jike.id])

        // Missing destination
        #expect(throws: AgentBridgeError.destinationNotFound("不存在的出口")) {
            _ = try AgentDestinationResolver.resolve(queries: ["不存在的出口"], in: list)
        }

        // Disabled destination
        do {
            _ = try AgentDestinationResolver.resolve(queries: ["Disabled Hook"], in: list)
            Issue.record("Expected destinationDisabled error")
        } catch let error as AgentBridgeError {
            #expect(error.code == "destination_disabled")
        }

        // Ambiguous kind (two enabled customWebhook destinations)
        let hook1 = DestinationConfig(
            kind: .customWebhook,
            name: "Blog",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 5,
            settings: .customWebhook(CustomWebhookSettings(endpointURL: "https://example.com/1"))
        )
        let hook2 = DestinationConfig(
            kind: .customWebhook,
            name: "Memos",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 6,
            settings: .customWebhook(CustomWebhookSettings(endpointURL: "https://example.com/2"))
        )
        do {
            _ = try AgentDestinationResolver.resolve(queries: ["customWebhook"], in: [hook1, hook2])
            Issue.record("Expected ambiguousDestination error")
        } catch let error as AgentBridgeError {
            #expect(error.code == "ambiguous_destination")
        }

        // Same-name ambiguity
        let dupA = DestinationConfig(
            kind: .customWebhook,
            name: "Dup",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 7,
            settings: .customWebhook(CustomWebhookSettings(endpointURL: "https://example.com/a"))
        )
        let dupB = DestinationConfig(
            kind: .customWebhook,
            name: "dup",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 8,
            settings: .customWebhook(CustomWebhookSettings(endpointURL: "https://example.com/b"))
        )
        do {
            _ = try AgentDestinationResolver.resolve(queries: ["Dup"], in: [dupA, dupB])
            Issue.record("Expected ambiguousDestination error for duplicate names")
        } catch let error as AgentBridgeError {
            #expect(error.code == "ambiguous_destination")
        }
    }

    // MARK: - TC-AGENT-04: CapturePanelState Draft Conflict Protection

    @Test("TC-AGENT-04: CapturePanelState protects uncommitted drafts and stages cleanly when idle or allSucceeded")
    @MainActor
    func capturePanelDraftConflictProtection() async throws {
        let dests = makeDestinations()
        let allDests = [dests.markdown, dests.flomo, dests.x, dests.jike]
        let settings = AppSettings()
        let state = CapturePanelState(destinations: allDests, settings: settings)

        // 1. Idle state accepts staged draft
        #expect(state.canAcceptAgentStagedDraft == true)
        try state.stageAgentDraft(
            text: "Agent 预填文案",
            images: [],
            selectedDestinationIDs: [dests.jike.id],
            jikeTopicID: "topic-agent",
            destinations: allDests,
            settings: settings,
            isMediaHostConfigured: false
        )
        #expect(state.text == "Agent 预填文案")
        #expect(state.selectedDestinationIDs == [dests.jike.id])
        #expect(state.selectedJikeTopicID == "topic-agent")
        #expect(state.canAcceptAgentStagedDraft == false)

        // 2. Non-empty editing state rejects overwrite
        #expect(throws: CapturePanelState.AgentStageDraftError.draftConflict) {
            try state.stageAgentDraft(
                text: "试图覆盖",
                images: [],
                selectedDestinationIDs: [dests.markdown.id],
                jikeTopicID: nil,
                destinations: allDests,
                settings: settings,
                isMediaHostConfigured: false
            )
        }
        #expect(state.text == "Agent 预填文案")

        // 3. Submitting state rejects overwrite
        state.beginSubmitting()
        #expect(state.canAcceptAgentStagedDraft == false)
        #expect(throws: CapturePanelState.AgentStageDraftError.draftConflict) {
            try state.stageAgentDraft(
                text: "提交中试图覆盖",
                images: [],
                selectedDestinationIDs: nil,
                jikeTopicID: nil,
                destinations: allDests,
                settings: settings,
                isMediaHostConfigured: false
            )
        }

        // 4. Partial failure rejects overwrite
        await state.applyPublishResults([
            dests.jike.id: .failure(.networkTimeout)
        ])
        #expect(state.canAcceptAgentStagedDraft == false)

        // 5. allSucceeded state allows staging a fresh draft
        await state.applyPublishResults([
            dests.jike.id: .success(PublishReceipt(destinationID: dests.jike.id, status: .published(remoteURL: nil)))
        ])
        #expect(state.canAcceptAgentStagedDraft == true)
        try state.stageAgentDraft(
            text: "完成态后新草稿",
            images: [],
            selectedDestinationIDs: [dests.markdown.id],
            jikeTopicID: nil,
            destinations: allDests,
            settings: settings,
            isMediaHostConfigured: false
        )
        #expect(state.text == "完成态后新草稿")
        #expect(state.selectedDestinationIDs == [dests.markdown.id])
        #expect(state.phase == .editing)
    }

    // MARK: - TC-AGENT-05: Unix Domain Socket IPC, 0600 Permissions & Stale Cleanup

    @Test("TC-AGENT-05: Unix socket server enforces 0600 permissions, cleans stale socket, handles concurrent NDJSON, and removes on stop")
    func unixSocketServerAndClientLifecycle() async throws {
        let (dirURL, socketURL) = try makeShortSocketURL(prefix: "qrsock")
        defer { try? FileManager.default.removeItem(at: dirURL) }

        // Create a stale socket file at socketURL before starting server
        let staleFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(staleFD >= 0)
        var staleAddr = sockaddr_un()
        staleAddr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketURL.path.utf8CString)
        withUnsafeMutableBytes(of: &staleAddr.sun_path) { rawBuffer in
            let dst = rawBuffer.bindMemory(to: CChar.self)
            for (idx, byte) in pathBytes.enumerated() where idx < dst.count {
                dst[idx] = byte
            }
        }
        let staleBind = withUnsafePointer(to: &staleAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(staleFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(staleBind == 0)
        Darwin.close(staleFD)
        #expect(FileManager.default.fileExists(atPath: socketURL.path))

        let server = AgentSocketServer(socketURL: socketURL) { request in
            if request.action == .previewXSplit {
                let text = request.params?.text ?? ""
                return AgentBridgeResponse.success(
                    id: request.id,
                    action: .previewXSplit,
                    result: .xSplit(
                        AgentPreviewXSplitResult(
                            weightedLength: XTextCounter.count(text).weightedLength,
                            limit: XTextCounter.defaultLimit,
                            isOverLimit: false,
                            segmentCount: 1,
                            segments: [text]
                        )
                    )
                )
            }
            return AgentBridgeResponse.success(
                id: request.id,
                action: .status,
                result: .status(
                    AgentStatusResult(
                        environment: "dev",
                        appVersion: "0.1.1",
                        isEnabled: true,
                        publishPolicy: .directPrivateStagePublic,
                        socketPath: socketURL.path
                    )
                )
            )
        }

        try server.start()
        #expect(server.isListening == true)

        // Verify strict 0600 file mode
        var st = stat()
        #expect(stat(socketURL.path, &st) == 0)
        #expect((st.st_mode & 0o777) == 0o600)

        let client = AgentSocketClient(socketURL: socketURL, timeout: 5)

        // Concurrent requests verify exact id correlation
        try await withThrowingTaskGroup(of: (String, AgentBridgeResponse).self) { group in
            for idx in 0..<8 {
                let reqID = "req-\(idx)"
                let text = "Hello #\(idx)"
                group.addTask {
                    let req = AgentBridgeRequest(
                        id: reqID,
                        action: .previewXSplit,
                        params: AgentBridgeParams(text: text)
                    )
                    let resp = try await client.send(req)
                    return (reqID, resp)
                }
            }
            for try await (expectedID, response) in group {
                #expect(response.id == expectedID)
                #expect(response.ok == true)
            }
        }

        server.stop()
        #expect(server.isListening == false)
        #expect(!FileManager.default.fileExists(atPath: socketURL.path))
    }

    // MARK: - TC-AGENT-06: AgentBridgeRouter End-to-End Flow & Secret Redaction

    @Test("TC-AGENT-06: AgentBridgeRouter executes all actions, stages public destinations, isolates retries, and redacts secrets")
    func routerFullWorkflowAndRedaction() async throws {
        let tempDir = try TestTempDirectory(prefix: "agent-router")
        defer { tempDir.cleanup() }

        let mdDir = try tempDir.subdirectory("vault")
        let supportDir = try tempDir.subdirectory("support")
        let cacheDir = try tempDir.subdirectory("cache")
        let sampleImage = tempDir.fileURL(named: "sample.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: sampleImage)

        let keychain = InMemoryKeychainStore()
        try keychain.set("https://flomoapp.com/iwh/SECRET_TOKEN_XYZ", forKey: "quickroute.flomo.webhook")
        try keychain.set("SECRET_JIKE_ACCESS", forKey: JikeDestinationSettings.defaultAccessTokenKeychainKey)

        let transport = MockHTTPTransport { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("listDraftSuggestions") {
                let json = """
                {"topics":[{"id":"t-1","content":"独立开发","enableForUserPost":true}]}
                """
                return HTTPResponseData(statusCode: 200, body: Data(json.utf8))
            }
            if url.contains("flomoapp.com") {
                // First flomo call fails with 500, second succeeds
                if url.contains("SECRET_TOKEN_XYZ") {
                    // Use queued or stateful response
                    return HTTPResponseData(statusCode: 200, body: Data("{\"code\":0}".utf8))
                }
            }
            return HTTPResponseData(statusCode: 500, body: Data("err".utf8))
        }

        // Let's configure flomo to fail first then succeed on retry
        transport.reset()
        transport.enqueue(statusCode: 200, bodyString: #"{"topics":[{"id":"t-1","content":"独立开发","enableForUserPost":true}]}"#)
        transport.enqueue(statusCode: 500, bodyString: "upstream flomo error with SECRET_TOKEN_XYZ")
        transport.enqueue(statusCode: 200, bodyString: #"{"code":0}"#)

        let mdDest = DestinationConfig(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            kind: .markdown,
            name: "Markdown",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 0,
            settings: .markdown(MarkdownDestinationSettings(rootDirectoryPath: mdDir.path))
        )
        let flomoDest = DestinationConfig(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            kind: .flomo,
            name: "flomo",
            isEnabled: true,
            isPublicChannel: false,
            sortOrder: 1,
            settings: .flomo(FlomoDestinationSettings())
        )
        let jikeDest = DestinationConfig(
            id: UUID(uuidString: "44444444-4444-4444-4444-444444444444")!,
            kind: .jike,
            name: "即刻",
            isEnabled: true,
            isPublicChannel: true,
            sortOrder: 2,
            settings: .jike(JikeDestinationSettings(mode: .webSessionDirect))
        )
        let disabledDest = DestinationConfig(
            id: UUID(uuidString: "55555555-5555-5555-5555-555555555555")!,
            kind: .customWebhook,
            name: "SecretHook",
            isEnabled: false,
            isPublicChannel: false,
            sortOrder: 3,
            settings: .customWebhook(CustomWebhookSettings(endpointURL: "https://hook.example.com/PRIVATE_SECRET"))
        )

        let destinations = [mdDest, flomoDest, jikeDest, disabledDest]
        let retryStore = RetryQueueStore(directoryURL: supportDir)
        let tempMediaStore = TempMediaStore(
            tmpDirectory: cacheDir.appendingPathComponent("tmp-media", isDirectory: true),
            retryDirectory: supportDir.appendingPathComponent("retry-media", isDirectory: true)
        )
        let registry = AdapterRegistry(
            dependencies: AdapterDependencies(
                keychain: keychain,
                httpTransport: transport,
                clipboard: MockClipboardService(),
                workspace: MockWorkspaceOpener()
            )
        )
        let coordinator = PublishCoordinator(
            adapters: registry.makeAdapters(for: destinations, enabledOnly: false),
            retryQueueStore: retryStore,
            tempMediaStore: tempMediaStore
        )

        let panelState = await MainActor.run {
            CapturePanelState(destinations: destinations, settings: AppSettings(), retryQueueStore: retryStore)
        }
        let host = TestAgentBridgeHost(
            environment: .development,
            appVersion: "0.1.1",
            socketPath: "/tmp/test-agent.sock",
            agentAccess: AgentAccessSettings(isEnabled: true, publishPolicy: .directPrivateStagePublic),
            destinations: destinations,
            registry: registry,
            coordinator: coordinator,
            retryQueueStore: retryStore,
            tempMediaStore: tempMediaStore,
            panelState: panelState
        )
        let router = AgentBridgeRouter(host: host)

        // 1. list_destinations must exclude disabled and never leak secrets
        let listResp = await router.handle(AgentBridgeRequest(id: "1", action: .listDestinations))
        #expect(listResp.ok == true)
        let encodedList = String(data: try JSONEncoder().encode(listResp), encoding: .utf8) ?? ""
        #expect(!encodedList.contains("SECRET_TOKEN_XYZ"))
        #expect(!encodedList.contains("SECRET_JIKE_ACCESS"))
        #expect(!encodedList.contains("PRIVATE_SECRET"))
        #expect(!encodedList.contains("flomoapp.com"))
        if case let .destinations(destResult) = listResp.result {
            #expect(destResult.destinations.count == 3)
        } else {
            Issue.record("Expected .destinations result")
        }

        // 2. suggest_jike_topics
        let topicsResp = await router.handle(
            AgentBridgeRequest(id: "2", action: .suggestJikeTopics, params: AgentBridgeParams(text: "测试动态", limit: 5))
        )
        #expect(topicsResp.ok == true)
        if case let .jikeTopics(topicsRes) = topicsResp.result {
            #expect(topicsRes.topics.first?.id == "t-1")
        } else {
            Issue.record("Expected .jikeTopics result")
        }

        // 3. preview_x_split
        let longText = String(repeating: "测试拆条长度，这是一段足够长的中文推文内容。", count: 12)
        let splitResp = await router.handle(
            AgentBridgeRequest(id: "3", action: .previewXSplit, params: AgentBridgeParams(text: longText))
        )
        #expect(splitResp.ok == true)
        if case let .xSplit(splitRes) = splitResp.result {
            #expect(splitRes.isOverLimit == true)
            #expect(splitRes.segmentCount >= 2)
        } else {
            Issue.record("Expected .xSplit result")
        }

        // 4. publish to private targets (Markdown + flomo), where flomo fails first
        let pubResp = await router.handle(
            AgentBridgeRequest(
                id: "4",
                action: .publish,
                params: AgentBridgeParams(
                    text: "Agent 笔记测试",
                    destinations: ["markdown", "flomo"],
                    imagePaths: [sampleImage.path]
                )
            )
        )
        #expect(pubResp.ok == true)
        guard case let .publish(pubResult) = pubResp.result else {
            Issue.record("Expected .publish result")
            return
        }
        #expect(pubResult.outcome == .partialFailure)
        #expect(pubResult.results.count == 2)
        #expect(pubResult.results[0].status == .published)
        #expect(pubResult.results[1].status == .failed)
        #expect(pubResult.retryItemID != nil)
        let pubJSON = String(data: try JSONEncoder().encode(pubResp), encoding: .utf8) ?? ""
        #expect(!pubJSON.contains("SECRET_TOKEN_XYZ"))

        // 5. list_retries and retry_failed
        let retriesResp = await router.handle(AgentBridgeRequest(id: "5", action: .listRetries))
        #expect(retriesResp.ok == true)
        guard case let .retries(retriesResult) = retriesResp.result,
              let retryID = retriesResult.items.first?.id else {
            Issue.record("Expected retry item")
            return
        }
        let retryResp = await router.handle(
            AgentBridgeRequest(id: "6", action: .retryFailed, params: AgentBridgeParams(itemID: retryID))
        )
        #expect(retryResp.ok == true)
        if case let .retry(retryRes) = retryResp.result {
            #expect(retryRes.resolved == true)
            #expect(retryRes.results.count == 1) // Only flomo retried, Markdown not duplicated!
        } else {
            Issue.record("Expected .retry result")
        }

        // 6. publish to public destination (即刻) -> automatically stages in CapturePanel
        let publicPubResp = await router.handle(
            AgentBridgeRequest(
                id: "7",
                action: .publish,
                params: AgentBridgeParams(
                    text: "待确认公域动态",
                    destinations: ["jike"],
                    jikeTopicID: "t-1"
                )
            )
        )
        #expect(publicPubResp.ok == true)
        if case let .publish(pubStageRes) = publicPubResp.result {
            #expect(pubStageRes.outcome == .stagedInPanel)
        } else {
            Issue.record("Expected stagedInPanel outcome")
        }
        let stagedText = await MainActor.run { panelState.text }
        #expect(stagedText == "待确认公域动态")

        // 7. Subsequent stage_draft while panel already has draft must return draft_conflict
        let conflictResp = await router.handle(
            AgentBridgeRequest(
                id: "8",
                action: .stageDraft,
                params: AgentBridgeParams(text: "冲突草稿", destinations: ["markdown"])
            )
        )
        #expect(conflictResp.ok == false)
        #expect(conflictResp.error?.code == "draft_conflict")
    }

    // MARK: - TC-AGENT-07: CLI Parsing, --stdin, and Exit Codes

    @Test("TC-AGENT-07: CLI parses commands, reads multiline --stdin, and returns non-zero exit codes on errors")
    func cliParsingAndExecution() async throws {
        let invocation = try AgentCLIParser.parse(arguments: [
            "publish",
            "--env", "dev",
            "--to", "markdown,flomo",
            "--to", "jike",
            "--image", "/tmp/a.png",
            "--image", "/tmp/b.png",
            "--jike-topic", "topic-1",
            "--stage",
            "--launch",
            "--json",
            "--stdin"
        ])
        #expect(invocation.environmentOverride == "dev")
        #expect(invocation.jsonOutput == true)
        #expect(invocation.launchIfNeeded == true)
        guard case let .publish(opts) = invocation.command else {
            Issue.record("Expected .publish command")
            return
        }
        #expect(opts.destinations == ["markdown", "flomo", "jike"])
        #expect(opts.imagePaths == ["/tmp/a.png", "/tmp/b.png"])
        #expect(opts.jikeTopicID == "topic-1")
        #expect(opts.forceStage == true)
        #expect(opts.readStdin == true)

        let transport = MockAgentTransport { request in
            #expect(request.action == .publish)
            #expect(request.params?.text == "Line 1 with \"quotes\"\nLine 2 #tag")
            #expect(request.params?.mode == .stage)
            return AgentBridgeResponse.success(
                id: request.id,
                action: .publish,
                result: .publish(
                    AgentPublishResult(
                        outcome: .stagedInPanel,
                        results: [],
                        retryItemID: nil,
                        message: "已预填至悬浮窗"
                    )
                )
            )
        }

        let runner = AgentCLIRunner(
            stdinProvider: { Data("Line 1 with \"quotes\"\nLine 2 #tag".utf8) },
            transportFactory: { _, _ in transport }
        )
        let okRun = await runner.run(arguments: [
            "publish", "--to", "markdown", "--stdin", "--stage", "--json"
        ])
        #expect(okRun.exitCode == 0)
        #expect(okRun.stdout.contains("\"staged_in_panel\""))
        #expect(okRun.stderr.isEmpty)

        // Error case: connection failure yields non-zero exit code & JSON error
        let failingTransport = MockAgentTransport { _ in
            throw AgentBridgeError.connectionFailed("Dandrift 未运行")
        }
        let failRunner = AgentCLIRunner(
            stdinProvider: { Data() },
            transportFactory: { _, _ in failingTransport }
        )
        let failRun = await failRunner.run(arguments: ["status", "--json"])
        #expect(failRun.exitCode != 0)
        #expect(failRun.stdout.contains("\"ok\":false") || failRun.stdout.contains("\"ok\" : false"))

        // Help & version output default to `dft`, and dynamically match `dandrift` when invoked via alias basename
        #expect(AgentCLIParser.helpText.contains("dft [--env dev|release]"))
        let dftRunner = AgentCLIRunner(
            executablePath: "/Applications/Dandrift.app/Contents/Helpers/dft",
            stdinProvider: { Data() },
            transportFactory: { _, _ in transport }
        )
        let dftHelp = await dftRunner.run(arguments: ["--help"])
        #expect(dftHelp.exitCode == 0)
        #expect(dftHelp.stdout.contains("dft [--env dev|release]"))
        let dftVersion = await dftRunner.run(arguments: ["--version"])
        #expect(dftVersion.exitCode == 0)
        #expect(dftVersion.stdout == "dft \(QuickRouteCoreInfo.version)\n")
        let dftUnknown = await dftRunner.run(arguments: ["unknown-cmd"])
        #expect(dftUnknown.exitCode != 0)
        #expect(dftUnknown.stderr.contains("dft --help"))

        let aliasRunner = AgentCLIRunner(
            executablePath: "/tmp/local/bin/dandrift",
            stdinProvider: { Data() },
            transportFactory: { _, _ in transport }
        )
        let aliasVersion = await aliasRunner.run(arguments: ["--version"])
        #expect(aliasVersion.exitCode == 0)
        #expect(aliasVersion.stdout == "dandrift \(QuickRouteCoreInfo.version)\n")
        let aliasUnknown = await aliasRunner.run(arguments: ["unknown-cmd"])
        #expect(aliasUnknown.exitCode != 0)
        #expect(aliasUnknown.stderr.contains("dandrift --help"))
    }

    // MARK: - TC-AGENT-08: MCP stdio JSON-RPC 2.0 Server

    @Test("TC-AGENT-08: MCP server handles initialize, ping, tools/list (7 tools), tools/call, and errors with clean stdout")
    func mcpStdioProtocolLifecycle() async throws {
        let transport = MockAgentTransport { request in
            switch request.action {
            case .listDestinations:
                return AgentBridgeResponse.success(
                    id: request.id,
                    action: .listDestinations,
                    result: .destinations(
                        AgentListDestinationsResult(destinations: [
                            AgentDestinationInfo(
                                id: "11111111-1111-1111-1111-111111111111",
                                name: "Markdown",
                                kind: .markdown,
                                isPublicChannel: false,
                                supportsImages: true,
                                modeSummary: "appendDailyNote"
                            )
                        ])
                    )
                )
            case .previewXSplit:
                return AgentBridgeResponse.success(
                    id: request.id,
                    action: .previewXSplit,
                    result: .xSplit(
                        AgentPreviewXSplitResult(
                            weightedLength: 10,
                            limit: 280,
                            isOverLimit: false,
                            segmentCount: 1,
                            segments: ["hello"]
                        )
                    )
                )
            case .publish:
                return AgentBridgeResponse.failure(
                    id: request.id,
                    action: .publish,
                    error: .draftConflict()
                )
            default:
                return AgentBridgeResponse.success(
                    id: request.id,
                    action: request.action,
                    result: .retries(AgentListRetriesResult(items: []))
                )
            }
        }

        let server = AgentMCPServer(transport: transport, serverVersion: "0.1.1")

        // 1. initialize
        let initReq = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"test","version":"1.0"}}}"#
        let initRespData = try #require(await server.handleLine(Data(initReq.utf8)))
        let initJSON = try #require(JSONSerialization.jsonObject(with: initRespData) as? [String: Any])
        #expect(initJSON["id"] as? Int == 1)
        let initResult = try #require(initJSON["result"] as? [String: Any])
        #expect(initResult["protocolVersion"] as? String == "2024-11-05")
        #expect((initResult["capabilities"] as? [String: Any])?["tools"] != nil)

        // 2. notification returns nil (no stdout output)
        let notifReq = #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#
        let notifResp = await server.handleLine(Data(notifReq.utf8))
        #expect(notifResp == nil)

        // 3. ping
        let pingReq = #"{"jsonrpc":"2.0","id":"p1","method":"ping"}"#
        let pingData = try #require(await server.handleLine(Data(pingReq.utf8)))
        let pingJSON = try #require(JSONSerialization.jsonObject(with: pingData) as? [String: Any])
        #expect(pingJSON["id"] as? String == "p1")
        #expect(pingJSON["result"] != nil)

        // 4. tools/list returns all 7 tools
        let listReq = #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#
        let listData = try #require(await server.handleLine(Data(listReq.utf8)))
        let listJSON = try #require(JSONSerialization.jsonObject(with: listData) as? [String: Any])
        let tools = try #require((listJSON["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let toolNames = Set(tools.compactMap { $0["name"] as? String })
        #expect(toolNames == Set([
            "list_destinations",
            "suggest_jike_topics",
            "preview_x_thread",
            "publish_note",
            "stage_draft",
            "list_pending_retries",
            "retry_failed"
        ]))

        // 5. tools/call success
        let callReq = #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_destinations","arguments":{}}}"#
        let callData = try #require(await server.handleLine(Data(callReq.utf8)))
        let callJSON = try #require(JSONSerialization.jsonObject(with: callData) as? [String: Any])
        let callResult = try #require(callJSON["result"] as? [String: Any])
        #expect((callResult["isError"] as? Bool) != true)
        let content = try #require(callResult["content"] as? [[String: Any]])
        #expect((content.first?["text"] as? String)?.contains("Markdown") == true)

        // 6. tools/call bridge error maps to isError: true
        let errCallReq = #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"publish_note","arguments":{"text":"hi","destinations":["x"]}}}"#
        let errCallData = try #require(await server.handleLine(Data(errCallReq.utf8)))
        let errCallJSON = try #require(JSONSerialization.jsonObject(with: errCallData) as? [String: Any])
        let errCallResult = try #require(errCallJSON["result"] as? [String: Any])
        #expect(errCallResult["isError"] as? Bool == true)
    }

    // MARK: - TC-AGENT-09 & TC-AGENT-10: Environment Auto-Detection, SKILL.md & Packaging

    @Test("TC-AGENT-09: CLI environment auto-detection (including symlinks) and SKILL.md consistency")
    func cliEnvironmentResolutionAndSkillConsistency() throws {
        // Explicit override wins
        #expect(
            try QuickRouteEnvironment.resolveForCLI(
                explicitEnv: "release",
                executablePath: "/Users/test/build/Dandrift-Dev.app/Contents/Helpers/dft",
                environment: ["QUICKROUTE_ENV": "dev"]
            ) == .release
        )
        // QUICKROUTE_ENV beats bundle path
        #expect(
            try QuickRouteEnvironment.resolveForCLI(
                explicitEnv: nil,
                executablePath: "/Applications/Dandrift.app/Contents/Helpers/dft",
                environment: ["QUICKROUTE_ENV": "dev"]
            ) == .development
        )
        // Release bundle path
        #expect(
            try QuickRouteEnvironment.resolveForCLI(
                explicitEnv: nil,
                executablePath: "/Applications/Dandrift.app/Contents/Helpers/dft",
                environment: [:]
            ) == .release
        )
        // Dev bundle path
        #expect(
            try QuickRouteEnvironment.resolveForCLI(
                explicitEnv: nil,
                executablePath: "/Users/test/build/dev.noindex/Dandrift-Dev.app/Contents/Helpers/dft",
                environment: [:]
            ) == .development
        )
        // Bare executable defaults to dev
        #expect(
            try QuickRouteEnvironment.resolveForCLI(
                explicitEnv: nil,
                executablePath: "/Users/test/.build/debug/dft",
                environment: [:]
            ) == .development
        )

        // Symlinks in temporary bin directory resolve target environment via resolvingSymlinksInPath()
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("qr-agent-env-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let releaseHelper = tempRoot.appendingPathComponent("Dandrift.app/Contents/Helpers/dft")
        let devHelper = tempRoot.appendingPathComponent("Dandrift-Dev.app/Contents/Helpers/dft")
        let binDir = tempRoot.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: releaseHelper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: devHelper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: releaseHelper)
        try Data("#!/bin/sh\n".utf8).write(to: devHelper)

        let releaseDftLink = binDir.appendingPathComponent("dft")
        let releaseAliasLink = binDir.appendingPathComponent("dandrift")
        try FileManager.default.createSymbolicLink(at: releaseDftLink, withDestinationURL: releaseHelper)
        try FileManager.default.createSymbolicLink(at: releaseAliasLink, withDestinationURL: releaseHelper)
        #expect(
            try QuickRouteEnvironment.resolveForCLI(
                explicitEnv: nil,
                executablePath: releaseDftLink.path,
                environment: [:]
            ) == .release
        )
        #expect(
            try QuickRouteEnvironment.resolveForCLI(
                explicitEnv: nil,
                executablePath: releaseAliasLink.path,
                environment: [:]
            ) == .release
        )

        let devDftLink = binDir.appendingPathComponent("dft-dev")
        try FileManager.default.createSymbolicLink(at: devDftLink, withDestinationURL: devHelper)
        #expect(
            try QuickRouteEnvironment.resolveForCLI(
                explicitEnv: nil,
                executablePath: devDftLink.path,
                environment: [:]
            ) == .development
        )

        // MCP config JSON points to Contents/Helpers/dft while preserving "dandrift" server key
        let mcpConfig = AgentSkillTemplate.mcpClientConfigJSON(
            cliExecutablePath: "/Applications/Dandrift.app/Contents/Helpers/dft"
        )
        #expect(mcpConfig.contains("\"dandrift\""))
        #expect(mcpConfig.contains("/Applications/Dandrift.app/Contents/Helpers/dft"))
        #expect(mcpConfig.contains("\"args\": [\"mcp\"]"))

        // SKILL.md matches built-in template
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let skillFile = try String(
            contentsOf: repoRoot.appendingPathComponent("docs/agent-skill/SKILL.md"),
            encoding: .utf8
        )
        #expect(skillFile == AgentSkillTemplate.skillMarkdown)
        #expect(skillFile.contains("dft status --json"))
    }

    @Test("TC-AGENT-10: Packaging script builds and bundles Contents/Helpers/dft and SKILL.md")
    func buildScriptBundlesDftBinary() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let buildScript = try String(
            contentsOf: repoRoot.appendingPathComponent("scripts/build-app.sh"),
            encoding: .utf8
        )
        #expect(buildScript.contains("--product dft"))
        #expect(buildScript.contains("Contents/Helpers") || buildScript.contains("HELPERS_DIR"))
        #expect(buildScript.contains("${HELPERS_DIR}/dft"))
        #expect(buildScript.contains("SKILL.md"))
    }

    @Test("TC-AGENT-11: Symlink manager installs dft and dandrift alias while protecting regular files")
    func cliSymlinkManagerInstallAndConflictProtection() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("qr-agent-symlink-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let binDir = tempRoot.appendingPathComponent("local-bin", isDirectory: true)
        let v1Exec = tempRoot.appendingPathComponent("v1/Dandrift.app/Contents/Helpers/dft")
        let v2Exec = tempRoot.appendingPathComponent("v2/Dandrift.app/Contents/Helpers/dft")
        try fm.createDirectory(at: v1Exec.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: v2Exec.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho v1\n".utf8).write(to: v1Exec)
        try Data("#!/bin/sh\necho v2\n".utf8).write(to: v2Exec)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: v1Exec.path)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: v2Exec.path)

        // 1. Fresh install creates binDir, primary `dft`, and compatibility alias `dandrift`
        let initialInspect = AgentCLISymlinkManager.inspect(binDirectoryURL: binDir, targetExecutablePath: v1Exec.path)
        #expect(initialInspect.primaryState == .notInstalled)
        #expect(initialInspect.legacyAliasState == .notInstalled)

        let firstInstall = try AgentCLISymlinkManager.install(binDirectoryURL: binDir, targetExecutablePath: v1Exec.path)
        #expect(firstInstall.primaryPath == binDir.appendingPathComponent("dft").path)
        #expect(firstInstall.legacyAliasPath == binDir.appendingPathComponent("dandrift").path)
        #expect(firstInstall.legacyAliasOutcome == .installed)

        let afterFirst = AgentCLISymlinkManager.inspect(binDirectoryURL: binDir, targetExecutablePath: v1Exec.path)
        #expect(afterFirst.primaryState == .installedCurrent)
        #expect(afterFirst.legacyAliasState == .installedCurrent)

        // 2. Switching executable target detects installedOtherTarget and updates both symlinks
        let beforeUpgrade = AgentCLISymlinkManager.inspect(binDirectoryURL: binDir, targetExecutablePath: v2Exec.path)
        #expect(beforeUpgrade.primaryState == .installedOtherTarget)
        #expect(beforeUpgrade.legacyAliasState == .installedOtherTarget)

        let upgradeResult = try AgentCLISymlinkManager.install(binDirectoryURL: binDir, targetExecutablePath: v2Exec.path)
        #expect(upgradeResult.legacyAliasOutcome == .installed)
        let afterUpgrade = AgentCLISymlinkManager.inspect(binDirectoryURL: binDir, targetExecutablePath: v2Exec.path)
        #expect(afterUpgrade.primaryState == .installedCurrent)
        #expect(afterUpgrade.legacyAliasState == .installedCurrent)

        // 3. Regular file at legacy alias `dandrift` is preserved; `dft` still installs cleanly
        let legacyAliasURL = binDir.appendingPathComponent("dandrift")
        try fm.removeItem(at: legacyAliasURL)
        try Data("user-custom-dandrift-script".utf8).write(to: legacyAliasURL)

        let legacyConflictResult = try AgentCLISymlinkManager.install(
            binDirectoryURL: binDir,
            targetExecutablePath: v1Exec.path
        )
        #expect(legacyConflictResult.legacyAliasOutcome == .skippedConflictRegularFile)
        #expect(try String(contentsOf: legacyAliasURL, encoding: .utf8) == "user-custom-dandrift-script")
        let afterLegacyConflict = AgentCLISymlinkManager.inspect(binDirectoryURL: binDir, targetExecutablePath: v1Exec.path)
        #expect(afterLegacyConflict.primaryState == .installedCurrent)
        #expect(afterLegacyConflict.legacyAliasState == .conflictRegularFile)

        // 4. Regular file at primary `dft` rejects overwrite and preserves user file
        let primaryURL = binDir.appendingPathComponent("dft")
        try fm.removeItem(at: primaryURL)
        try Data("user-custom-dft-binary".utf8).write(to: primaryURL)

        #expect(throws: AdapterError.self) {
            try AgentCLISymlinkManager.install(binDirectoryURL: binDir, targetExecutablePath: v1Exec.path)
        }
        #expect(try String(contentsOf: primaryURL, encoding: .utf8) == "user-custom-dft-binary")
        let afterPrimaryConflict = AgentCLISymlinkManager.inspect(binDirectoryURL: binDir, targetExecutablePath: v1Exec.path)
        #expect(afterPrimaryConflict.primaryState == .conflictRegularFile)
    }
}

// MARK: - Test Doubles

private struct MockAgentTransport: AgentBridgeTransport {
    let handler: @Sendable (AgentBridgeRequest) async throws -> AgentBridgeResponse

    func send(_ request: AgentBridgeRequest) async throws -> AgentBridgeResponse {
        try await handler(request)
    }
}

private final class TestAgentBridgeHost: AgentBridgeHost, @unchecked Sendable {
    private let environment: QuickRouteEnvironment
    private let appVersion: String
    private let socketPath: String
    private let agentAccess: AgentAccessSettings
    private let destinations: [DestinationConfig]
    private let registry: AdapterRegistry
    private let coordinator: PublishCoordinator
    private let retryQueueStore: RetryQueueStore
    private let tempMediaStore: TempMediaStore
    private let panelState: CapturePanelState

    init(
        environment: QuickRouteEnvironment,
        appVersion: String,
        socketPath: String,
        agentAccess: AgentAccessSettings,
        destinations: [DestinationConfig],
        registry: AdapterRegistry,
        coordinator: PublishCoordinator,
        retryQueueStore: RetryQueueStore,
        tempMediaStore: TempMediaStore,
        panelState: CapturePanelState
    ) {
        self.environment = environment
        self.appVersion = appVersion
        self.socketPath = socketPath
        self.agentAccess = agentAccess
        self.destinations = destinations
        self.registry = registry
        self.coordinator = coordinator
        self.retryQueueStore = retryQueueStore
        self.tempMediaStore = tempMediaStore
        self.panelState = panelState
    }

    func status() async -> AgentStatusResult {
        AgentStatusResult(
            environment: environment == .release ? "release" : "dev",
            appVersion: appVersion,
            isEnabled: agentAccess.isEnabled,
            publishPolicy: agentAccess.publishPolicy,
            socketPath: socketPath
        )
    }

    func listDestinations() async -> [DestinationConfig] {
        destinations
    }

    func adapterSupportsImages(for destination: DestinationConfig) async -> Bool {
        registry.makeAdapter(for: destination)?.supportsImages ?? false
    }

    func suggestJikeTopics(destination: DestinationConfig, content: String, limit: Int) async throws -> [JikeTopicOption] {
        guard let jikeAdapter = registry.makeAdapter(for: destination) as? JikeAdapter else {
            throw AgentBridgeError.invalidRequest("目标出口不是即刻适配器。")
        }
        return try await jikeAdapter.fetchDraftSuggestions(content: content, limit: limit)
    }

    func publish(
        text: String,
        imagePaths: [String],
        targets: [DestinationConfig],
        jikeTopicID: String?
    ) async throws -> PublishExecutionSummary {
        let images = try await importImages(from: imagePaths)
        let payload = CapturePayload(text: text, images: images, jikeTopicID: jikeTopicID)
        return try await coordinator.publish(
            payload: payload,
            destinationIDs: targets.map(\.id),
            cleanupTempMediaOnSuccess: true
        )
    }

    func stageDraft(
        text: String,
        imagePaths: [String],
        targets: [DestinationConfig]?,
        jikeTopicID: String?
    ) async throws -> AgentStageDraftResult {
        let canAccept = await MainActor.run { panelState.canAcceptAgentStagedDraft }
        guard canAccept else {
            throw AgentBridgeError.draftConflict()
        }
        let images = try await importImages(from: imagePaths)
        let targetIDs = targets?.map(\.id)
        try await MainActor.run {
            do {
                try panelState.stageAgentDraft(
                    text: text,
                    images: images,
                    selectedDestinationIDs: targetIDs,
                    jikeTopicID: jikeTopicID,
                    destinations: destinations,
                    settings: AppSettings(agentAccess: agentAccess),
                    isMediaHostConfigured: false
                )
            } catch CapturePanelState.AgentStageDraftError.draftConflict {
                throw AgentBridgeError.draftConflict()
            } catch CapturePanelState.AgentStageDraftError.emptyPayload {
                throw AgentBridgeError.invalidRequest("正文与图片不能同时为空。")
            }
        }
        let selected = await MainActor.run {
            panelState.selectedDestinationIDs.map(\.uuidString).sorted()
        }
        return AgentStageDraftResult(
            outcome: "staged_in_panel",
            destinationIDs: selected,
            imageCount: images.count,
            jikeTopicID: jikeTopicID
        )
    }

    func listRetries() async throws -> [PendingRetryItem] {
        try await retryQueueStore.loadRetryItems()
    }

    func retryFailed(itemID: UUID) async throws -> PublishExecutionSummary {
        try await coordinator.retry(itemID: itemID, cleanupTempMediaOnSuccess: true)
    }

    private func importImages(from paths: [String]) async throws -> [AttachmentImage] {
        var result: [AttachmentImage] = []
        for path in paths {
            let sourceURL = URL(fileURLWithPath: path)
            let data = try Data(contentsOf: sourceURL)
            let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension
            let savedURL = try await tempMediaStore.saveTemporaryImage(
                data: data,
                fileExtension: ext,
                preferredFileName: sourceURL.lastPathComponent
            )
            result.append(AttachmentImage(localURL: savedURL, mimeType: "image/\(ext)"))
        }
        return result
    }
}
