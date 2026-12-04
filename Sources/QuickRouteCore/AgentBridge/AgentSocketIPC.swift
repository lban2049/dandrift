import Darwin
import Dispatch
import Foundation

/// 抽象本地 Agent 桥接请求发送通道，便于 CLI 与 MCP Server 注入真实 Socket 或单测替身。
public protocol AgentBridgeTransport: Sendable {
    func send(_ request: AgentBridgeRequest) async throws -> AgentBridgeResponse
}

/// 基于原生 POSIX Unix Domain Socket + `DispatchSource` 的 NDJSON 本地服务端。
///
/// 安全约束：
/// - 仅监听本地 `AF_UNIX` 域套接字，绝不绑定任何 TCP 端口；
/// - Socket 文件权限严格设为 `0600`（仅当前用户可读写）；
/// - 启用 `SO_NOSIGPIPE` 防止客户端提前断连触发进程信号退出；
/// - 启动前仅清理陈旧无效的 `S_IFSOCK`，关闭时自动 `unlink` 套接字文件。
public final class AgentSocketServer: @unchecked Sendable {
    public typealias RequestHandler = @Sendable (AgentBridgeRequest) async -> AgentBridgeResponse

    public let socketURL: URL
    private let handler: RequestHandler

    private let lock = NSLock()
    private let acceptQueue = DispatchQueue(label: "com.quickroute.agent-socket.accept", qos: .userInitiated)
    private let clientQueue = DispatchQueue(label: "com.quickroute.agent-socket.client", qos: .userInitiated, attributes: .concurrent)
    private var listenFD: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var _isListening = false

    public var isListening: Bool {
        lock.withLock { _isListening }
    }

    public init(
        socketURL: URL,
        handler: @escaping RequestHandler
    ) {
        self.socketURL = socketURL
        self.handler = handler
    }

    deinit {
        stop()
    }

    /// 启动 Unix Domain Socket 监听。
    public func start() throws {
        try lock.withLock {
            if _isListening {
                return
            }

            let parentDir = socketURL.deletingLastPathComponent()
            do {
                try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            } catch {
                throw AgentBridgeError.executionFailed("创建 Socket 目录失败：\(error.localizedDescription)")
            }

            let path = socketURL.path
            var addr = sockaddr_un()
            let maxPathBytes = MemoryLayout.size(ofValue: addr.sun_path)
            let pathBytes = Array(path.utf8CString)
            guard pathBytes.count <= maxPathBytes else {
                throw AgentBridgeError.executionFailed("Unix Socket 路径过长（超过 \(maxPathBytes - 1) 字节）：\(path)")
            }

            try cleanupStaleSocketIfNeeded(at: path)

            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else {
                throw AgentBridgeError.executionFailed("创建 Unix Socket 失败（errno=\(errno)）。")
            }

            do {
                var noSigPipe: Int32 = 1
                _ = Darwin.setsockopt(
                    fd,
                    SOL_SOCKET,
                    SO_NOSIGPIPE,
                    &noSigPipe,
                    socklen_t(MemoryLayout<Int32>.size)
                )

                addr.sun_family = sa_family_t(AF_UNIX)
                withUnsafeMutableBytes(of: &addr.sun_path) { rawBuffer in
                    let dst = rawBuffer.bindMemory(to: CChar.self)
                    for idx in 0..<pathBytes.count {
                        dst[idx] = pathBytes[idx]
                    }
                }

                let bindRC = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                        Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
                    }
                }
                guard bindRC == 0 else {
                    let err = errno
                    throw AgentBridgeError.executionFailed("绑定 Unix Socket 失败（errno=\(err)）：\(String(cString: strerror(err)))")
                }

                guard Darwin.chmod(path, S_IRUSR | S_IWUSR) == 0 else {
                    let err = errno
                    throw AgentBridgeError.executionFailed("设置 Socket 权限 0600 失败（errno=\(err)）。")
                }

                let currentFlags = Darwin.fcntl(fd, F_GETFL, 0)
                if currentFlags >= 0 {
                    _ = Darwin.fcntl(fd, F_SETFL, currentFlags | O_NONBLOCK)
                }

                guard Darwin.listen(fd, 16) == 0 else {
                    let err = errno
                    throw AgentBridgeError.executionFailed("监听 Unix Socket 失败（errno=\(err)）。")
                }

                let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
                source.setEventHandler { [weak self] in
                    self?.acceptPendingConnections(on: fd)
                }
                source.setCancelHandler {
                    Darwin.close(fd)
                }

                self.listenFD = fd
                self.readSource = source
                self._isListening = true
                source.resume()
            } catch {
                Darwin.close(fd)
                _ = Darwin.unlink(path)
                throw error
            }
        }
    }

    /// 停止监听并清理套接字文件。
    public func stop() {
        let (sourceToCancel, pathToUnlink): (DispatchSourceRead?, String?) = lock.withLock {
            let source = readSource
            let shouldUnlink = _isListening || listenFD >= 0
            readSource = nil
            listenFD = -1
            _isListening = false
            return (source, shouldUnlink ? socketURL.path : nil)
        }

        sourceToCancel?.cancel()
        if let pathToUnlink {
            var st = stat()
            if Darwin.lstat(pathToUnlink, &st) == 0, (st.st_mode & S_IFMT) == S_IFSOCK {
                _ = Darwin.unlink(pathToUnlink)
            }
        }
    }

    // MARK: - Private Helpers

    private func cleanupStaleSocketIfNeeded(at path: String) throws {
        var st = stat()
        guard Darwin.lstat(path, &st) == 0 else {
            return
        }

        guard (st.st_mode & S_IFMT) == S_IFSOCK else {
            throw AgentBridgeError.executionFailed("Socket 路径已被非套接字文件占用：\(path)")
        }

        if AgentSocketClient.isSocketConnectable(at: URL(fileURLWithPath: path)) {
            throw AgentBridgeError.executionFailed("已有运行中的 Dandrift Agent Socket 正在监听：\(path)")
        }

        guard Darwin.unlink(path) == 0 else {
            let err = errno
            throw AgentBridgeError.executionFailed("清理陈旧 Socket 失败（errno=\(err)）。")
        }
    }

    private func acceptPendingConnections(on serverFD: Int32) {
        while true {
            let clientFD = Darwin.accept(serverFD, nil, nil)
            if clientFD < 0 {
                let err = errno
                if err == EAGAIN || err == EWOULDBLOCK || err == EINTR {
                    break
                }
                break
            }

            var noSigPipe: Int32 = 1
            _ = Darwin.setsockopt(
                clientFD,
                SOL_SOCKET,
                SO_NOSIGPIPE,
                &noSigPipe,
                socklen_t(MemoryLayout<Int32>.size)
            )
            let flags = Darwin.fcntl(clientFD, F_GETFL, 0)
            if flags >= 0, (flags & O_NONBLOCK) != 0 {
                _ = Darwin.fcntl(clientFD, F_SETFL, flags & ~O_NONBLOCK)
            }

            let requestHandler = handler
            clientQueue.async {
                Self.handleClientConnection(fd: clientFD, handler: requestHandler)
            }
        }
    }

    private static func handleClientConnection(fd: Int32, handler: @escaping RequestHandler) {
        guard let lineData = readNDJSONLine(from: fd, maxBytes: 4 * 1024 * 1024) else {
            Darwin.close(fd)
            return
        }

        Task {
            let response: AgentBridgeResponse
            do {
                let request = try AgentBridgeJSONCoder.makeDecoder().decode(AgentBridgeRequest.self, from: lineData)
                response = await handler(request)
            } catch {
                response = AgentBridgeResponse.failure(
                    id: "",
                    action: nil,
                    error: .invalidRequest("请求 JSON 解析失败：\(error.localizedDescription)")
                )
            }

            if var responseData = try? AgentBridgeJSONCoder.makeEncoder().encode(response) {
                responseData.append(0x0A)
                _ = writeAll(fd: fd, data: responseData)
            }
            Darwin.close(fd)
        }
    }
}

/// 连接运行中 `Dandrift.app` Unix Domain Socket 的客户端实现。
public struct AgentSocketClient: AgentBridgeTransport, Sendable {
    public let socketURL: URL
    public let timeout: TimeInterval

    public init(socketURL: URL, timeout: TimeInterval = 60) {
        self.socketURL = socketURL
        self.timeout = timeout
    }

    /// 探测指定路径的 Unix Domain Socket 当前是否有存活监听者。
    public static func isSocketConnectable(at socketURL: URL) -> Bool {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            return false
        }
        defer { Darwin.close(fd) }

        var addr = sockaddr_un()
        let pathBytes = Array(socketURL.path.utf8CString)
        guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            return false
        }
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuffer in
            let dst = rawBuffer.bindMemory(to: CChar.self)
            for idx in 0..<pathBytes.count {
                dst[idx] = pathBytes[idx]
            }
        }

        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return rc == 0
    }

    public func send(_ request: AgentBridgeRequest) async throws -> AgentBridgeResponse {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let response = try sendSynchronously(request)
                    continuation.resume(returning: response)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func sendSynchronously(_ request: AgentBridgeRequest) throws -> AgentBridgeResponse {
        let path = socketURL.path
        var addr = sockaddr_un()
        let pathBytes = Array(path.utf8CString)
        guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            throw AgentBridgeError.connectionFailed("Unix Socket 路径过长：\(path)")
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw AgentBridgeError.connectionFailed("创建客户端 Socket 失败（errno=\(errno)）。")
        }
        defer { Darwin.close(fd) }

        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        let clampedTimeout = max(1.0, timeout)
        var tv = timeval(
            tv_sec: Int(clampedTimeout),
            tv_usec: Int32((clampedTimeout - floor(clampedTimeout)) * 1_000_000)
        )
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuffer in
            let dst = rawBuffer.bindMemory(to: CChar.self)
            for idx in 0..<pathBytes.count {
                dst[idx] = pathBytes[idx]
            }
        }

        let connectRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectRC == 0 else {
            let err = errno
            if err == ENOENT || err == ECONNREFUSED {
                throw AgentBridgeError.connectionFailed(
                    "无法连接到 Dandrift（\(path)）。请确认 Dandrift 已运行并在「设置 → 本地 Agent 接入」开启开关（或附加 --launch 参数自动拉起）。"
                )
            }
            if err == EACCES {
                throw AgentBridgeError.connectionFailed("无权限访问 Socket：\(path)")
            }
            throw AgentBridgeError.connectionFailed("连接 Dandrift Socket 失败（errno=\(err)）：\(String(cString: strerror(err)))")
        }

        var payload = try AgentBridgeJSONCoder.makeEncoder().encode(request)
        payload.append(0x0A)
        guard writeAll(fd: fd, data: payload) else {
            throw AgentBridgeError.connectionFailed("写入 Socket 请求失败。")
        }

        guard let responseData = readNDJSONLine(from: fd, maxBytes: 8 * 1024 * 1024) else {
            throw AgentBridgeError.connectionFailed("读取 Dandrift 响应超时或连接被关闭。")
        }

        do {
            return try AgentBridgeJSONCoder.makeDecoder().decode(AgentBridgeResponse.self, from: responseData)
        } catch {
            throw AgentBridgeError.executionFailed("解析宿主响应失败：\(error.localizedDescription)")
        }
    }
}

// MARK: - Low-Level FD Helpers

private func readNDJSONLine(from fd: Int32, maxBytes: Int) -> Data? {
    var buffer = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)

    while buffer.count < maxBytes {
        let bytesRead = Darwin.read(fd, &chunk, chunk.count)
        if bytesRead > 0 {
            if let newlineIdx = chunk[0..<bytesRead].firstIndex(of: 0x0A) {
                buffer.append(contentsOf: chunk[0..<newlineIdx])
                return buffer
            }
            buffer.append(contentsOf: chunk[0..<bytesRead])
        } else if bytesRead == 0 {
            return buffer.isEmpty ? nil : buffer
        } else {
            if errno == EINTR {
                continue
            }
            return nil
        }
    }
    return nil
}

private func writeAll(fd: Int32, data: Data) -> Bool {
    data.withUnsafeBytes { rawBuffer in
        guard let baseAddress = rawBuffer.baseAddress else {
            return true
        }
        var totalWritten = 0
        while totalWritten < rawBuffer.count {
            let written = Darwin.write(fd, baseAddress.advanced(by: totalWritten), rawBuffer.count - totalWritten)
            if written > 0 {
                totalWritten += written
            } else if written < 0 && errno == EINTR {
                continue
            } else {
                return false
            }
        }
        return true
    }
}
