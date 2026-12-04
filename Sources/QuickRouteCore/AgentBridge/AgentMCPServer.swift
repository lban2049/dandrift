import Foundation

/// 原生 `stdio` MCP Server（JSON-RPC 2.0），仅使用 `stdout` 输出协议帧，所有诊断信息严格写入 `stderr`。
public final class AgentMCPServer: @unchecked Sendable {
    public static let supportedProtocolVersion = "2024-11-05"

    private let transport: any AgentBridgeTransport
    private let serverName: String
    private let serverVersion: String

    public init(
        transport: any AgentBridgeTransport,
        serverName: String = "dandrift",
        serverVersion: String = QuickRouteCoreInfo.version
    ) {
        self.transport = transport
        self.serverName = serverName
        self.serverVersion = serverVersion
    }

    /// 启动阻塞式 `stdin`/`stdout` 行协议循环（读取每行 JSON-RPC 消息并写回响应）。
    public func runStdioLoop(
        input: FileHandle = .standardInput,
        output: FileHandle = .standardOutput,
        errorOutput: FileHandle = .standardError
    ) async {
        var buffer = Data()
        while true {
            let chunk = input.availableData
            if chunk.isEmpty {
                if !buffer.isEmpty {
                    await processAndWriteLine(buffer, output: output, errorOutput: errorOutput)
                }
                break
            }
            buffer.append(chunk)
            while let newlineIdx = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[..<newlineIdx]
                buffer.removeSubrange(...newlineIdx)
                let trimmed = Data(lineData).trimmedWhitespaceAndCR()
                if !trimmed.isEmpty {
                    await processAndWriteLine(trimmed, output: output, errorOutput: errorOutput)
                }
            }
        }
    }

    private func processAndWriteLine(
        _ lineData: Data,
        output: FileHandle,
        errorOutput: FileHandle
    ) async {
        guard let responseData = await handleLine(lineData) else {
            return
        }
        var frame = responseData
        frame.append(0x0A)
        do {
            try output.write(contentsOf: frame)
        } catch {
            let msg = "[dandrift-mcp] stdout write error: \(error.localizedDescription)\n"
            try? errorOutput.write(contentsOf: Data(msg.utf8))
        }
    }

    /// 处理单条 JSON-RPC 2.0 请求或通知；通知消息返回 `nil`。
    public func handleLine(_ lineData: Data) async -> Data? {
        let object: [String: Any]
        do {
            guard let parsed = try JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                return encodeJSONRPCError(id: NSNull(), code: -32600, message: "Invalid Request: expected JSON object")
            }
            object = parsed
        } catch {
            return encodeJSONRPCError(id: NSNull(), code: -32700, message: "Parse error: \(error.localizedDescription)")
        }

        let requestID = object["id"]
        guard let method = object["method"] as? String else {
            if requestID == nil {
                return nil
            }
            return encodeJSONRPCError(id: requestID ?? NSNull(), code: -32600, message: "Invalid Request: missing method")
        }

        // JSON-RPC notifications (no "id") must not emit a response.
        if requestID == nil {
            return nil
        }
        let idValue = requestID ?? NSNull()
        let params = object["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": Self.supportedProtocolVersion,
                "capabilities": [
                    "tools": [
                        "listChanged": false
                    ]
                ],
                "serverInfo": [
                    "name": serverName,
                    "version": serverVersion
                ]
            ]
            return encodeJSONRPCResult(id: idValue, result: result)

        case "ping":
            return encodeJSONRPCResult(id: idValue, result: [String: Any]())

        case "tools/list":
            return encodeJSONRPCResult(id: idValue, result: ["tools": Self.toolDefinitions])

        case "tools/call":
            guard let toolName = params["name"] as? String, !toolName.isEmpty else {
                return encodeJSONRPCError(id: idValue, code: -32602, message: "Missing tool name in tools/call")
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            let toolResult = await callTool(name: toolName, arguments: arguments)
            return encodeJSONRPCResult(id: idValue, result: toolResult)

        default:
            return encodeJSONRPCError(id: idValue, code: -32601, message: "Method not found: \(method)")
        }
    }

    // MARK: - Tool Execution

    private func callTool(name: String, arguments: [String: Any]) async -> [String: Any] {
        do {
            let bridgeRequest = try buildBridgeRequest(toolName: name, arguments: arguments)
            let response = try await transport.send(bridgeRequest)
            guard response.ok, let result = response.result else {
                let err = response.error ?? AgentBridgeError.executionFailed("Unknown bridge error")
                return makeToolErrorResult(code: err.code, message: err.message)
            }
            let jsonData = try AgentBridgeJSONCoder.encodeResult(result, prettyPrinted: true)
            let jsonText = String(data: jsonData, encoding: .utf8) ?? "{}"
            return [
                "content": [
                    [
                        "type": "text",
                        "text": jsonText
                    ]
                ],
                "isError": false
            ]
        } catch let bridgeError as AgentBridgeError {
            return makeToolErrorResult(code: bridgeError.code, message: bridgeError.message)
        } catch {
            return makeToolErrorResult(code: "execution_failed", message: error.localizedDescription)
        }
    }

    private func buildBridgeRequest(toolName: String, arguments: [String: Any]) throws -> AgentBridgeRequest {
        switch toolName {
        case "list_destinations":
            return AgentBridgeRequest(action: .listDestinations)

        case "suggest_jike_topics":
            guard let content = arguments["content"] as? String,
                  !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentBridgeError.invalidRequest("suggest_jike_topics 需要非空字符串参数 content。")
            }
            let destination = arguments["destination"] as? String
            let limit = (arguments["limit"] as? Int) ?? (arguments["limit"] as? NSNumber)?.intValue ?? 5
            return AgentBridgeRequest(
                action: .suggestJikeTopics,
                params: AgentBridgeParams(text: content, destination: destination, limit: limit)
            )

        case "preview_x_thread":
            guard let text = arguments["text"] as? String else {
                throw AgentBridgeError.invalidRequest("preview_x_thread 需要字符串参数 text。")
            }
            return AgentBridgeRequest(
                action: .previewXSplit,
                params: AgentBridgeParams(text: text)
            )

        case "publish_note":
            let text = arguments["text"] as? String ?? ""
            let destinations = (arguments["destinations"] as? [String]) ?? []
            guard !destinations.isEmpty else {
                throw AgentBridgeError.invalidRequest("publish_note 必须提供至少一个目标出口 destinations。")
            }
            let imagePaths = (arguments["image_paths"] as? [String]) ?? []
            let jikeTopicID = arguments["jike_topic_id"] as? String
            let rawMode = (arguments["mode"] as? String)?.lowercased() ?? "auto"
            guard let mode = AgentPublishMode(rawValue: rawMode) else {
                throw AgentBridgeError.invalidRequest("无效 mode 参数 '\(rawMode)'，请使用 auto 或 stage。")
            }
            return AgentBridgeRequest(
                action: .publish,
                params: AgentBridgeParams(
                    text: text,
                    destinations: destinations,
                    imagePaths: imagePaths,
                    jikeTopicID: jikeTopicID,
                    mode: mode
                )
            )

        case "stage_draft":
            let text = arguments["text"] as? String ?? ""
            let destinations = arguments["destinations"] as? [String]
            let imagePaths = (arguments["image_paths"] as? [String]) ?? []
            let jikeTopicID = arguments["jike_topic_id"] as? String
            return AgentBridgeRequest(
                action: .stageDraft,
                params: AgentBridgeParams(
                    text: text,
                    destinations: destinations,
                    imagePaths: imagePaths,
                    jikeTopicID: jikeTopicID
                )
            )

        case "list_pending_retries":
            return AgentBridgeRequest(action: .listRetries)

        case "retry_failed":
            guard let itemID = arguments["item_id"] as? String,
                  !itemID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentBridgeError.invalidRequest("retry_failed 需要非空 UUID 参数 item_id。")
            }
            return AgentBridgeRequest(
                action: .retryFailed,
                params: AgentBridgeParams(itemID: itemID)
            )

        default:
            throw AgentBridgeError.notFound("未知 MCP 工具：\(toolName)")
        }
    }

    private func makeToolErrorResult(code: String, message: String) -> [String: Any] {
        let payload: [String: Any] = [
            "ok": false,
            "error": [
                "code": code,
                "message": message
            ]
        ]
        let text: String
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            text = str
        } else {
            text = "Error [\(code)]: \(message)"
        }
        return [
            "content": [
                [
                    "type": "text",
                    "text": text
                ]
            ],
            "isError": true
        ]
    }

    // MARK: - JSON-RPC Encoding Helpers

    private func encodeJSONRPCResult(id: Any, result: [String: Any]) -> Data? {
        let envelope: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "result": result
        ]
        return try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
    }

    private func encodeJSONRPCError(id: Any, code: Int, message: String) -> Data? {
        let envelope: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
        return try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
    }

    // MARK: - 7 MCP Tool Schemas

    public static var toolDefinitions: [[String: Any]] {
        [
        [
            "name": "list_destinations",
            "description": "列出运行中 Dandrift 已启用的分发出口及其能力摘要（私域/公域、图片支持、模式、默认即刻圈子；不含任何密钥或敏感 URL）。",
            "inputSchema": [
                "type": "object",
                "properties": [String: Any](),
                "additionalProperties": false
            ]
        ],
        [
            "name": "suggest_jike_topics",
            "description": "根据拟发布的动态正文获取即刻推荐圈子列表（仅当已配置即刻网页会话直发出口时可用）。",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "content": [
                        "type": "string",
                        "description": "用于推荐圈子的动态正文"
                    ],
                    "destination": [
                        "type": "string",
                        "description": "可选，指定即刻出口名称或 UUID"
                    ],
                    "limit": [
                        "type": "integer",
                        "description": "可选，返回推荐圈子数量上限（默认 5）",
                        "minimum": 1,
                        "maximum": 20
                    ]
                ],
                "required": ["content"],
                "additionalProperties": false
            ]
        ],
        [
            "name": "preview_x_thread",
            "description": "按 X 平台加权规则（ASCII=1, CJK/Emoji=2, URL=23, 上限 280）统计字数并预览智能 Thread 拆条片段。",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "text": [
                        "type": "string",
                        "description": "拟发布的推文或长文内容"
                    ]
                ],
                "required": ["text"],
                "additionalProperties": false
            ]
        ],
        [
            "name": "publish_note",
            "description": "通过运行中的 Dandrift 发布内容到指定出口。遵守用户配置策略（默认私域直发、公域自动转入悬浮窗确认）；如含公域出口或希望人工审核，推荐使用默认 auto 或显式 stage。",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "text": [
                        "type": "string",
                        "description": "正文内容（支持 Markdown 与 #tag）"
                    ],
                    "destinations": [
                        "type": "array",
                        "items": ["type": "string"],
                        "minItems": 1,
                        "description": "目标出口标识列表（支持 UUID、出口名称或唯一类型如 markdown/flomo/x/jike）"
                    ],
                    "image_paths": [
                        "type": "array",
                        "items": ["type": "string"],
                        "description": "可选，本地图片文件路径列表"
                    ],
                    "jike_topic_id": [
                        "type": "string",
                        "description": "可选，即刻目标圈子 ID"
                    ],
                    "mode": [
                        "type": "string",
                        "enum": ["auto", "stage"],
                        "description": "auto 遵循用户策略；stage 强制预填悬浮窗由用户确认"
                    ]
                ],
                "required": ["destinations"],
                "additionalProperties": false
            ]
        ],
        [
            "name": "stage_draft",
            "description": "显式将草稿与本地图片预填至 Dandrift 悬浮窗并唤起确认（若浮窗当前已有未提交草稿则返回 draft_conflict 错误，绝不覆盖）。",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "text": [
                        "type": "string",
                        "description": "草稿正文内容"
                    ],
                    "destinations": [
                        "type": "array",
                        "items": ["type": "string"],
                        "description": "可选，预选目标出口标识列表"
                    ],
                    "image_paths": [
                        "type": "array",
                        "items": ["type": "string"],
                        "description": "可选，本地图片文件路径列表"
                    ],
                    "jike_topic_id": [
                        "type": "string",
                        "description": "可选，即刻目标圈子 ID"
                    ]
                ],
                "additionalProperties": false
            ]
        ],
        [
            "name": "list_pending_retries",
            "description": "查询 Dandrift 本地待重试队列中的失败条目脱敏摘要（含 item_id、文本预览、图片数与失败出口错误原因）。",
            "inputSchema": [
                "type": "object",
                "properties": [String: Any](),
                "additionalProperties": false
            ]
        ],
        [
            "name": "retry_failed",
            "description": "按 item_id 触发指定待重试条目的增量重试，仅重发此前失败的出口，绝不重复发送已成功出口。",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "item_id": [
                        "type": "string",
                        "description": "待重试条目的 UUID"
                    ]
                ],
                "required": ["item_id"],
                "additionalProperties": false
            ]
        ]
        ]
    }
}

private extension Data {
    func trimmedWhitespaceAndCR() -> Data {
        var slice = self[...]
        while let first = slice.first, first == 0x20 || first == 0x09 || first == 0x0D {
            slice = slice.dropFirst()
        }
        while let last = slice.last, last == 0x20 || last == 0x09 || last == 0x0D {
            slice = slice.dropLast()
        }
        return Data(slice)
    }
}
