import Foundation
import QuickRouteCore

/// 构造全部出口适配器所需的共享依赖集合。
public struct AdapterDependencies: Sendable {
    /// Keychain 凭据存取服务。
    public let keychain: any KeychainStoring

    /// HTTP 网络传输层。
    public let httpTransport: any HTTPTransport

    /// 系统剪贴板读写服务。
    public let clipboard: any ClipboardServicing

    /// 外部 URL / 默认浏览器打开服务。
    public let workspace: any WorkspaceOpening

    /// 当前时间提供者。
    public let dateProvider: any DateProviding

    /// 可选外部图床上传服务。
    public let mediaHost: any MediaHosting

    /// 创建一个适配器依赖注入容器。
    public init(
        keychain: any KeychainStoring,
        httpTransport: any HTTPTransport,
        clipboard: any ClipboardServicing,
        workspace: any WorkspaceOpening,
        dateProvider: any DateProviding = SystemDateProvider(),
        mediaHost: any MediaHosting = NoopMediaHost()
    ) {
        self.keychain = keychain
        self.httpTransport = httpTransport
        self.clipboard = clipboard
        self.workspace = workspace
        self.dateProvider = dateProvider
        self.mediaHost = mediaHost
    }
}

/// 统一管理出口适配器工厂与实例构建的注册表。
///
/// M3 已接入 `MarkdownAdapter`、`FlomoAdapter` 与 `CustomWebhookAdapter`；
/// M4 将在此继续接入 `XAdapter` 与 `JikeAdapter`。
public struct AdapterRegistry: Sendable {
    /// 按配置与共享依赖构建具体适配器的工厂闭包类型。
    public typealias AdapterFactory = @Sendable (DestinationConfig, AdapterDependencies) -> (any DestinationAdapter)?

    /// 注入给各适配器的共享外部依赖。
    public let dependencies: AdapterDependencies

    private let factories: [DestinationKind: AdapterFactory]

    /// 创建适配器注册表。
    /// - Parameters:
    ///   - dependencies: 共享依赖集合。
    ///   - factories: 自定义或测试覆盖工厂映射；未指定时按内置默认工厂解析。
    public init(
        dependencies: AdapterDependencies,
        factories: [DestinationKind: AdapterFactory] = [:]
    ) {
        self.dependencies = dependencies
        self.factories = Self.defaultFactories.merging(factories) { _, custom in custom }
    }

    /// 判断当前注册表是否已为指定出口类型注册构建工厂。
    public func supports(_ kind: DestinationKind) -> Bool {
        factories[kind] != nil
    }

    /// 根据单个出口配置构建对应 `DestinationAdapter` 实例；若对应类型尚未接入实现则返回 `nil`。
    public func makeAdapter(for config: DestinationConfig) -> (any DestinationAdapter)? {
        guard let factory = factories[config.kind] else {
            return nil
        }
        return factory(config, dependencies)
    }

    /// 批量构建出口适配器列表。
    /// - Parameters:
    ///   - configs: 出口配置数组。
    ///   - enabledOnly: 为 `true` 时仅构建 `isEnabled == true` 的出口配置（默认 `true`）。
    public func makeAdapters(
        for configs: [DestinationConfig],
        enabledOnly: Bool = true
    ) -> [any DestinationAdapter] {
        configs
            .filter { !enabledOnly || $0.isEnabled }
            .compactMap { makeAdapter(for: $0) }
    }

    /// 内置出口适配器工厂映射（M3 已注册 `.markdown`、`.flomo` 与 `.customWebhook`）。
    private static var defaultFactories: [DestinationKind: AdapterFactory] {
        [
            .markdown: { config, dependencies in
                MarkdownAdapter(config: config, dateProvider: dependencies.dateProvider)
            },
            .flomo: { config, dependencies in
                guard config.kind == .flomo, case .flomo = config.settings else {
                    return nil
                }
                return FlomoAdapter(
                    config: config,
                    keychain: dependencies.keychain,
                    httpTransport: dependencies.httpTransport,
                    mediaHost: dependencies.mediaHost,
                    dateProvider: dependencies.dateProvider
                )
            },
            .customWebhook: { config, dependencies in
                CustomWebhookAdapter(config: config, dependencies: dependencies)
            }
        ]
    }
}
