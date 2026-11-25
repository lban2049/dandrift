import Foundation
import QuickRouteCore

/// 即刻半自动出口适配器。
///
/// 通过将正文或首图写入系统剪贴板并按配置自动打开 `https://web.okjike.com`，
/// 完成安全可控的半自动移交；所有成功结果均严格返回 `.handedOff`，绝不伪装为 `.published`。
public struct JikeAdapter: DestinationAdapter, Sendable {
    /// 即刻网页版目标入口地址。
    public static let webURL = URL(string: "https://web.okjike.com")!

    /// 对应 `DestinationConfig` 实例。
    public let config: DestinationConfig

    private let clipboard: any ClipboardServicing
    private let workspace: any WorkspaceOpening
    private let dateProvider: any DateProviding

    /// 对应 `DestinationConfig` 实例的唯一标识。
    public var id: UUID {
        config.id
    }

    /// 出口类型（固定为 `.jike`）。
    public var kind: DestinationKind {
        .jike
    }

    /// 用户可见出口名称。
    public var displayName: String {
        config.name
    }

    /// 是否属于公域社交出口。
    public var isPublicChannel: Bool {
        config.isPublicChannel
    }

    /// 当配置为合法 `.jike` 出口时支持通过剪贴板移交图片。
    public var supportsImages: Bool {
        (try? resolveSettings()) != nil
    }

    /// 创建一个即刻半自动出口适配器实例。
    /// - Parameters:
    ///   - config: 目标出口配置（`kind` 需为 `.jike`）。
    ///   - clipboard: 剪贴板读写服务。
    ///   - workspace: 外部 URL / 默认浏览器打开服务。
    ///   - dateProvider: 时间提供者，默认注入 `SystemDateProvider`。
    public init(
        config: DestinationConfig,
        clipboard: any ClipboardServicing,
        workspace: any WorkspaceOpening,
        dateProvider: any DateProviding = SystemDateProvider()
    ) {
        self.config = config
        self.clipboard = clipboard
        self.workspace = workspace
        self.dateProvider = dateProvider
    }

    /// 校验即刻出口配置类型与参数完整性。
    public func validateConfiguration() throws {
        _ = try resolveSettings()
    }

    /// 执行轻量配置可用性检查，不写入剪贴板或打开浏览器。
    public func testConnection() async throws -> String {
        let settings = try resolveSettings()
        if settings.autoOpenBrowser {
            return "即刻半自动出口配置有效，发送时将写入剪贴板并打开 \(Self.webURL.absoluteString)。"
        }
        return "即刻半自动出口配置有效，发送时仅写入剪贴板（已关闭自动打开浏览器）。"
    }

    /// 将捕捉载荷写入剪贴板并按配置打开即刻网页版，返回 `.handedOff` 回执。
    public func send(payload: CapturePayload) async throws -> PublishReceipt {
        guard payload.hasContent else {
            throw AdapterError.emptyPayload
        }

        let settings = try resolveSettings()
        let clipboardOutcome = try writePayloadToClipboard(payload, strategy: settings.imageClipboardStrategy)

        if settings.autoOpenBrowser {
            let opened = workspace.open(Self.webURL)
            guard opened else {
                throw AdapterError.handoffFailed(
                    reason: "无法打开即刻网页版（\(Self.webURL.absoluteString)），请检查默认浏览器设置后重试。"
                )
            }
        }

        let message = handoffMessage(for: clipboardOutcome, imageCount: payload.images.count, openedBrowser: settings.autoOpenBrowser)
        return PublishReceipt(
            destinationID: id,
            status: .handedOff(message: message),
            finishedAt: dateProvider.now
        )
    }

    // MARK: - Private Helpers

    private enum ClipboardOutcome {
        case textOnly
        case textWithPendingImages
        case firstImageOnly
        case firstImageWithPendingText
    }

    private func resolveSettings() throws -> JikeDestinationSettings {
        guard config.kind == .jike, case let .jike(settings) = config.settings else {
            throw AdapterError.invalidConfiguration(reason: "出口配置类型与即刻适配器不匹配。")
        }
        return settings
    }

    private func writePayloadToClipboard(
        _ payload: CapturePayload,
        strategy: JikeDestinationSettings.ImageClipboardStrategy
    ) throws -> ClipboardOutcome {
        let hasText = !payload.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let firstImage = payload.images.first

        do {
            switch (hasText, firstImage, strategy) {
            case (true, nil, _):
                try clipboard.writeText(payload.text)
                return .textOnly
            case (true, .some, .preferText):
                try clipboard.writeText(payload.text)
                return .textWithPendingImages
            case (true, let .some(image), .preferFirstImage):
                try clipboard.writeImage(at: image.localURL)
                return .firstImageWithPendingText
            case (false, let .some(image), _):
                try clipboard.writeImage(at: image.localURL)
                return .firstImageOnly
            case (false, nil, _):
                throw AdapterError.emptyPayload
            }
        } catch let error as AdapterError {
            throw error
        } catch {
            throw AdapterError.handoffFailed(reason: "写入剪贴板失败：\(error.localizedDescription)")
        }
    }

    private func handoffMessage(
        for outcome: ClipboardOutcome,
        imageCount: Int,
        openedBrowser: Bool
    ) -> String {
        switch (outcome, openedBrowser) {
        case (.textOnly, true):
            return "文案已复制，已打开即刻网页版"
        case (.textOnly, false):
            return "文案已复制到剪贴板，请前往即刻网页版粘贴发布"
        case (.textWithPendingImages, true):
            return "文案已复制，已打开即刻网页版（含 \(imageCount) 张图片，可另行粘贴或拖入）"
        case (.textWithPendingImages, false):
            return "文案已复制到剪贴板（含 \(imageCount) 张图片，可另行粘贴或拖入即刻网页版）"
        case (.firstImageWithPendingText, true):
            return "首图已复制，已打开即刻网页版（文案与其余内容请另行粘贴）"
        case (.firstImageWithPendingText, false):
            return "首图已复制到剪贴板（文案与其余内容请另行粘贴至即刻网页版）"
        case (.firstImageOnly, true):
            if imageCount > 1 {
                return "首图已复制，已打开即刻网页版（共 \(imageCount) 张图片，其余图片请另行粘贴）"
            }
            return "首图已复制，已打开即刻网页版"
        case (.firstImageOnly, false):
            return "首图已复制到剪贴板，请前往即刻网页版粘贴发布"
        }
    }
}
