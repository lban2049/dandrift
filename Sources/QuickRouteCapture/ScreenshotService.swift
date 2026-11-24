import Foundation
import QuickRouteCore

/// 子进程执行结果封装。
public struct ProcessExecutionResult: Equatable, Sendable {
    /// 子进程退出状态码。
    public let terminationStatus: Int32

    /// 标准错误输出文本。
    public let standardError: String

    /// 创建一个子进程执行结果。
    public init(terminationStatus: Int32, standardError: String = "") {
        self.terminationStatus = terminationStatus
        self.standardError = standardError
    }
}

/// 异步子进程执行抽象协议，便于在单元测试中隔离外部命令调用。
public protocol ProcessRunning: Sendable {
    /// 执行指定可执行文件并异步返回退出状态与标准错误输出。
    func run(executableURL: URL, arguments: [String]) async throws -> ProcessExecutionResult
}

/// 基于 `Foundation.Process` 的默认异步非阻塞子进程执行器。
public struct SystemProcessRunner: ProcessRunning {
    /// 创建默认系统子进程执行器。
    public init() {}

    /// 异步启动子进程并等待其结束，不阻塞并发协作线程池。
    public func run(executableURL: URL, arguments: [String]) async throws -> ProcessExecutionResult {
        let state = RunnerState(executableURL: executableURL, arguments: arguments)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.start(continuation: continuation)
            }
        } onCancel: {
            state.terminateIfRunning()
        }
    }
}

/// 交互式区域截图结果。
public enum ScreenshotResult: Equatable, Sendable {
    /// 成功截取区域并保存为临时 PNG 附件。
    case captured(AttachmentImage)

    /// 用户主动取消（如按下 Esc），未生成有效截图。
    case cancelled
}

/// 系统交互式截图服务，负责调用 `screencapture -i` 并将结果落盘到 `TempMediaStore`。
public struct ScreenshotService: Sendable {
    /// macOS 系统自带截图工具路径。
    public static let defaultExecutableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")

    private let tempMediaStore: TempMediaStore
    private let processRunner: any ProcessRunning
    private let dateProvider: any DateProviding
    private let executableURL: URL

    /// 创建截图服务实例。
    /// - Parameters:
    ///   - tempMediaStore: 临时媒体文件存储，用于确定截图落盘目录。
    ///   - processRunner: 子进程执行器，默认使用 `SystemProcessRunner`。
    ///   - dateProvider: 时间提供者，用于生成 `AttachmentImage.createdAt`。
    ///   - executableURL: 截图可执行文件路径，默认 `/usr/sbin/screencapture`。
    public init(
        tempMediaStore: TempMediaStore = TempMediaStore(),
        processRunner: any ProcessRunning = SystemProcessRunner(),
        dateProvider: any DateProviding = SystemDateProvider(),
        executableURL: URL = ScreenshotService.defaultExecutableURL
    ) {
        self.tempMediaStore = tempMediaStore
        self.processRunner = processRunner
        self.dateProvider = dateProvider
        self.executableURL = executableURL
    }

    /// 触发一次交互式区域框选截图（`screencapture -i`）。
    ///
    /// - Returns: 若用户完成框选并生成非空 PNG，返回 `.captured(AttachmentImage)`；
    ///   若用户按 `Esc` 取消（未生成文件或仅产生 0 字节文件），清理空文件后返回 `.cancelled`。
    /// - Throws: 当目录创建失败或子进程启动/执行异常时抛出 `AdapterError`。
    public func captureInteractive() async throws -> ScreenshotResult {
        let tmpDirectory = tempMediaStore.tmpDirectory
        do {
            try FileManager.default.createDirectory(at: tmpDirectory, withIntermediateDirectories: true)
        } catch {
            throw AdapterError.fileSystemError(reason: "创建截图临时目录失败：\(error.localizedDescription)")
        }

        let targetURL = tmpDirectory.appendingPathComponent(
            "screenshot-\(UUID().uuidString).png",
            isDirectory: false
        )

        let result: ProcessExecutionResult
        do {
            result = try await processRunner.run(
                executableURL: executableURL,
                arguments: ["-i", targetURL.path]
            )
        } catch {
            removeFileIfExists(at: targetURL)
            if let adapterError = error as? AdapterError {
                throw adapterError
            }
            throw AdapterError.handoffFailed(reason: "启动截图进程失败：\(error.localizedDescription)")
        }

        let trimmedStderr = result.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileSize = existingFileSize(at: targetURL)

        if result.terminationStatus == 0 {
            if let fileSize, fileSize > 0 {
                let attachment = AttachmentImage(
                    localURL: targetURL,
                    mimeType: "image/png",
                    createdAt: dateProvider.now
                )
                return .captured(attachment)
            }
            removeFileIfExists(at: targetURL)
            return .cancelled
        }

        // macOS `screencapture -i` 在用户按 Esc 取消时通常返回退出码 1 且标准错误为空。
        if result.terminationStatus == 1, trimmedStderr.isEmpty, (fileSize ?? 0) == 0 {
            removeFileIfExists(at: targetURL)
            return .cancelled
        }

        removeFileIfExists(at: targetURL)
        if trimmedStderr.isEmpty {
            throw AdapterError.handoffFailed(
                reason: "截图进程异常退出（退出码 \(result.terminationStatus)）。"
            )
        }
        throw AdapterError.handoffFailed(
            reason: "截图进程执行失败（退出码 \(result.terminationStatus)）：\(trimmedStderr)"
        )
    }

    private func existingFileSize(at url: URL) -> UInt64? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let sizeNumber = attributes[.size] as? NSNumber else {
            return 0
        }
        return sizeNumber.uint64Value
    }

    private func removeFileIfExists(at url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

private final class RunnerState: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private let stderrPipe: Pipe
    private var stderrBuffer = Data()
    private var continuation: CheckedContinuation<ProcessExecutionResult, Error>?
    private var hasFinished = false

    init(executableURL: URL, arguments: [String]) {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = FileHandle.nullDevice

        self.process = process
        self.stderrPipe = stderrPipe
    }

    func start(continuation: CheckedContinuation<ProcessExecutionResult, Error>) {
        lock.withLock {
            self.continuation = continuation
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let self else { return }
            self.lock.withLock {
                self.stderrBuffer.append(chunk)
            }
        }

        process.terminationHandler = { [weak self] finishedProcess in
            guard let self else { return }
            self.stderrPipe.fileHandleForReading.readabilityHandler = nil
            let remaining = self.stderrPipe.fileHandleForReading.readDataToEndOfFile()

            let (cont, errorString): (CheckedContinuation<ProcessExecutionResult, Error>?, String) = self.lock.withLock {
                if !remaining.isEmpty {
                    self.stderrBuffer.append(remaining)
                }
                guard !self.hasFinished else {
                    return (nil, "")
                }
                self.hasFinished = true
                let text = String(data: self.stderrBuffer, encoding: .utf8) ?? ""
                let pending = self.continuation
                self.continuation = nil
                return (pending, text)
            }

            cont?.resume(returning: ProcessExecutionResult(
                terminationStatus: finishedProcess.terminationStatus,
                standardError: errorString
            ))
        }

        do {
            try process.run()
        } catch {
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil
            let pending: CheckedContinuation<ProcessExecutionResult, Error>? = lock.withLock {
                guard !hasFinished else { return nil }
                hasFinished = true
                let cont = continuation
                self.continuation = nil
                return cont
            }
            pending?.resume(throwing: error)
        }
    }

    func terminateIfRunning() {
        let shouldTerminate = lock.withLock { !hasFinished && process.isRunning }
        if shouldTerminate {
            process.terminate()
        }
    }
}
