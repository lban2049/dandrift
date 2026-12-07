import Foundation

/// CLI 软链安装状态（同时适用于主命令 `dft` 与向后兼容别名 `dandrift`）。
public enum AgentCLISymlinkInstallState: Equatable, Sendable {
    case installedCurrent
    case installedOtherTarget
    case notInstalled
    case conflictRegularFile
}

/// 向后兼容别名软链（`dandrift`）在安装过程中的处理结果。
public enum AgentCLILegacyAliasOutcome: Equatable, Sendable {
    case installed
    case skippedConflictRegularFile
}

/// 指定目录中 `dft` 主软链与 `dandrift` 兼容别名软链的检查快照。
public struct AgentCLISymlinkInspection: Equatable, Sendable {
    public let primaryState: AgentCLISymlinkInstallState
    public let legacyAliasState: AgentCLISymlinkInstallState
    public let primaryPath: String
    public let legacyAliasPath: String

    public init(
        primaryState: AgentCLISymlinkInstallState,
        legacyAliasState: AgentCLISymlinkInstallState,
        primaryPath: String,
        legacyAliasPath: String
    ) {
        self.primaryState = primaryState
        self.legacyAliasState = legacyAliasState
        self.primaryPath = primaryPath
        self.legacyAliasPath = legacyAliasPath
    }
}

/// CLI 软链安装结果。
public struct AgentCLISymlinkInstallResult: Equatable, Sendable {
    public let primaryPath: String
    public let legacyAliasPath: String
    public let legacyAliasOutcome: AgentCLILegacyAliasOutcome

    public init(
        primaryPath: String,
        legacyAliasPath: String,
        legacyAliasOutcome: AgentCLILegacyAliasOutcome
    ) {
        self.primaryPath = primaryPath
        self.legacyAliasPath = legacyAliasPath
        self.legacyAliasOutcome = legacyAliasOutcome
    }
}

/// 管理 `~/.local/bin/dft` 主软链与 `~/.local/bin/dandrift` 向后兼容别名软链的纯 Foundation 工具。
public enum AgentCLISymlinkManager: Sendable {
    public static let primaryCommandName = "dft"
    public static let legacyAliasCommandName = "dandrift"

    public static func defaultBinDirectoryURL(homeDirectoryPath: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: homeDirectoryPath, isDirectory: true)
            .appendingPathComponent(".local/bin", isDirectory: true)
    }

    public static func primarySymlinkURL(in binDirectoryURL: URL = defaultBinDirectoryURL()) -> URL {
        binDirectoryURL.appendingPathComponent(primaryCommandName, isDirectory: false)
    }

    public static func legacyAliasSymlinkURL(in binDirectoryURL: URL = defaultBinDirectoryURL()) -> URL {
        binDirectoryURL.appendingPathComponent(legacyAliasCommandName, isDirectory: false)
    }

    public static func inspect(
        binDirectoryURL: URL = defaultBinDirectoryURL(),
        targetExecutablePath: String
    ) -> AgentCLISymlinkInspection {
        let primaryURL = primarySymlinkURL(in: binDirectoryURL)
        let legacyURL = legacyAliasSymlinkURL(in: binDirectoryURL)
        return AgentCLISymlinkInspection(
            primaryState: inspectEntry(at: primaryURL, targetExecutablePath: targetExecutablePath),
            legacyAliasState: inspectEntry(at: legacyURL, targetExecutablePath: targetExecutablePath),
            primaryPath: primaryURL.path,
            legacyAliasPath: legacyURL.path
        )
    }

    /// 安装或更新主命令软链 `dft`，并同步维护向后兼容别名软链 `dandrift`。
    ///
    /// - Note:
    ///   - 若 `dft` 目标路径已存在非软链普通文件或目录，拒绝覆盖并抛出错误，避免破坏用户文件。
    ///   - 若 `dandrift` 路径存在非软链普通文件或目录，保留用户文件不覆盖，并在返回值中标记 `.skippedConflictRegularFile`。
    @discardableResult
    public static func install(
        binDirectoryURL: URL = defaultBinDirectoryURL(),
        targetExecutablePath: String
    ) throws -> AgentCLISymlinkInstallResult {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: targetExecutablePath) else {
            throw AdapterError.fileSystemError(reason: "未找到内置 CLI 可执行文件：\(targetExecutablePath)")
        }

        try fm.createDirectory(at: binDirectoryURL, withIntermediateDirectories: true)

        let primaryURL = primarySymlinkURL(in: binDirectoryURL)
        switch inspectEntry(at: primaryURL, targetExecutablePath: targetExecutablePath) {
        case .conflictRegularFile:
            throw AdapterError.fileSystemError(
                reason: "目标路径已存在非软链文件（\(primaryURL.path)），请手动检查后重试。"
            )
        case .installedCurrent, .installedOtherTarget:
            try fm.removeItem(at: primaryURL)
        case .notInstalled:
            break
        }
        try fm.createSymbolicLink(atPath: primaryURL.path, withDestinationPath: targetExecutablePath)

        let legacyURL = legacyAliasSymlinkURL(in: binDirectoryURL)
        let legacyOutcome: AgentCLILegacyAliasOutcome
        switch inspectEntry(at: legacyURL, targetExecutablePath: targetExecutablePath) {
        case .conflictRegularFile:
            legacyOutcome = .skippedConflictRegularFile
        case .installedCurrent, .installedOtherTarget:
            try fm.removeItem(at: legacyURL)
            try fm.createSymbolicLink(atPath: legacyURL.path, withDestinationPath: targetExecutablePath)
            legacyOutcome = .installed
        case .notInstalled:
            try fm.createSymbolicLink(atPath: legacyURL.path, withDestinationPath: targetExecutablePath)
            legacyOutcome = .installed
        }

        return AgentCLISymlinkInstallResult(
            primaryPath: primaryURL.path,
            legacyAliasPath: legacyURL.path,
            legacyAliasOutcome: legacyOutcome
        )
    }

    private static func inspectEntry(
        at linkURL: URL,
        targetExecutablePath: String
    ) -> AgentCLISymlinkInstallState {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: linkURL.path),
              let fileType = attrs[.type] as? FileAttributeType else {
            return .notInstalled
        }

        guard fileType == .typeSymbolicLink else {
            return .conflictRegularFile
        }

        let resolvedTarget = URL(fileURLWithPath: linkURL.path).resolvingSymlinksInPath().standardizedFileURL.path
        let currentTarget = URL(fileURLWithPath: targetExecutablePath).resolvingSymlinksInPath().standardizedFileURL.path
        return (resolvedTarget == currentTarget) ? .installedCurrent : .installedOtherTarget
    }
}
