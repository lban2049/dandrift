import Foundation

/// QuickRoute 运行时环境定义，用于严格隔离开发调试与日常发布版的数据目录与钥匙串凭据。
public enum QuickRouteEnvironment: String, Codable, Equatable, Sendable {
    /// 开发调试环境：独立使用 `QuickRoute-Dev` 目录与 `com.quickroute.app.dev` 钥匙串服务。
    case development

    /// 日常发布环境：使用正式 `QuickRoute` 目录与 `com.quickroute.app` 钥匙串服务。
    case release

    /// 根据当前主 Bundle ID 与进程环境变量解析运行时环境。
    public static var current: QuickRouteEnvironment {
        resolve(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            environment: ProcessInfo.processInfo.environment
        )
    }

    /// 解析运行时环境（可注入参数以便单元测试覆盖）。
    ///
    /// 解析优先级：
    /// 1. `QUICKROUTE_ENV` 环境变量（`dev`/`development` -> `.development`，`release`/`prod`/`production` -> `.release`）；
    /// 2. `bundleIdentifier == "com.quickroute.app"` -> `.release`；
    /// 3. 其余情况（包含 `com.quickroute.app.dev`、裸可执行文件 `swift run` 或单测进程）默认解析为 `.development`，防止误写发布环境数据。
    public static func resolve(
        bundleIdentifier: String?,
        environment: [String: String] = [:]
    ) -> QuickRouteEnvironment {
        if let rawOverride = environment["QUICKROUTE_ENV"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !rawOverride.isEmpty {
            switch rawOverride {
            case "dev", "development":
                return .development
            case "release", "prod", "production":
                return .release
            default:
                break
            }
        }

        let normalizedBundleID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalizedBundleID == "com.quickroute.app" {
            return .release
        }

        return .development
    }

    /// 是否处于开发环境。
    public var isDevelopment: Bool {
        self == .development
    }

    /// 面向 UI 展示的环境应用名称。
    public var displayName: String {
        switch self {
        case .development:
            return "Dandrift Dev"
        case .release:
            return "Dandrift"
        }
    }

    /// 对应环境的标准 Bundle Identifier。
    public var bundleIdentifier: String {
        switch self {
        case .development:
            return "com.quickroute.app.dev"
        case .release:
            return "com.quickroute.app"
        }
    }

    /// Application Support 下的独立子目录名称。
    public var applicationSupportDirectoryName: String {
        switch self {
        case .development:
            return "QuickRoute-Dev"
        case .release:
            return "QuickRoute"
        }
    }

    /// Caches 下的独立子目录名称。
    public var cachesDirectoryName: String {
        switch self {
        case .development:
            return "QuickRoute-Dev"
        case .release:
            return "QuickRoute"
        }
    }

    /// 写入系统 Keychain 时使用的 `kSecAttrService` 隔离标识。
    public var keychainService: String {
        bundleIdentifier
    }

    /// 返回当前环境隔离的 Application Support 目录 URL。
    public func applicationSupportDirectoryURL(baseAppSupportURL: URL? = nil) -> URL {
        let baseURL = baseAppSupportURL ?? Self.systemApplicationSupportURL()
        return baseURL.appendingPathComponent(applicationSupportDirectoryName, isDirectory: true)
    }

    /// 返回当前环境隔离的 Caches 目录 URL。
    public func cachesDirectoryURL(baseCachesURL: URL? = nil) -> URL {
        let baseURL = baseCachesURL ?? Self.systemCachesURL()
        return baseURL.appendingPathComponent(cachesDirectoryName, isDirectory: true)
    }

    /// 返回当前环境隔离的临时截图媒体目录 URL（`.../tmp-media`）。
    public func tmpMediaDirectoryURL(baseCachesURL: URL? = nil) -> URL {
        cachesDirectoryURL(baseCachesURL: baseCachesURL)
            .appendingPathComponent("tmp-media", isDirectory: true)
    }

    /// 返回当前环境隔离的失败待重试媒体保护目录 URL（`.../retry-media`）。
    public func retryMediaDirectoryURL(baseAppSupportURL: URL? = nil) -> URL {
        applicationSupportDirectoryURL(baseAppSupportURL: baseAppSupportURL)
            .appendingPathComponent("retry-media", isDirectory: true)
    }

    /// 返回当前环境隔离的本地 Agent Unix Domain Socket URL（`.../agent.sock`）。
    public func agentSocketURL(baseAppSupportURL: URL? = nil) -> URL {
        applicationSupportDirectoryURL(baseAppSupportURL: baseAppSupportURL)
            .appendingPathComponent("agent.sock", isDirectory: false)
    }

    /// 为独立 CLI / MCP 进程解析目标运行时环境。
    ///
    /// 解析优先级：
    /// 1. 显式传入的 `--env` 参数（`dev`/`development`、`release`/`prod`/`production`）；
    /// 2. `QUICKROUTE_ENV` 环境变量；
    /// 3. 可执行文件真实路径（位于 `Dandrift-Dev.app/` 内默认 `.development`，位于 `Dandrift.app/` 内默认 `.release`，其余默认 `.development`）。
    public static func resolveForCLI(
        explicitEnv: String? = nil,
        executablePath: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> QuickRouteEnvironment {
        if let explicitEnv {
            let trimmed = explicitEnv.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !trimmed.isEmpty {
                switch trimmed {
                case "dev", "development":
                    return .development
                case "release", "prod", "production":
                    return .release
                default:
                    throw AgentBridgeError.invalidRequest("不支持的环境参数 '\(explicitEnv)'，请使用 dev 或 release。")
                }
            }
        }

        if let rawEnv = environment["QUICKROUTE_ENV"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !rawEnv.isEmpty {
            switch rawEnv {
            case "dev", "development":
                return .development
            case "release", "prod", "production":
                return .release
            default:
                break
            }
        }

        if let executablePath, !executablePath.isEmpty {
            let resolvedPath = URL(fileURLWithPath: executablePath).resolvingSymlinksInPath().path
            if resolvedPath.contains("/Dandrift-Dev.app/") {
                return .development
            }
            if resolvedPath.contains("/Dandrift.app/") {
                return .release
            }
        }

        return .development
    }

    private static func systemApplicationSupportURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    private static func systemCachesURL() -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches", isDirectory: true)
    }
}
