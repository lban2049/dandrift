import Foundation

/// 持久化在 `config.json` 中的完整应用配置与出口列表。
public struct StoredConfiguration: Codable, Equatable, Sendable {
    /// 应用级通用设置与记忆策略。
    public var settings: AppSettings

    /// 已配置的全部目标分发出口列表。
    public var destinations: [DestinationConfig]

    /// 创建配置快照模型。
    public init(
        settings: AppSettings = AppSettings(),
        destinations: [DestinationConfig] = []
    ) {
        self.settings = settings
        self.destinations = destinations
    }
}

/// 负责 `config.json` 持久化读写及敏感 Header 脱敏隔离的并发安全存储 Actor。
///
/// 在将配置写入磁盘前，所有 `isSecret == true` 的自定义 Header 明文值都会强制写入 `KeychainStoring`，
/// 并在落盘 JSON 中清空明文 `value`，仅保留 `keychainKey` 引用键。
public actor ConfigStore {
    /// 默认配置目录（`~/Library/Application Support/QuickRoute`）。
    public static var defaultDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("QuickRoute", isDirectory: true)
    }

    /// 配置文件所在目录。
    nonisolated public let directoryURL: URL

    /// 配置文件完整路径（`config.json`）。
    nonisolated public let configFileURL: URL

    private let keychain: any KeychainStoring

    /// 创建配置存储实例。
    /// - Parameters:
    ///   - directoryURL: 配置存储目录（单测应注入独立临时目录）。
    ///   - keychain: 凭据存储实现（生产使用 `KeychainStore`，单测使用 `InMemoryKeychainStore`）。
    public init(
        directoryURL: URL = ConfigStore.defaultDirectoryURL,
        keychain: any KeychainStoring
    ) {
        self.directoryURL = directoryURL
        self.configFileURL = directoryURL.appendingPathComponent("config.json", isDirectory: false)
        self.keychain = keychain
    }

    /// 读取完整配置；若配置文件尚不存在则返回默认配置。
    public func load() throws -> StoredConfiguration {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: configFileURL.path) else {
            return StoredConfiguration()
        }

        let data: Data
        do {
            data = try Data(contentsOf: configFileURL)
        } catch {
            throw AdapterError.fileSystemError(reason: "读取配置文件失败：\(error.localizedDescription)")
        }

        do {
            return try JSONDecoder().decode(StoredConfiguration.self, from: data)
        } catch {
            throw AdapterError.encodingError(reason: "解析配置文件失败：\(error.localizedDescription)")
        }
    }

    /// 持久化保存完整配置，并在写入前强制剥离所有敏感 Header 明文值至 Keychain。
    /// - Returns: 经过脱敏规范化后的已保存配置。
    @discardableResult
    public func save(_ configuration: StoredConfiguration) throws -> StoredConfiguration {
        let sanitized = try sanitizeAndPersistSecrets(in: configuration)
        try ensureDirectoryExists()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

        let data: Data
        do {
            data = try encoder.encode(sanitized)
        } catch {
            throw AdapterError.encodingError(reason: "编码配置文件失败：\(error.localizedDescription)")
        }

        do {
            try data.write(to: configFileURL, options: .atomic)
        } catch {
            throw AdapterError.fileSystemError(reason: "写入配置文件失败：\(error.localizedDescription)")
        }

        return sanitized
    }

    /// 读取应用级通用设置。
    public func loadSettings() throws -> AppSettings {
        try load().settings
    }

    /// 更新并保存应用级通用设置（保留现有出口列表）。
    public func saveSettings(_ settings: AppSettings) throws {
        var current = try load()
        current.settings = settings
        _ = try save(current)
    }

    /// 读取全部目标出口配置。
    public func loadDestinations() throws -> [DestinationConfig] {
        try load().destinations
    }

    /// 更新并保存目标出口配置列表（保留现有应用设置并执行敏感字段脱敏）。
    @discardableResult
    public func saveDestinations(_ destinations: [DestinationConfig]) throws -> [DestinationConfig] {
        var current = try load()
        current.destinations = destinations
        let saved = try save(current)
        return saved.destinations
    }

    /// 解析单条自定义 Header 的实际运行时值；若为敏感字段则从 `KeychainStoring` 读取。
    public func resolveHeaderValue(_ entry: CustomWebhookSettings.HeaderEntry) throws -> String? {
        guard entry.isSecret else {
            return entry.value
        }
        guard let keychainKey = entry.keychainKey, !keychainKey.isEmpty else {
            return nil
        }
        return try keychain.get(forKey: keychainKey)
    }

    private func sanitizeAndPersistSecrets(in configuration: StoredConfiguration) throws -> StoredConfiguration {
        var updated = configuration
        updated.destinations = try configuration.destinations.map { destination in
            var copy = destination
            if case var .customWebhook(webhookSettings) = destination.settings {
                webhookSettings.headers = try webhookSettings.headers.map { entry in
                    guard entry.isSecret else {
                        return entry
                    }

                    var sanitizedEntry = entry
                    let resolvedKey: String
                    if let existingKey = entry.keychainKey, !existingKey.isEmpty {
                        resolvedKey = existingKey
                    } else {
                        resolvedKey = "quickroute.webhook.\(destination.id.uuidString).header.\(entry.id.uuidString)"
                    }

                    if !entry.value.isEmpty {
                        do {
                            try keychain.set(entry.value, forKey: resolvedKey)
                        } catch {
                            throw AdapterError.fileSystemError(reason: "写入钥匙串凭据失败：\(error.localizedDescription)")
                        }
                    }

                    sanitizedEntry.keychainKey = resolvedKey
                    sanitizedEntry.value = ""
                    return sanitizedEntry
                }
                copy.settings = .customWebhook(webhookSettings)
            }
            return copy
        }
        return updated
    }

    private func ensureDirectoryExists() throws {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: directoryURL.path) {
            do {
                try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            } catch {
                throw AdapterError.fileSystemError(reason: "创建配置目录失败：\(error.localizedDescription)")
            }
        }
    }
}
