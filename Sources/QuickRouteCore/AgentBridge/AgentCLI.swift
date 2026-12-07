import Foundation

/// 解析后的 `dft` CLI 命令枚举。
public enum AgentCLICommand: Equatable, Sendable {
    public struct JikeTopicsOptions: Equatable, Sendable {
        public var text: String?
        public var readStdin: Bool
        public var destination: String?
        public var limit: Int

        public init(text: String? = nil, readStdin: Bool = false, destination: String? = nil, limit: Int = 5) {
            self.text = text
            self.readStdin = readStdin
            self.destination = destination
            self.limit = limit
        }
    }

    public struct XSplitOptions: Equatable, Sendable {
        public var text: String?
        public var readStdin: Bool

        public init(text: String? = nil, readStdin: Bool = false) {
            self.text = text
            self.readStdin = readStdin
        }
    }

    public struct PublishOptions: Equatable, Sendable {
        public var destinations: [String]
        public var text: String?
        public var readStdin: Bool
        public var imagePaths: [String]
        public var jikeTopicID: String?
        public var forceStage: Bool

        public init(
            destinations: [String] = [],
            text: String? = nil,
            readStdin: Bool = false,
            imagePaths: [String] = [],
            jikeTopicID: String? = nil,
            forceStage: Bool = false
        ) {
            self.destinations = destinations
            self.text = text
            self.readStdin = readStdin
            self.imagePaths = imagePaths
            self.jikeTopicID = jikeTopicID
            self.forceStage = forceStage
        }
    }

    public struct DraftOptions: Equatable, Sendable {
        public var destinations: [String]
        public var text: String?
        public var readStdin: Bool
        public var imagePaths: [String]
        public var jikeTopicID: String?

        public init(
            destinations: [String] = [],
            text: String? = nil,
            readStdin: Bool = false,
            imagePaths: [String] = [],
            jikeTopicID: String? = nil
        ) {
            self.destinations = destinations
            self.text = text
            self.readStdin = readStdin
            self.imagePaths = imagePaths
            self.jikeTopicID = jikeTopicID
        }
    }

    case help
    case version
    case status
    case destinations
    case jikeTopics(JikeTopicsOptions)
    case xSplit(XSplitOptions)
    case publish(PublishOptions)
    case draft(DraftOptions)
    case retriesList
    case retriesRun(itemID: String)
    case mcp
}

/// 完整解析后的 CLI 调用描述符。
public struct AgentCLIInvocation: Equatable, Sendable {
    public let command: AgentCLICommand
    public let environmentOverride: String?
    public let jsonOutput: Bool
    public let launchIfNeeded: Bool

    public init(
        command: AgentCLICommand,
        environmentOverride: String? = nil,
        jsonOutput: Bool = false,
        launchIfNeeded: Bool = false
    ) {
        self.command = command
        self.environmentOverride = environmentOverride
        self.jsonOutput = jsonOutput
        self.launchIfNeeded = launchIfNeeded
    }
}

/// CLI 执行结果（便于无进程隔离单元测试）。
public struct AgentCLIRunResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// 纯 Swift `dft`（兼容别名 `dandrift`）CLI 参数解析器。
public enum AgentCLIParser: Sendable {
    public static let helpText = makeHelpText(commandName: AgentCLISymlinkManager.primaryCommandName)

    public static func makeHelpText(commandName: String = AgentCLISymlinkManager.primaryCommandName) -> String {
        """
        Dandrift CLI & MCP Bridge (v\(QuickRouteCoreInfo.version))

        Usage:
          \(commandName) [--env dev|release] [--launch] [--json] <command> [options]

        Commands:
          status                             查看运行环境、Agent 开关状态与发布策略
          destinations                       列出已启用出口及其能力摘要
          jike topics (--text <s> | --stdin) 获取即刻推荐圈子列表 [--to <dest>] [--limit <n>]
          x split (--text <s> | --stdin)     预览 X 字数权重与自动 Thread 拆条
          publish --to <dest,...> ...        按策略发布或转入悬浮窗确认 [--text <s>|--stdin] [--image <path>...] [--jike-topic <id>] [--stage]
          draft ...                          显式预填草稿到悬浮窗 [--to <dest,...>] [--text <s>|--stdin] [--image <path>...] [--jike-topic <id>]
          retries list                       查看待重试队列摘要
          retries run <item_id>              增量重试指定待重试项
          mcp                                启动标准 stdio MCP Server (JSON-RPC 2.0)

        Global Options:
          --env <dev|release>                指定目标环境（覆盖自动推导与 QUICKROUTE_ENV）
          --launch                           若应用未运行则尝试后台启动并等待连接
          --json                             以结构化 JSON 输出结果
          -h, --help                         显示帮助信息
          -v, --version                      显示版本号
        """
    }

    public static func parse(
        arguments: [String],
        commandName: String = AgentCLISymlinkManager.primaryCommandName
    ) throws -> AgentCLIInvocation {
        var envOverride: String?
        var jsonOutput = false
        var launchIfNeeded = false
        var positionalAndSubFlags: [String] = []

        var idx = 0
        while idx < arguments.count {
            let arg = arguments[idx]
            switch arg {
            case "--env":
                guard idx + 1 < arguments.count else {
                    throw AgentBridgeError.invalidRequest("--env 缺少参数值（请传入 dev 或 release）。")
                }
                envOverride = arguments[idx + 1]
                idx += 2
            case "--json":
                jsonOutput = true
                idx += 1
            case "--launch":
                launchIfNeeded = true
                idx += 1
            case "-h", "--help":
                return AgentCLIInvocation(
                    command: .help,
                    environmentOverride: envOverride,
                    jsonOutput: jsonOutput,
                    launchIfNeeded: launchIfNeeded
                )
            case "-v", "--version":
                return AgentCLIInvocation(
                    command: .version,
                    environmentOverride: envOverride,
                    jsonOutput: jsonOutput,
                    launchIfNeeded: launchIfNeeded
                )
            default:
                positionalAndSubFlags.append(arg)
                idx += 1
            }
        }

        guard let subcommand = positionalAndSubFlags.first else {
            return AgentCLIInvocation(
                command: .help,
                environmentOverride: envOverride,
                jsonOutput: jsonOutput,
                launchIfNeeded: launchIfNeeded
            )
        }

        let rest = Array(positionalAndSubFlags.dropFirst())
        let command: AgentCLICommand

        switch subcommand {
        case "help":
            command = .help
        case "version":
            command = .version
        case "status":
            try ensureNoUnexpectedArgs(rest, context: "status")
            command = .status
        case "destinations":
            try ensureNoUnexpectedArgs(rest, context: "destinations")
            command = .destinations
        case "mcp":
            try ensureNoUnexpectedArgs(rest, context: "mcp")
            command = .mcp
        case "jike":
            guard rest.first == "topics" else {
                throw AgentBridgeError.invalidRequest("未知的 jike 子命令，请使用 \(commandName) jike topics。")
            }
            command = .jikeTopics(try parseJikeTopics(Array(rest.dropFirst())))
        case "x":
            guard rest.first == "split" else {
                throw AgentBridgeError.invalidRequest("未知的 x 子命令，请使用 \(commandName) x split。")
            }
            command = .xSplit(try parseXSplit(Array(rest.dropFirst())))
        case "publish":
            command = .publish(try parsePublish(rest))
        case "draft":
            command = .draft(try parseDraft(rest))
        case "retries":
            guard let sub = rest.first else {
                throw AgentBridgeError.invalidRequest("请指定 retries 子命令：list 或 run <item_id>。")
            }
            let tail = Array(rest.dropFirst())
            switch sub {
            case "list":
                try ensureNoUnexpectedArgs(tail, context: "retries list")
                command = .retriesList
            case "run":
                guard tail.count == 1, !tail[0].hasPrefix("-") else {
                    throw AgentBridgeError.invalidRequest("请提供待重试条目 ID：\(commandName) retries run <item_id>。")
                }
                command = .retriesRun(itemID: tail[0])
            default:
                throw AgentBridgeError.invalidRequest("未知的 retries 子命令 '\(sub)'，请使用 list 或 run。")
            }
        default:
            throw AgentBridgeError.invalidRequest("未知命令 '\(subcommand)'。请运行 \(commandName) --help 查看用法。")
        }

        return AgentCLIInvocation(
            command: command,
            environmentOverride: envOverride,
            jsonOutput: jsonOutput,
            launchIfNeeded: launchIfNeeded
        )
    }

    private static func ensureNoUnexpectedArgs(_ args: [String], context: String) throws {
        if let first = args.first {
            throw AgentBridgeError.invalidRequest("\(context) 不支持参数 '\(first)'。")
        }
    }

    private static func parseJikeTopics(_ args: [String]) throws -> AgentCLICommand.JikeTopicsOptions {
        var options = AgentCLICommand.JikeTopicsOptions()
        var idx = 0
        while idx < args.count {
            switch args[idx] {
            case "--text":
                guard idx + 1 < args.count else {
                    throw AgentBridgeError.invalidRequest("--text 缺少正文参数。")
                }
                options.text = args[idx + 1]
                idx += 2
            case "--stdin":
                options.readStdin = true
                idx += 1
            case "--to":
                guard idx + 1 < args.count else {
                    throw AgentBridgeError.invalidRequest("--to 缺少目标出口参数。")
                }
                options.destination = args[idx + 1]
                idx += 2
            case "--limit":
                guard idx + 1 < args.count, let parsed = Int(args[idx + 1]), parsed > 0 else {
                    throw AgentBridgeError.invalidRequest("--limit 需要正整数。")
                }
                options.limit = parsed
                idx += 2
            default:
                throw AgentBridgeError.invalidRequest("jike topics 不支持参数 '\(args[idx])'。")
            }
        }
        guard options.readStdin || options.text != nil else {
            throw AgentBridgeError.invalidRequest("jike topics 需要传入 --text <str> 或 --stdin。")
        }
        return options
    }

    private static func parseXSplit(_ args: [String]) throws -> AgentCLICommand.XSplitOptions {
        var options = AgentCLICommand.XSplitOptions()
        var idx = 0
        while idx < args.count {
            switch args[idx] {
            case "--text":
                guard idx + 1 < args.count else {
                    throw AgentBridgeError.invalidRequest("--text 缺少正文参数。")
                }
                options.text = args[idx + 1]
                idx += 2
            case "--stdin":
                options.readStdin = true
                idx += 1
            default:
                throw AgentBridgeError.invalidRequest("x split 不支持参数 '\(args[idx])'。")
            }
        }
        guard options.readStdin || options.text != nil else {
            throw AgentBridgeError.invalidRequest("x split 需要传入 --text <str> 或 --stdin。")
        }
        return options
    }

    private static func parsePublish(_ args: [String]) throws -> AgentCLICommand.PublishOptions {
        var options = AgentCLICommand.PublishOptions()
        var idx = 0
        while idx < args.count {
            switch args[idx] {
            case "--to":
                guard idx + 1 < args.count else {
                    throw AgentBridgeError.invalidRequest("--to 缺少出口列表参数。")
                }
                options.destinations.append(contentsOf: splitDestinationList(args[idx + 1]))
                idx += 2
            case "--text":
                guard idx + 1 < args.count else {
                    throw AgentBridgeError.invalidRequest("--text 缺少正文参数。")
                }
                options.text = args[idx + 1]
                idx += 2
            case "--stdin":
                options.readStdin = true
                idx += 1
            case "--image":
                guard idx + 1 < args.count else {
                    throw AgentBridgeError.invalidRequest("--image 缺少文件路径参数。")
                }
                options.imagePaths.append(args[idx + 1])
                idx += 2
            case "--jike-topic":
                guard idx + 1 < args.count else {
                    throw AgentBridgeError.invalidRequest("--jike-topic 缺少圈子 ID。")
                }
                options.jikeTopicID = args[idx + 1]
                idx += 2
            case "--stage":
                options.forceStage = true
                idx += 1
            default:
                throw AgentBridgeError.invalidRequest("publish 不支持参数 '\(args[idx])'。")
            }
        }
        guard !options.destinations.isEmpty else {
            throw AgentBridgeError.invalidRequest("publish 必须通过 --to 指定至少一个目标出口。")
        }
        guard options.readStdin || options.text != nil || !options.imagePaths.isEmpty else {
            throw AgentBridgeError.invalidRequest("publish 需要传入 --text、--stdin 或 --image。")
        }
        return options
    }

    private static func parseDraft(_ args: [String]) throws -> AgentCLICommand.DraftOptions {
        var options = AgentCLICommand.DraftOptions()
        var idx = 0
        while idx < args.count {
            switch args[idx] {
            case "--to":
                guard idx + 1 < args.count else {
                    throw AgentBridgeError.invalidRequest("--to 缺少出口列表参数。")
                }
                options.destinations.append(contentsOf: splitDestinationList(args[idx + 1]))
                idx += 2
            case "--text":
                guard idx + 1 < args.count else {
                    throw AgentBridgeError.invalidRequest("--text 缺少正文参数。")
                }
                options.text = args[idx + 1]
                idx += 2
            case "--stdin":
                options.readStdin = true
                idx += 1
            case "--image":
                guard idx + 1 < args.count else {
                    throw AgentBridgeError.invalidRequest("--image 缺少文件路径参数。")
                }
                options.imagePaths.append(args[idx + 1])
                idx += 2
            case "--jike-topic":
                guard idx + 1 < args.count else {
                    throw AgentBridgeError.invalidRequest("--jike-topic 缺少圈子 ID。")
                }
                options.jikeTopicID = args[idx + 1]
                idx += 2
            default:
                throw AgentBridgeError.invalidRequest("draft 不支持参数 '\(args[idx])'。")
            }
        }
        guard options.readStdin || options.text != nil || !options.imagePaths.isEmpty else {
            throw AgentBridgeError.invalidRequest("draft 需要传入 --text、--stdin 或 --image。")
        }
        return options
    }

    private static func splitDestinationList(_ raw: String) -> [String] {
        raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

/// 纯 Swift CLI 执行器，可注入 `stdin` 与通信传输层进行确定性测试。
public struct AgentCLIRunner: Sendable {
    public typealias StdinProvider = @Sendable () -> Data
    public typealias TransportFactory = @Sendable (QuickRouteEnvironment, Bool) async throws -> any AgentBridgeTransport

    private let executablePath: String?
    private let processEnvironment: [String: String]
    private let stdinProvider: StdinProvider
    private let transportFactory: TransportFactory

    public init(
        executablePath: String? = CommandLine.arguments.first,
        processEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        stdinProvider: @escaping StdinProvider = { FileHandle.standardInput.readDataToEndOfFile() },
        transportFactory: @escaping TransportFactory = { env, launchIfNeeded in
            try await Self.defaultTransport(for: env, launchIfNeeded: launchIfNeeded, executablePath: CommandLine.arguments.first)
        }
    ) {
        self.executablePath = executablePath
        self.processEnvironment = processEnvironment
        self.stdinProvider = stdinProvider
        self.transportFactory = transportFactory
    }

    public static func resolvedCommandName(executablePath: String?) -> String {
        guard let executablePath, !executablePath.isEmpty else {
            return AgentCLISymlinkManager.primaryCommandName
        }
        let baseName = URL(fileURLWithPath: executablePath).lastPathComponent
        if baseName == AgentCLISymlinkManager.legacyAliasCommandName {
            return AgentCLISymlinkManager.legacyAliasCommandName
        }
        return AgentCLISymlinkManager.primaryCommandName
    }

    public func run(arguments: [String]) async -> AgentCLIRunResult {
        var wantJSON = arguments.contains("--json")
        let commandName = Self.resolvedCommandName(executablePath: executablePath)
        do {
            let invocation = try AgentCLIParser.parse(arguments: arguments, commandName: commandName)
            wantJSON = invocation.jsonOutput

            switch invocation.command {
            case .help:
                return AgentCLIRunResult(
                    exitCode: 0,
                    stdout: AgentCLIParser.makeHelpText(commandName: commandName) + "\n",
                    stderr: ""
                )

            case .version:
                if wantJSON {
                    return AgentCLIRunResult(exitCode: 0, stdout: "{\"version\":\"\(QuickRouteCoreInfo.version)\"}\n", stderr: "")
                }
                return AgentCLIRunResult(exitCode: 0, stdout: "\(commandName) \(QuickRouteCoreInfo.version)\n", stderr: "")

            case .mcp:
                let env = try QuickRouteEnvironment.resolveForCLI(
                    explicitEnv: invocation.environmentOverride,
                    executablePath: executablePath,
                    environment: processEnvironment
                )
                let transport = try await transportFactory(env, invocation.launchIfNeeded)
                let server = AgentMCPServer(transport: transport)
                await server.runStdioLoop()
                return AgentCLIRunResult(exitCode: 0, stdout: "", stderr: "")

            default:
                let env = try QuickRouteEnvironment.resolveForCLI(
                    explicitEnv: invocation.environmentOverride,
                    executablePath: executablePath,
                    environment: processEnvironment
                )
                let transport = try await transportFactory(env, invocation.launchIfNeeded)
                let request = try buildRequest(for: invocation.command)
                let response = try await transport.send(request)

                if !response.ok {
                    let bridgeError = response.error ?? AgentBridgeError.executionFailed("未知错误")
                    return formatError(bridgeError, jsonOutput: wantJSON)
                }
                guard let result = response.result else {
                    return formatError(.executionFailed("宿主返回空响应结果。"), jsonOutput: wantJSON)
                }

                if wantJSON {
                    let jsonData = try AgentBridgeJSONCoder.encodeResult(result, prettyPrinted: true)
                    let jsonText = String(data: jsonData, encoding: .utf8) ?? "{}"
                    return AgentCLIRunResult(exitCode: 0, stdout: jsonText + "\n", stderr: "")
                }
                return AgentCLIRunResult(exitCode: 0, stdout: formatHumanReadable(result) + "\n", stderr: "")
            }
        } catch let bridgeError as AgentBridgeError {
            return formatError(bridgeError, jsonOutput: wantJSON)
        } catch {
            return formatError(.executionFailed(error.localizedDescription), jsonOutput: wantJSON)
        }
    }

    private func buildRequest(for command: AgentCLICommand) throws -> AgentBridgeRequest {
        switch command {
        case .status:
            return AgentBridgeRequest(action: .status)
        case .destinations:
            return AgentBridgeRequest(action: .listDestinations)
        case let .jikeTopics(opts):
            let text = resolveText(inlineText: opts.text, readStdin: opts.readStdin)
            return AgentBridgeRequest(
                action: .suggestJikeTopics,
                params: AgentBridgeParams(
                    text: text,
                    destination: opts.destination,
                    limit: opts.limit
                )
            )
        case let .xSplit(opts):
            let text = resolveText(inlineText: opts.text, readStdin: opts.readStdin)
            return AgentBridgeRequest(
                action: .previewXSplit,
                params: AgentBridgeParams(text: text)
            )
        case let .publish(opts):
            let text = resolveText(inlineText: opts.text, readStdin: opts.readStdin)
            return AgentBridgeRequest(
                action: .publish,
                params: AgentBridgeParams(
                    text: text,
                    destinations: opts.destinations,
                    imagePaths: opts.imagePaths,
                    jikeTopicID: opts.jikeTopicID,
                    mode: opts.forceStage ? .stage : .auto
                )
            )
        case let .draft(opts):
            let text = resolveText(inlineText: opts.text, readStdin: opts.readStdin)
            return AgentBridgeRequest(
                action: .stageDraft,
                params: AgentBridgeParams(
                    text: text,
                    destinations: opts.destinations.isEmpty ? nil : opts.destinations,
                    imagePaths: opts.imagePaths,
                    jikeTopicID: opts.jikeTopicID
                )
            )
        case .retriesList:
            return AgentBridgeRequest(action: .listRetries)
        case let .retriesRun(itemID):
            return AgentBridgeRequest(
                action: .retryFailed,
                params: AgentBridgeParams(itemID: itemID)
            )
        case .help, .version, .mcp:
            throw AgentBridgeError.invalidRequest("内部命令不可作为 Socket 请求发送。")
        }
    }

    private func resolveText(inlineText: String?, readStdin: Bool) -> String {
        if readStdin {
            let data = stdinProvider()
            return String(data: data, encoding: .utf8) ?? ""
        }
        return inlineText ?? ""
    }

    private func formatError(_ error: AgentBridgeError, jsonOutput: Bool) -> AgentCLIRunResult {
        if jsonOutput {
            let payload = AgentBridgeResponse.failure(id: "", error: error)
            if let data = try? AgentBridgeJSONCoder.makeEncoder(prettyPrinted: false).encode(payload),
               let text = String(data: data, encoding: .utf8) {
                return AgentCLIRunResult(exitCode: 1, stdout: text + "\n", stderr: "")
            }
        }
        return AgentCLIRunResult(exitCode: 1, stdout: "", stderr: "Error [\(error.code)]: \(error.message)\n")
    }

    private func formatHumanReadable(_ result: AgentBridgeResult) -> String {
        switch result {
        case let .status(status):
            return """
            Environment: \(status.environment)
            Version:     \(status.appVersion)
            Enabled:     \(status.isEnabled ? "yes" : "no")
            Policy:      \(status.publishPolicy.rawValue)
            Socket:      \(status.socketPath)
            """
        case let .destinations(list):
            if list.destinations.isEmpty {
                return "No enabled destinations."
            }
            return list.destinations.map { dest in
                let visibility = dest.isPublicChannel ? "public" : "private"
                let images = dest.supportsImages ? "images" : "text-only"
                return "- \(dest.name) [\(dest.kind.rawValue), \(visibility), \(images), \(dest.modeSummary)] id=\(dest.id)"
            }.joined(separator: "\n")
        case let .jikeTopics(topics):
            if topics.topics.isEmpty {
                return "No suggested Jike topics."
            }
            return topics.topics.map { "- \($0.displayName) (id=\($0.id))" }.joined(separator: "\n")
        case let .xSplit(split):
            var lines = ["X Weight: \(split.weightedLength)/\(split.limit) (overLimit=\(split.isOverLimit), segments=\(split.segmentCount))"]
            for (idx, seg) in split.segments.enumerated() {
                lines.append("[\(idx + 1)/\(split.segmentCount)] \(seg)")
            }
            return lines.joined(separator: "\n")
        case let .publish(pub):
            var lines = ["Outcome: \(pub.outcome.rawValue)"]
            if let message = pub.message {
                lines.append("Message: \(message)")
            }
            for item in pub.results {
                var desc = "- \(item.destinationName): \(item.status.rawValue)"
                if let url = item.remoteURL { desc += " (\(url))" }
                if let detail = item.detail { desc += " [\(detail)]" }
                if let msg = item.message { desc += " — \(msg)" }
                lines.append(desc)
            }
            if let retryID = pub.retryItemID {
                lines.append("Retry Item ID: \(retryID)")
            }
            return lines.joined(separator: "\n")
        case let .stageDraft(staged):
            return "Staged in CapturePanel (\(staged.destinationIDs.count) destination(s), \(staged.imageCount) image(s))."
        case let .retries(retries):
            if retries.items.isEmpty {
                return "No pending retry items."
            }
            return retries.items.map { item in
                let failed = item.failedDestinations.map { "\($0.destinationName): \($0.errorMessage)" }.joined(separator: "; ")
                return "- \(item.id) [retries=\(item.retryCount), images=\(item.imageCount)] \"\(item.textPreview)\" -> \(failed)"
            }.joined(separator: "\n")
        case let .retry(retry):
            var lines = ["Retry \(retry.itemID): resolved=\(retry.resolved)"]
            for item in retry.results {
                var desc = "- \(item.destinationName): \(item.status.rawValue)"
                if let msg = item.message { desc += " — \(msg)" }
                lines.append(desc)
            }
            return lines.joined(separator: "\n")
        }
    }

    public static func defaultTransport(
        for environment: QuickRouteEnvironment,
        launchIfNeeded: Bool,
        executablePath: String?
    ) async throws -> any AgentBridgeTransport {
        let socketURL = environment.agentSocketURL()
        if launchIfNeeded && !AgentSocketClient.isSocketConnectable(at: socketURL) {
            try await launchAppAndWaitForSocket(
                environment: environment,
                socketURL: socketURL,
                executablePath: executablePath
            )
        }
        return AgentSocketClient(socketURL: socketURL)
    }

    private static func launchAppAndWaitForSocket(
        environment: QuickRouteEnvironment,
        socketURL: URL,
        executablePath: String?
    ) async throws {
        guard let appBundleURL = locateAppBundle(environment: environment, executablePath: executablePath) else {
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-g", "-a", appBundleURL.path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return
        }

        for _ in 0..<20 {
            if AgentSocketClient.isSocketConnectable(at: socketURL) {
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    private static func locateAppBundle(
        environment: QuickRouteEnvironment,
        executablePath: String?
    ) -> URL? {
        let fm = FileManager.default
        if let executablePath, !executablePath.isEmpty {
            let resolved = URL(fileURLWithPath: executablePath).resolvingSymlinksInPath()
            let helpersDir = resolved.deletingLastPathComponent()
            let contentsDir = helpersDir.deletingLastPathComponent()
            let candidateApp = contentsDir.deletingLastPathComponent()
            if candidateApp.pathExtension == "app", fm.fileExists(atPath: candidateApp.path) {
                return candidateApp
            }
        }

        if environment == .release {
            let candidates = [
                URL(fileURLWithPath: "/Applications/Dandrift.app"),
                URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/Dandrift.app")
            ]
            return candidates.first { fm.fileExists(atPath: $0.path) }
        } else {
            let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
            let devCandidate = cwd.appendingPathComponent("build/Dandrift-Dev.app")
            if fm.fileExists(atPath: devCandidate.path) {
                return devCandidate
            }
            return nil
        }
    }
}
