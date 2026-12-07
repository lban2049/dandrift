import Foundation

/// 目标分发出口类型。
public enum DestinationKind: String, Codable, CaseIterable, Sendable {
    /// 本地 Markdown / Obsidian 目录写入。
    case markdown
    /// flomo Webhook 写入。
    case flomo
    /// X（OAuth 2.0 PKCE、Typefully API、Buffer API 或网页 Intent 兜底）。
    case x
    /// 即刻（网页会话扫码直发 + 半自动剪贴板兜底）。
    case jike
    /// 自定义 HTTP / Webhook 模板接口。
    case customWebhook
}

/// 单个分发出口的完整持久化配置。
public struct DestinationConfig: Identifiable, Codable, Equatable, Sendable {
    /// 出口实例唯一标识。
    public let id: UUID

    /// 出口类型。
    public var kind: DestinationKind

    /// 用户可见显示名称。
    public var name: String

    /// 是否启用该出口（停用后不在浮窗显示）。
    public var isEnabled: Bool

    /// 是否属于公域社交出口（用于防误发勾选策略）。
    public var isPublicChannel: Bool

    /// 决定浮窗芯片展示顺序。
    public var sortOrder: Int

    /// 对应出口类型的具体配置参数。
    public var settings: DestinationSettings

    /// 创建一个出口配置实例。
    public init(
        id: UUID = UUID(),
        kind: DestinationKind,
        name: String,
        isEnabled: Bool = true,
        isPublicChannel: Bool,
        sortOrder: Int = 0,
        settings: DestinationSettings
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.isEnabled = isEnabled
        self.isPublicChannel = isPublicChannel
        self.sortOrder = sortOrder
        self.settings = settings
    }
}

/// 按出口类型区分的具体配置枚举。
public enum DestinationSettings: Codable, Equatable, Sendable {
    /// 本地 Markdown 配置。
    case markdown(MarkdownDestinationSettings)
    /// flomo 配置。
    case flomo(FlomoDestinationSettings)
    /// X 配置。
    case x(XDestinationSettings)
    /// 即刻配置。
    case jike(JikeDestinationSettings)
    /// 自定义 HTTP / Webhook 配置。
    case customWebhook(CustomWebhookSettings)
}

/// 本地 Markdown / Obsidian 出口配置。
public struct MarkdownDestinationSettings: Codable, Equatable, Sendable {
    /// Markdown 文件写入模式。
    public enum WriteMode: String, Codable, CaseIterable, Sendable {
        /// 按日追加到 Daily Note 文件。
        case appendDailyNote
        /// 每条捕捉创建独立 `.md` 文件。
        case newFilePerCapture
    }

    /// 图片链接引用语法风格。
    public enum ImageLinkStyle: String, Codable, CaseIterable, Sendable {
        /// 标准 Markdown 语法：`![](attachments/xxx.png)`。
        case standardMarkdown
        /// Obsidian Wikilink 语法：`![[xxx.png]]`。
        case obsidianWikilink
    }

    /// 授权选择的根目录路径。
    public var rootDirectoryPath: String

    /// Security-Scoped Bookmark 数据（可选）。
    public var bookmarkData: Data?

    /// 写入模式。
    public var writeMode: WriteMode

    /// Daily Note 文件名格式（支持子目录）。
    public var dailyFilePattern: String

    /// 独立文件模式下文件名格式。
    public var newFilePattern: String

    /// 附件保存相对子目录名。
    public var attachmentsSubdir: String

    /// 图片引用语法风格。
    public var imageLinkStyle: ImageLinkStyle

    /// 单条内容格式化模板。
    public var entryTemplate: String

    /// 新建文件时写入的可选 YAML Frontmatter 模板。
    public var frontmatterTemplate: String?

    /// 是否自动附带 `#tag` 行。
    public var appendTagsLine: Bool

    /// 创建本地 Markdown 出口配置。
    public init(
        rootDirectoryPath: String = "",
        bookmarkData: Data? = nil,
        writeMode: WriteMode = .appendDailyNote,
        dailyFilePattern: String = "yyyy-MM-dd'.md'",
        newFilePattern: String = "yyyy-MM-dd-HHmmss'.md'",
        attachmentsSubdir: String = "attachments",
        imageLinkStyle: ImageLinkStyle = .standardMarkdown,
        entryTemplate: String = "- {{HH:mm}} {{text}}\n{{images}}",
        frontmatterTemplate: String? = nil,
        appendTagsLine: Bool = false
    ) {
        self.rootDirectoryPath = rootDirectoryPath
        self.bookmarkData = bookmarkData
        self.writeMode = writeMode
        self.dailyFilePattern = dailyFilePattern
        self.newFilePattern = newFilePattern
        self.attachmentsSubdir = attachmentsSubdir
        self.imageLinkStyle = imageLinkStyle
        self.entryTemplate = entryTemplate
        self.frontmatterTemplate = frontmatterTemplate
        self.appendTagsLine = appendTagsLine
    }
}

/// flomo Webhook 出口配置。
public struct FlomoDestinationSettings: Codable, Equatable, Sendable {
    /// 携带图片时的处理策略。
    public enum ImageFallbackMode: String, Codable, CaseIterable, Sendable {
        /// P0 默认：仅发正文并返回 `.warning` 提示，不静默忽略图片。
        case textOnlyWithNotice
        /// 当注入的 `MediaHosting.isConfigured == true` 时先传图再拼入 Markdown 链接。
        case uploadToMediaHost
    }

    /// Keychain 中保存 Webhook URL 的引用键名。
    public var webhookKeychainKey: String

    /// 带图处理策略。
    public var imageFallbackMode: ImageFallbackMode

    /// 创建 flomo 出口配置。
    public init(
        webhookKeychainKey: String = "quickroute.flomo.webhook",
        imageFallbackMode: ImageFallbackMode = .textOnlyWithNotice
    ) {
        self.webhookKeychainKey = webhookKeychainKey
        self.imageFallbackMode = imageFallbackMode
    }
}

/// X 出口配置。
public struct XDestinationSettings: Codable, Equatable, Sendable {
    /// X 发送模式。
    public enum Mode: String, Codable, CaseIterable, Sendable {
        /// BYOK：OAuth 2.0 PKCE + X API v2。
        case oauth2PKCE
        /// Typefully API v2（Social Set + Drafts API）。
        case typefullyAPI
        /// Buffer GraphQL API（Channel + createPost）。
        case bufferAPI
        /// 零 Key 网页 Intent 兜底模式。
        case webIntent
    }

    /// Typefully 发布时机策略。
    public enum TypefullyPublishMode: String, Codable, CaseIterable, Sendable {
        /// 立即发布（`publish_at: "now"`）。
        case now
        /// 加入队列下一个空闲槽位（`publish_at: "next-free-slot"`）。
        case nextFreeSlot = "next-free-slot"
        /// 仅保存为草稿（不传 `publish_at`）。
        case draft
    }

    /// Buffer 发布时机策略（对应 GraphQL `ShareMode`）。
    public enum BufferPublishMode: String, Codable, CaseIterable, Sendable {
        /// 立即发布（`shareNow`）。
        case shareNow
        /// 加入队列末尾（`addToQueue`）。
        case addToQueue
        /// 作为队列下一条发布（`shareNext`）。
        case shareNext
    }

    /// 超过 280 加权字符时的长文发布策略（仅 API 模式生效）。
    public enum LongPostStrategy: String, Codable, CaseIterable, Sendable {
        /// 自动按 280 权重拆分为多条 Thread（默认，兼容历史配置与普通 X 账号）。
        case autoSplitThread
        /// 优先以单条长文发布（适配 X Premium）；若 API 返回明确的字数/会员超限错误，自动降级拆分为 Thread 重试。
        case singlePostWithThreadFallback
        /// 仅以单条长文发布（X Premium 会员直发，超限报错时不自动拆条）。
        case singlePostOnly
    }

    /// OAuth 2.0 默认回调 URI。
    public static let defaultOAuthRedirectURI = "quickroute://oauth/x"

    /// Keychain 中保存 Typefully API Key 的默认键名。
    public static let defaultTypefullyAPIKeyKeychainKey = "quickroute.x.typefully.api_key"

    /// Keychain 中保存 Buffer API Key 的默认键名。
    public static let defaultBufferAPIKeyKeychainKey = "quickroute.x.buffer.api_key"

    /// 用户的 X 开发者应用 Client ID（BYOK 模式必填）。
    public var clientID: String

    /// 发送模式。
    public var mode: Mode

    /// OAuth 2.0 回调 URI。
    public var oauthRedirectURI: String

    /// Typefully 目标 Social Set ID（Typefully 模式必填）。
    public var typefullySocialSetID: String

    /// Typefully 发布时机策略。
    public var typefullyPublishMode: TypefullyPublishMode

    /// Keychain 中保存 Typefully API Key 的引用键名（绝不明文持久化密钥）。
    public var typefullyAPIKeyKeychainKey: String

    /// Buffer 目标 X Channel ID（Buffer 模式必填）。
    public var bufferChannelID: String

    /// Buffer 发布时机策略。
    public var bufferPublishMode: BufferPublishMode

    /// Keychain 中保存 Buffer API Key 的引用键名（绝不明文持久化密钥）。
    public var bufferAPIKeyKeychainKey: String

    /// 超过 280 加权字符时的长文发布策略（默认 `.autoSplitThread`，仅 API 模式生效）。
    public var longPostStrategy: LongPostStrategy

    private enum CodingKeys: String, CodingKey {
        case clientID
        case mode
        case oauthRedirectURI
        case typefullySocialSetID
        case typefullyPublishMode
        case typefullyAPIKeyKeychainKey
        case bufferChannelID
        case bufferPublishMode
        case bufferAPIKeyKeychainKey
        case longPostStrategy
    }

    /// 创建 X 出口配置。
    public init(
        clientID: String = "",
        mode: Mode = .webIntent,
        oauthRedirectURI: String = XDestinationSettings.defaultOAuthRedirectURI,
        typefullySocialSetID: String = "",
        typefullyPublishMode: TypefullyPublishMode = .now,
        typefullyAPIKeyKeychainKey: String = XDestinationSettings.defaultTypefullyAPIKeyKeychainKey,
        bufferChannelID: String = "",
        bufferPublishMode: BufferPublishMode = .shareNow,
        bufferAPIKeyKeychainKey: String = XDestinationSettings.defaultBufferAPIKeyKeychainKey,
        longPostStrategy: LongPostStrategy = .autoSplitThread
    ) {
        self.clientID = clientID
        self.mode = mode
        self.oauthRedirectURI = oauthRedirectURI
        self.typefullySocialSetID = typefullySocialSetID
        self.typefullyPublishMode = typefullyPublishMode
        self.typefullyAPIKeyKeychainKey = typefullyAPIKeyKeychainKey
        self.bufferChannelID = bufferChannelID
        self.bufferPublishMode = bufferPublishMode
        self.bufferAPIKeyKeychainKey = bufferAPIKeyKeychainKey
        self.longPostStrategy = longPostStrategy
    }

    /// 向后兼容解码：旧版配置缺少 Typefully/Buffer 或 `longPostStrategy` 字段时自动补全默认值。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.clientID = try container.decodeIfPresent(String.self, forKey: .clientID) ?? ""
        self.mode = try container.decodeIfPresent(Mode.self, forKey: .mode) ?? .webIntent
        self.oauthRedirectURI = try container.decodeIfPresent(String.self, forKey: .oauthRedirectURI)
            ?? Self.defaultOAuthRedirectURI
        self.typefullySocialSetID = try container.decodeIfPresent(String.self, forKey: .typefullySocialSetID) ?? ""
        self.typefullyPublishMode = try container.decodeIfPresent(
            TypefullyPublishMode.self,
            forKey: .typefullyPublishMode
        ) ?? .now
        self.typefullyAPIKeyKeychainKey = try container.decodeIfPresent(
            String.self,
            forKey: .typefullyAPIKeyKeychainKey
        ) ?? Self.defaultTypefullyAPIKeyKeychainKey
        self.bufferChannelID = try container.decodeIfPresent(String.self, forKey: .bufferChannelID) ?? ""
        self.bufferPublishMode = try container.decodeIfPresent(
            BufferPublishMode.self,
            forKey: .bufferPublishMode
        ) ?? .shareNow
        self.bufferAPIKeyKeychainKey = try container.decodeIfPresent(
            String.self,
            forKey: .bufferAPIKeyKeychainKey
        ) ?? Self.defaultBufferAPIKeyKeychainKey
        self.longPostStrategy = try container.decodeIfPresent(
            LongPostStrategy.self,
            forKey: .longPostStrategy
        ) ?? .autoSplitThread
    }
}

/// 即刻出口配置（支持网页会话直发与半自动剪贴板兜底）。
public struct JikeDestinationSettings: Codable, Equatable, Sendable {
    /// 即刻发送模式。
    public enum Mode: String, Codable, CaseIterable, Sendable {
        /// 网页会话扫码直发（默认）：后台静默发动态、传图并支持选圈子。
        case webSessionDirect
        /// 半自动剪贴板兜底：复制正文/首图并按配置打开 `https://web.okjike.com`。
        case clipboardHandoff
    }

    /// 有图时的剪贴板写入策略（仅 `.clipboardHandoff` 兜底模式使用）。
    public enum ImageClipboardStrategy: String, Codable, CaseIterable, Sendable {
        /// 优先写入完整文本，同时提示首图可用。
        case preferText
        /// 有图时优先写入首图到剪贴板。
        case preferFirstImage
    }

    /// Keychain 中保存即刻 Access Token 的默认键名。
    public static let defaultAccessTokenKeychainKey = "quickroute.jike.access_token"

    /// Keychain 中保存即刻 Refresh Token 的默认键名。
    public static let defaultRefreshTokenKeychainKey = "quickroute.jike.refresh_token"

    /// 发送模式（新建默认 `.webSessionDirect`，旧配置缺失该字段时兼容解码为 `.clipboardHandoff`）。
    public var mode: Mode

    /// 提交后是否自动在默认浏览器打开 `https://web.okjike.com`（兜底模式使用）。
    public var autoOpenBrowser: Bool

    /// 剪贴板优先写入策略（兜底模式使用）。
    public var imageClipboardStrategy: ImageClipboardStrategy

    /// Keychain 中保存 `x-jike-access-token` 的引用键名（绝不明文写入 `config.json`）。
    public var accessTokenKeychainKey: String

    /// Keychain 中保存 `x-jike-refresh-token` 的引用键名（绝不明文写入 `config.json`）。
    public var refreshTokenKeychainKey: String

    /// 可选默认发帖圈子 ID（新会话初始化时自动预选）。
    public var defaultTopicID: String?

    /// 可选默认发帖圈子名称（用于在尚未拉取推荐列表时展示名称）。
    public var defaultTopicName: String?

    private enum CodingKeys: String, CodingKey {
        case mode
        case autoOpenBrowser
        case imageClipboardStrategy
        case accessTokenKeychainKey
        case refreshTokenKeychainKey
        case defaultTopicID
        case defaultTopicName
    }

    /// 创建即刻出口配置（默认启用 `.webSessionDirect` 直发模式）。
    public init(
        mode: Mode = .webSessionDirect,
        autoOpenBrowser: Bool = true,
        imageClipboardStrategy: ImageClipboardStrategy = .preferText,
        accessTokenKeychainKey: String = JikeDestinationSettings.defaultAccessTokenKeychainKey,
        refreshTokenKeychainKey: String = JikeDestinationSettings.defaultRefreshTokenKeychainKey,
        defaultTopicID: String? = nil,
        defaultTopicName: String? = nil
    ) {
        self.mode = mode
        self.autoOpenBrowser = autoOpenBrowser
        self.imageClipboardStrategy = imageClipboardStrategy
        let trimmedAccessKey = accessTokenKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accessTokenKeychainKey = trimmedAccessKey.isEmpty
            ? Self.defaultAccessTokenKeychainKey
            : trimmedAccessKey
        let trimmedRefreshKey = refreshTokenKeychainKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.refreshTokenKeychainKey = trimmedRefreshKey.isEmpty
            ? Self.defaultRefreshTokenKeychainKey
            : trimmedRefreshKey
        let trimmedTopicID = defaultTopicID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultTopicID = (trimmedTopicID?.isEmpty == false) ? trimmedTopicID : nil
        let trimmedTopicName = defaultTopicName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultTopicName = (trimmedTopicName?.isEmpty == false) ? trimmedTopicName : nil
    }

    /// 向后兼容解码：旧版配置缺少 `mode` 时默认回退 `.clipboardHandoff`，避免未登录状态下破坏既有配置。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.mode = try container.decodeIfPresent(Mode.self, forKey: .mode) ?? .clipboardHandoff
        self.autoOpenBrowser = try container.decodeIfPresent(Bool.self, forKey: .autoOpenBrowser) ?? true
        self.imageClipboardStrategy = try container.decodeIfPresent(
            ImageClipboardStrategy.self,
            forKey: .imageClipboardStrategy
        ) ?? .preferText

        let rawAccessKey = try container.decodeIfPresent(String.self, forKey: .accessTokenKeychainKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.accessTokenKeychainKey = (rawAccessKey?.isEmpty == false)
            ? rawAccessKey!
            : Self.defaultAccessTokenKeychainKey

        let rawRefreshKey = try container.decodeIfPresent(String.self, forKey: .refreshTokenKeychainKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.refreshTokenKeychainKey = (rawRefreshKey?.isEmpty == false)
            ? rawRefreshKey!
            : Self.defaultRefreshTokenKeychainKey

        let rawTopicID = try container.decodeIfPresent(String.self, forKey: .defaultTopicID)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultTopicID = (rawTopicID?.isEmpty == false) ? rawTopicID : nil

        let rawTopicName = try container.decodeIfPresent(String.self, forKey: .defaultTopicName)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultTopicName = (rawTopicName?.isEmpty == false) ? rawTopicName : nil
    }
}

/// 自定义 HTTP / Webhook 出口配置。
public struct CustomWebhookSettings: Codable, Equatable, Sendable {
    /// 支持的 HTTP 请求方法。
    public enum HTTPMethod: String, Codable, CaseIterable, Sendable {
        case post = "POST"
        case put = "PUT"
    }

    /// 自定义请求头条目（敏感值存 Keychain，配置内仅保留引用键）。
    public struct HeaderEntry: Identifiable, Codable, Equatable, Sendable {
        /// 请求头条目唯一标识。
        public let id: UUID

        /// Header 名称。
        public var key: String

        /// 非敏感 Header 明文值；当 `isSecret == true` 时保持为空。
        public var value: String

        /// 是否为敏感请求头。
        public var isSecret: Bool

        /// `isSecret == true` 时对应的 Keychain 键名。
        public var keychainKey: String?

        /// 创建一条请求头配置。
        public init(
            id: UUID = UUID(),
            key: String,
            value: String = "",
            isSecret: Bool = false,
            keychainKey: String? = nil
        ) {
            self.id = id
            self.key = key
            self.value = value
            self.isSecret = isSecret
            self.keychainKey = keychainKey
        }
    }

    /// 可选的两步媒体上传配置。
    public struct MediaUploadStep: Codable, Equatable, Sendable {
        /// 是否启用两步媒体上传。
        public var isEnabled: Bool

        /// 媒体上传目标 URL。
        public var endpointURL: String

        /// `multipart/form-data` 文件字段名。
        public var fileFieldName: String

        /// 附加表单字段。
        public var extraFormFields: [String: String]

        /// 从上传响应 JSON 中提取公开图片 URL 的点分路径（如 `data.url`）。
        public var responseURLPath: String

        /// 创建两步媒体上传配置。
        public init(
            isEnabled: Bool = false,
            endpointURL: String = "",
            fileFieldName: String = "file",
            extraFormFields: [String: String] = [:],
            responseURLPath: String = "url"
        ) {
            self.isEnabled = isEnabled
            self.endpointURL = endpointURL
            self.fileFieldName = fileFieldName
            self.extraFormFields = extraFormFields
            self.responseURLPath = responseURLPath
        }
    }

    /// 主请求 HTTP Method。
    public var method: HTTPMethod

    /// 主请求目标 URL（需为合法 `http` 或 `https` 地址）。
    public var endpointURL: String

    /// 自定义请求头列表。
    public var headers: [HeaderEntry]

    /// 可选两步媒体上传配置。
    public var mediaUploadStep: MediaUploadStep

    /// 主请求 Body 模板。
    public var bodyTemplate: String

    /// 创建自定义 Webhook 出口配置。
    public init(
        method: HTTPMethod = .post,
        endpointURL: String = "",
        headers: [HeaderEntry] = [],
        mediaUploadStep: MediaUploadStep = MediaUploadStep(),
        bodyTemplate: String = "{\"text\": {{text_json}}}"
    ) {
        self.method = method
        self.endpointURL = endpointURL
        self.headers = headers
        self.mediaUploadStep = mediaUploadStep
        self.bodyTemplate = bodyTemplate
    }
}

/// 外部图床配置（首版支持 Cloudflare R2 S3 兼容协议）。
public struct MediaHostingSettings: Codable, Equatable, Sendable {
    /// Keychain 中保存 R2 Access Key ID 的默认键名。
    public static let defaultAccessKeyIDKeychainKey = "quickroute.media.r2.access_key_id"

    /// Keychain 中保存 R2 Secret Access Key 的默认键名。
    public static let defaultSecretAccessKeyKeychainKey = "quickroute.media.r2.secret_access_key"

    /// 是否启用 Cloudflare R2 图床。
    public var isEnabled: Bool

    /// Cloudflare R2 S3 API Endpoint（例如 `https://<account_id>.r2.cloudflarestorage.com`）。
    public var endpointURL: String

    /// R2 存储桶名称。
    public var bucketName: String

    /// 公网 HTTPS 访问基础域名（例如 `https://img.example.com`）。
    public var publicBaseURL: String

    /// 可选对象键路径前缀（例如 `quickroute/`）。
    public var keyPrefix: String

    /// 签名区域（Cloudflare R2 默认为 `auto`）。
    public var region: String

    /// Keychain 中保存 Access Key ID 的引用键名（绝不明文写入 `config.json`）。
    public var accessKeyIDKeychainKey: String

    /// Keychain 中保存 Secret Access Key 的引用键名（绝不明文写入 `config.json`）。
    public var secretAccessKeyKeychainKey: String

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case endpointURL
        case bucketName
        case publicBaseURL
        case keyPrefix
        case region
        case accessKeyIDKeychainKey
        case secretAccessKeyKeychainKey
    }

    /// 创建图床配置实例。
    public init(
        isEnabled: Bool = false,
        endpointURL: String = "",
        bucketName: String = "",
        publicBaseURL: String = "",
        keyPrefix: String = "quickroute/",
        region: String = "auto",
        accessKeyIDKeychainKey: String = MediaHostingSettings.defaultAccessKeyIDKeychainKey,
        secretAccessKeyKeychainKey: String = MediaHostingSettings.defaultSecretAccessKeyKeychainKey
    ) {
        self.isEnabled = isEnabled
        self.endpointURL = endpointURL
        self.bucketName = bucketName
        self.publicBaseURL = publicBaseURL
        self.keyPrefix = keyPrefix
        self.region = region
        self.accessKeyIDKeychainKey = accessKeyIDKeychainKey
        self.secretAccessKeyKeychainKey = secretAccessKeyKeychainKey
    }

    /// 向后兼容解码：缺失字段时自动填充默认值。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.endpointURL = try container.decodeIfPresent(String.self, forKey: .endpointURL) ?? ""
        self.bucketName = try container.decodeIfPresent(String.self, forKey: .bucketName) ?? ""
        self.publicBaseURL = try container.decodeIfPresent(String.self, forKey: .publicBaseURL) ?? ""
        self.keyPrefix = try container.decodeIfPresent(String.self, forKey: .keyPrefix) ?? "quickroute/"
        self.region = try container.decodeIfPresent(String.self, forKey: .region) ?? "auto"
        self.accessKeyIDKeychainKey = try container.decodeIfPresent(
            String.self,
            forKey: .accessKeyIDKeychainKey
        ) ?? Self.defaultAccessKeyIDKeychainKey
        self.secretAccessKeyKeychainKey = try container.decodeIfPresent(
            String.self,
            forKey: .secretAccessKeyKeychainKey
        ) ?? Self.defaultSecretAccessKeyKeychainKey
    }
}

/// 本地 Agent 发布权限策略。
public enum AgentPublishPolicy: String, Codable, CaseIterable, Sendable {
    /// 一律预填至 `CapturePanel` 浮窗由用户确认发送。
    case stageInPanelOnly
    /// 私域出口直接发送，包含任一公域出口时自动转为预填 `CapturePanel` 弹出确认（默认推荐）。
    case directPrivateStagePublic
    /// 私域与公域出口均允许 Agent 直接发送。
    case allowDirectAll
}

/// 本地 Agent（CLI & MCP）接入设置。
public struct AgentAccessSettings: Codable, Equatable, Sendable {
    /// 是否启用本地 Unix Domain Socket 桥接服务（默认 `false`，需用户在设置页主动开启）。
    public var isEnabled: Bool

    /// 发布权限策略（默认 `.directPrivateStagePublic`）。
    public var publishPolicy: AgentPublishPolicy

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case publishPolicy
    }

    /// 创建本地 Agent 接入设置实例。
    public init(
        isEnabled: Bool = false,
        publishPolicy: AgentPublishPolicy = .directPrivateStagePublic
    ) {
        self.isEnabled = isEnabled
        self.publishPolicy = publishPolicy
    }

    /// 向后兼容解码：缺失字段时自动填充默认值。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.publishPolicy = try container.decodeIfPresent(
            AgentPublishPolicy.self,
            forKey: .publishPolicy
        ) ?? .directPrivateStagePublic
    }
}

/// 应用级通用设置与勾选记忆状态。
public struct AppSettings: Codable, Equatable, Sendable {
    /// 是否开机自启动（默认 `false`）。
    public var launchAtLogin: Bool

    /// 是否记忆私域出口上次勾选状态（默认 `true`）。
    public var rememberPrivateSelection: Bool

    /// 每次开启新捕捉会话时是否重置公域出口勾选（默认 `true`）。
    public var resetPublicSelectionOnOpen: Bool

    /// 全部发送成功后是否自动清理无引用的临时截图（默认 `true`）。
    public var cleanupTempMediaOnSuccess: Bool

    /// 上次勾选的私域出口 ID 列表。
    public var lastPrivateSelectedIDs: [UUID]

    /// 上次勾选的公域出口 ID 列表。
    public var lastPublicSelectedIDs: [UUID]

    /// 是否已完成首次启动引导（默认 `false`）。
    public var hasCompletedOnboarding: Bool

    /// 用户手动拖拽调整的悬浮窗输入框偏好高度（`nil` 表示随文本自动撑开）。
    public var preferredEditorHeight: Double?

    /// 窗口吸附截图是否默认附加柔和阴影（默认 `true`）。
    public var screenshotWindowShadowEnabled: Bool

    /// 全局外部图床配置（Cloudflare R2）。
    public var mediaHosting: MediaHostingSettings

    /// 本地 Agent（CLI & MCP）接入设置。
    public var agentAccess: AgentAccessSettings

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin
        case rememberPrivateSelection
        case resetPublicSelectionOnOpen
        case cleanupTempMediaOnSuccess
        case lastPrivateSelectedIDs
        case lastPublicSelectedIDs
        case hasCompletedOnboarding
        case preferredEditorHeight
        case screenshotWindowShadowEnabled
        case mediaHosting
        case agentAccess
    }

    /// 创建应用设置实例（默认值严格对齐架构规范）。
    public init(
        launchAtLogin: Bool = false,
        rememberPrivateSelection: Bool = true,
        resetPublicSelectionOnOpen: Bool = true,
        cleanupTempMediaOnSuccess: Bool = true,
        lastPrivateSelectedIDs: [UUID] = [],
        lastPublicSelectedIDs: [UUID] = [],
        hasCompletedOnboarding: Bool = false,
        preferredEditorHeight: Double? = nil,
        screenshotWindowShadowEnabled: Bool = true,
        mediaHosting: MediaHostingSettings = MediaHostingSettings(),
        agentAccess: AgentAccessSettings = AgentAccessSettings()
    ) {
        self.launchAtLogin = launchAtLogin
        self.rememberPrivateSelection = rememberPrivateSelection
        self.resetPublicSelectionOnOpen = resetPublicSelectionOnOpen
        self.cleanupTempMediaOnSuccess = cleanupTempMediaOnSuccess
        self.lastPrivateSelectedIDs = lastPrivateSelectedIDs
        self.lastPublicSelectedIDs = lastPublicSelectedIDs
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.preferredEditorHeight = preferredEditorHeight
        self.screenshotWindowShadowEnabled = screenshotWindowShadowEnabled
        self.mediaHosting = mediaHosting
        self.agentAccess = agentAccess
    }

    /// 向后兼容解码：旧版 `config.json` 缺少 `mediaHosting`、`agentAccess` 或新增字段时自动补全默认值。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.rememberPrivateSelection = try container.decodeIfPresent(Bool.self, forKey: .rememberPrivateSelection) ?? true
        self.resetPublicSelectionOnOpen = try container.decodeIfPresent(Bool.self, forKey: .resetPublicSelectionOnOpen) ?? true
        self.cleanupTempMediaOnSuccess = try container.decodeIfPresent(Bool.self, forKey: .cleanupTempMediaOnSuccess) ?? true
        self.lastPrivateSelectedIDs = try container.decodeIfPresent([UUID].self, forKey: .lastPrivateSelectedIDs) ?? []
        self.lastPublicSelectedIDs = try container.decodeIfPresent([UUID].self, forKey: .lastPublicSelectedIDs) ?? []
        self.hasCompletedOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        self.preferredEditorHeight = try container.decodeIfPresent(Double.self, forKey: .preferredEditorHeight)
        self.screenshotWindowShadowEnabled = try container.decodeIfPresent(
            Bool.self,
            forKey: .screenshotWindowShadowEnabled
        ) ?? true
        self.mediaHosting = try container.decodeIfPresent(MediaHostingSettings.self, forKey: .mediaHosting)
            ?? MediaHostingSettings()
        self.agentAccess = try container.decodeIfPresent(AgentAccessSettings.self, forKey: .agentAccess)
            ?? AgentAccessSettings()
    }
}
