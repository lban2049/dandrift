import Foundation
import QuickRouteCore
import Testing

@Suite("QuickRouteCore Models and Contracts")
struct CapturePayloadTests {
    // MARK: - TC-CORE-01: Tag extraction & deduplication

    @Test("TC-CORE-01: Extracts unique tags in first-appearance order including nested tags")
    func extractTagsPreservesOrderAndDeduplicates() {
        let payload = CapturePayload(
            text: "记录想法 #Swift #macOS #Swift 测试 #tag/sub"
        )

        #expect(payload.extractedTags == ["Swift", "macOS", "tag/sub"])
    }

    @Test("TC-CORE-01b: Extracts leading, CJK, and punctuated tags while ignoring Markdown headings")
    func extractTagsHandlesEdgeCases() {
        let payload = CapturePayload(
            text: """
            #SwiftUI 很棒，记录 #中文标签/子标签！
            ## 二级标题不应被识别
            结尾再来一个 #macOS。
            """
        )

        #expect(payload.extractedTags == ["SwiftUI", "中文标签/子标签", "macOS"])
    }

    // MARK: - TC-CORE-02: URL anchor not misidentified as tag

    @Test("TC-CORE-02: Ignores URL fragment anchors while extracting real tags")
    func ignoresURLAnchors() {
        let payload = CapturePayload(
            text: "查看 https://example.com/docs#section-1 说明 http://example.com/#top [链接](https://example.com/a#b) #Docs"
        )

        #expect(payload.extractedTags == ["Docs"])
    }

    // MARK: - TC-CORE-03: XTextCounter weighted character count

    @Test("TC-CORE-03: Counts ASCII=1, CJK=2, Emoji=2, URL=23 and flags over 280")
    func xTextCounterWeightsAndLimit() {
        // ASCII = 1 each
        let asciiResult = XTextCounter.count("Hello, QuickRoute!")
        #expect(asciiResult.weightedLength == 18)
        #expect(asciiResult.limit == 280)
        #expect(asciiResult.isOverLimit == false)

        // CJK = 2 each
        let cjkResult = XTextCounter.count("中文测试")
        #expect(cjkResult.weightedLength == 8)
        #expect(cjkResult.isOverLimit == false)

        // Emoji = 2 each (including ZWJ family emoji as a single grapheme cluster)
        let emojiResult = XTextCounter.count("🚀👨‍👩‍👧‍👦")
        #expect(emojiResult.weightedLength == 4)

        // URL = fixed 23 regardless of actual length
        let longURLResult = XTextCounter.count("https://example.com/very/long/path/with/query?alpha=1&beta=2")
        #expect(longURLResult.weightedLength == 23)

        let shortURLResult = XTextCounter.count("https://x.com")
        #expect(shortURLResult.weightedLength == 23)

        // Mixed: "Hi "(3) + "测试"(4) + " "(1) + "🚀"(2) + " "(1) + URL(23) = 34
        let mixedResult = XTextCounter.count("Hi 测试 🚀 https://example.com/docs/intro")
        #expect(mixedResult.weightedLength == 34)
        #expect(mixedResult.isOverLimit == false)

        // Boundary at 280 and 281
        let exactLimit = XTextCounter.count(String(repeating: "a", count: 280))
        #expect(exactLimit.weightedLength == 280)
        #expect(exactLimit.isOverLimit == false)

        let overLimitByASCII = XTextCounter.count(String(repeating: "a", count: 281))
        #expect(overLimitByASCII.weightedLength == 281)
        #expect(overLimitByASCII.isOverLimit == true)

        let overLimitByCJK = XTextCounter.count(String(repeating: "字", count: 141))
        #expect(overLimitByCJK.weightedLength == 282)
        #expect(overLimitByCJK.isOverLimit == true)
    }

    // MARK: - TC-CORE-04: CapturePayload Codable round-trip

    @Test("TC-CORE-04: CapturePayload Codable round-trip preserves all fields, Unicode, newlines, and dates")
    func capturePayloadCodableRoundTrip() throws {
        let payloadID = UUID()
        let createdAt = Date(timeIntervalSince1970: 1_732_450_000.25)
        let image1 = AttachmentImage(
            id: UUID(),
            localURL: URL(fileURLWithPath: "/tmp/quickroute-test-a.png"),
            mimeType: "image/png",
            createdAt: Date(timeIntervalSince1970: 1_732_450_001.5)
        )
        let image2 = AttachmentImage(
            id: UUID(),
            localURL: URL(fileURLWithPath: "/tmp/quickroute-test-b.jpg"),
            mimeType: "image/jpeg",
            createdAt: Date(timeIntervalSince1970: 1_732_450_002.75)
        )
        let original = CapturePayload(
            id: payloadID,
            text: "第一行：记录灵感 💡\n第二行：\"引号\" 与 \\反斜杠\\ #Swift",
            images: [image1, image2],
            createdAt: createdAt
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(CapturePayload.self, from: data)

        #expect(decoded == original)
        #expect(decoded.id == payloadID)
        #expect(decoded.createdAt == createdAt)
        #expect(decoded.images.count == 2)
        #expect(decoded.images[0] == image1)
        #expect(decoded.images[1] == image2)
    }

    // MARK: - TC-CORE-05: hasContent validation

    @Test("TC-CORE-05: Whitespace-only without images has no content; empty text with image has content")
    func hasContentValidation() {
        let whitespaceOnly = CapturePayload(text: "   \n\t\r  ", images: [])
        #expect(whitespaceOnly.hasContent == false)

        let imageOnly = CapturePayload(
            text: "",
            images: [
                AttachmentImage(
                    localURL: URL(fileURLWithPath: "/tmp/quickroute-test-img.png"),
                    mimeType: "image/png"
                )
            ]
        )
        #expect(imageOnly.hasContent == true)

        let textOnly = CapturePayload(text: "idea", images: [])
        #expect(textOnly.hasContent == true)
    }

    // MARK: - Additional Core Contracts

    @Test("AdapterError.isRetryable matches contract for all error cases")
    func adapterErrorRetryabilityContract() {
        // Retryable cases
        let retryableErrors: [AdapterError] = [
            .networkTimeout,
            .rateLimited(retryAfterSeconds: 60, message: "Too many requests"),
            .serverError(statusCode: 503, bodySnippet: "Service Unavailable"),
            .mediaUploadFailed(reason: "Upload interrupted"),
            .handoffFailed(reason: "Browser failed to open"),
            .unauthorized(message: "Token expired")
        ]
        for error in retryableErrors {
            #expect(error.isRetryable == true)
            #expect(error.errorDescription?.isEmpty == false)
        }

        // Non-retryable cases
        let nonRetryableErrors: [AdapterError] = [
            .noDestinationSelected,
            .emptyPayload,
            .invalidConfiguration(reason: "Invalid URL"),
            .missingCredential(key: "quickroute.flomo.webhook"),
            .fileSystemError(reason: "Permission denied"),
            .encodingError(reason: "Invalid UTF-8")
        ]
        for error in nonRetryableErrors {
            #expect(error.isRetryable == false)
            #expect(error.errorDescription?.isEmpty == false)
        }
    }

    @Test("AppSettings defaults align with architecture specification and round-trip Codable")
    func appSettingsDefaultsAndCodable() throws {
        let settings = AppSettings()
        #expect(settings.launchAtLogin == false)
        #expect(settings.rememberPrivateSelection == true)
        #expect(settings.resetPublicSelectionOnOpen == true)
        #expect(settings.cleanupTempMediaOnSuccess == true)
        #expect(settings.lastPrivateSelectedIDs.isEmpty)
        #expect(settings.lastPublicSelectedIDs.isEmpty)
        #expect(settings.hasCompletedOnboarding == false)

        var modified = settings
        modified.launchAtLogin = true
        modified.resetPublicSelectionOnOpen = false
        modified.lastPrivateSelectedIDs = [UUID()]
        modified.hasCompletedOnboarding = true

        let data = try JSONEncoder().encode(modified)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded == modified)
    }

    @Test("DestinationConfig variants round-trip through Codable")
    func destinationConfigCodableRoundTrip() throws {
        let configs: [DestinationConfig] = [
            DestinationConfig(
                kind: .markdown,
                name: "Obsidian Daily",
                isEnabled: true,
                isPublicChannel: false,
                sortOrder: 0,
                settings: .markdown(MarkdownDestinationSettings(
                    rootDirectoryPath: "/tmp/quickroute-vault",
                    writeMode: .appendDailyNote,
                    dailyFilePattern: "yyyy-MM-dd'.md'",
                    attachmentsSubdir: "attachments",
                    imageLinkStyle: .obsidianWikilink,
                    appendTagsLine: true
                ))
            ),
            DestinationConfig(
                kind: .flomo,
                name: "flomo",
                isEnabled: true,
                isPublicChannel: false,
                sortOrder: 1,
                settings: .flomo(FlomoDestinationSettings(
                    webhookKeychainKey: "quickroute.flomo.webhook",
                    imageFallbackMode: .textOnlyWithNotice
                ))
            ),
            DestinationConfig(
                kind: .x,
                name: "X",
                isEnabled: true,
                isPublicChannel: true,
                sortOrder: 2,
                settings: .x(XDestinationSettings(
                    clientID: "test-client-id",
                    mode: .oauth2PKCE,
                    oauthRedirectURI: "quickroute://oauth/x"
                ))
            ),
            DestinationConfig(
                kind: .jike,
                name: "即刻",
                isEnabled: true,
                isPublicChannel: true,
                sortOrder: 3,
                settings: .jike(JikeDestinationSettings(
                    autoOpenBrowser: true,
                    imageClipboardStrategy: .preferFirstImage
                ))
            ),
            DestinationConfig(
                kind: .customWebhook,
                name: "Example CMS",
                isEnabled: true,
                isPublicChannel: true,
                sortOrder: 4,
                settings: .customWebhook(CustomWebhookSettings(
                    method: .post,
                    endpointURL: "https://api.example.com/api/v1/contents",
                    headers: [
                        CustomWebhookSettings.HeaderEntry(
                            key: "Authorization",
                            value: "",
                            isSecret: true,
                            keychainKey: "quickroute.webhook.cms.auth"
                        )
                    ],
                    mediaUploadStep: CustomWebhookSettings.MediaUploadStep(
                        isEnabled: true,
                        endpointURL: "https://api.example.com/api/v1/media/upload",
                        fileFieldName: "file",
                        extraFormFields: ["folder": "captures"],
                        responseURLPath: "data.url"
                    ),
                    bodyTemplate: "{\"body\": {{text_json}}, \"cover_url\": {{first_image_url_json}}}"
                ))
            )
        ]

        let data = try JSONEncoder().encode(configs)
        let decoded = try JSONDecoder().decode([DestinationConfig].self, from: data)
        #expect(decoded == configs)
    }

    @Test("PendingRetryItem and PublishReceipt round-trip through Codable")
    func pendingRetryItemAndPublishReceiptCodable() throws {
        let now = Date(timeIntervalSince1970: 1_732_450_100.5)
        let destinationID = UUID()
        let payload = CapturePayload(text: "重试测试 #retry", createdAt: now)
        let retryItem = PendingRetryItem(
            id: UUID(),
            payload: payload,
            failedDestinations: [
                FailedDestinationEntry(
                    destinationID: destinationID,
                    destinationName: "X",
                    errorMessage: "401 Unauthorized",
                    failedAt: now
                )
            ],
            createdAt: now,
            retryCount: 1
        )

        let retryData = try JSONEncoder().encode(retryItem)
        let decodedRetry = try JSONDecoder().decode(PendingRetryItem.self, from: retryData)
        #expect(decodedRetry == retryItem)

        let receipt = PublishReceipt(
            destinationID: destinationID,
            status: .published(remoteURL: URL(string: "https://x.com/i/web/status/12345")),
            finishedAt: now,
            detail: "已自动拆分为 3 条 Thread 发布"
        )
        let receiptData = try JSONEncoder().encode(receipt)
        let decodedReceipt = try JSONDecoder().decode(PublishReceipt.self, from: receiptData)
        #expect(decodedReceipt == receipt)

        // Legacy receipt JSON without `detail` decodes cleanly with `detail == nil`
        let legacyReceiptJSON = #"{"destinationID":"\#(destinationID.uuidString)","status":{"published":{}},"finishedAt":0}"#
        let decodedLegacy = try JSONDecoder().decode(PublishReceipt.self, from: Data(legacyReceiptJSON.utf8))
        #expect(decodedLegacy.detail == nil)
    }

    @Test("NoopMediaHost and SystemDateProvider defaults behave as expected")
    func defaultProvidersContract() async throws {
        let noop = NoopMediaHost()
        #expect(noop.isConfigured == false)

        await #expect(throws: AdapterError.self) {
            _ = try await noop.uploadImage(
                at: URL(fileURLWithPath: "/tmp/quickroute-test.png"),
                mimeType: "image/png"
            )
        }

        let dateProvider = SystemDateProvider()
        let current = dateProvider.now
        #expect(abs(current.timeIntervalSinceNow) < 5)
    }

    @Test("TC-X-08: XDestinationSettings decodes legacy JSON losslessly and round-trips Typefully/Buffer fields")
    func xDestinationSettingsBackwardCompatibility() throws {
        // Legacy JSON with only clientID, mode, oauthRedirectURI (no Typefully/Buffer fields)
        let legacyJSON = """
        {
          "clientID": "legacy-client-id",
          "mode": "oauth2PKCE",
          "oauthRedirectURI": "quickroute://oauth/x"
        }
        """
        let decodedLegacy = try JSONDecoder().decode(
            XDestinationSettings.self,
            from: Data(legacyJSON.utf8)
        )
        #expect(decodedLegacy.clientID == "legacy-client-id")
        #expect(decodedLegacy.mode == .oauth2PKCE)
        #expect(decodedLegacy.oauthRedirectURI == "quickroute://oauth/x")
        #expect(decodedLegacy.typefullySocialSetID == "")
        #expect(decodedLegacy.typefullyPublishMode == .now)
        #expect(decodedLegacy.typefullyAPIKeyKeychainKey == XDestinationSettings.defaultTypefullyAPIKeyKeychainKey)
        #expect(decodedLegacy.bufferChannelID == "")
        #expect(decodedLegacy.bufferPublishMode == .shareNow)
        #expect(decodedLegacy.bufferAPIKeyKeychainKey == XDestinationSettings.defaultBufferAPIKeyKeychainKey)
        #expect(decodedLegacy.longPostStrategy == .autoSplitThread)

        // Minimal legacy JSON with only mode
        let minimalJSON = #"{"mode":"webIntent"}"#
        let decodedMinimal = try JSONDecoder().decode(
            XDestinationSettings.self,
            from: Data(minimalJSON.utf8)
        )
        #expect(decodedMinimal.mode == .webIntent)
        #expect(decodedMinimal.clientID == "")
        #expect(decodedMinimal.oauthRedirectURI == XDestinationSettings.defaultOAuthRedirectURI)
        #expect(decodedMinimal.longPostStrategy == .autoSplitThread)

        // Round-trip new fields and verify no raw API key values appear in JSON
        let updated = XDestinationSettings(
            clientID: "test-client",
            mode: .typefullyAPI,
            oauthRedirectURI: "quickroute://oauth/x",
            typefullySocialSetID: "98765",
            typefullyPublishMode: .nextFreeSlot,
            typefullyAPIKeyKeychainKey: "quickroute.x.typefully.api_key",
            bufferChannelID: "buf-ch-01",
            bufferPublishMode: .shareNext,
            bufferAPIKeyKeychainKey: "quickroute.x.buffer.api_key",
            longPostStrategy: .singlePostWithThreadFallback
        )
        let encoded = try JSONEncoder().encode(updated)
        let decodedUpdated = try JSONDecoder().decode(XDestinationSettings.self, from: encoded)
        #expect(decodedUpdated == updated)

        let premiumOnly = XDestinationSettings(
            mode: .oauth2PKCE,
            longPostStrategy: .singlePostOnly
        )
        let encodedPremium = try JSONEncoder().encode(premiumOnly)
        let decodedPremium = try JSONDecoder().decode(XDestinationSettings.self, from: encodedPremium)
        #expect(decodedPremium == premiumOnly)
    }

    @Test("TC-CORE-07: JikeDestinationSettings, CapturePayload.jikeTopicID, and JikeTopicOption backward compatibility")
    func jikeModelsBackwardCompatibilityAndRoundTrip() throws {
        // 1) New settings default to .webSessionDirect with Keychain key references
        let freshSettings = JikeDestinationSettings()
        #expect(freshSettings.mode == .webSessionDirect)
        #expect(freshSettings.accessTokenKeychainKey == JikeDestinationSettings.defaultAccessTokenKeychainKey)
        #expect(freshSettings.refreshTokenKeychainKey == JikeDestinationSettings.defaultRefreshTokenKeychainKey)
        #expect(freshSettings.defaultTopicID == nil)
        #expect(freshSettings.defaultTopicName == nil)
        #expect(freshSettings.autoOpenBrowser == true)
        #expect(freshSettings.imageClipboardStrategy == .preferText)

        // 2) Legacy JSON without `mode` decodes cleanly to .clipboardHandoff with default Keychain keys
        let legacyJikeJSON = """
        {
          "autoOpenBrowser": false,
          "imageClipboardStrategy": "preferFirstImage"
        }
        """
        let decodedLegacySettings = try JSONDecoder().decode(
            JikeDestinationSettings.self,
            from: Data(legacyJikeJSON.utf8)
        )
        #expect(decodedLegacySettings.mode == .clipboardHandoff)
        #expect(decodedLegacySettings.autoOpenBrowser == false)
        #expect(decodedLegacySettings.imageClipboardStrategy == .preferFirstImage)
        #expect(decodedLegacySettings.accessTokenKeychainKey == JikeDestinationSettings.defaultAccessTokenKeychainKey)
        #expect(decodedLegacySettings.refreshTokenKeychainKey == JikeDestinationSettings.defaultRefreshTokenKeychainKey)

        // 3) Round-trip settings with defaultTopicID / defaultTopicName
        let configuredSettings = JikeDestinationSettings(
            mode: .webSessionDirect,
            autoOpenBrowser: true,
            imageClipboardStrategy: .preferText,
            accessTokenKeychainKey: "quickroute.jike.access_token",
            refreshTokenKeychainKey: "quickroute.jike.refresh_token",
            defaultTopicID: "example-topic-id-01",
            defaultTopicName: "独立开发日常"
        )
        let encodedSettings = try JSONEncoder().encode(configuredSettings)
        let decodedSettings = try JSONDecoder().decode(JikeDestinationSettings.self, from: encodedSettings)
        #expect(decodedSettings == configuredSettings)

        // 4) Legacy CapturePayload JSON without `jikeTopicID` decodes with nil
        let payloadID = UUID()
        let legacyPayloadJSON = #"{"id":"\#(payloadID.uuidString)","text":"旧版载荷","images":[],"createdAt":0}"#
        let decodedLegacyPayload = try JSONDecoder().decode(
            CapturePayload.self,
            from: Data(legacyPayloadJSON.utf8)
        )
        #expect(decodedLegacyPayload.id == payloadID)
        #expect(decodedLegacyPayload.text == "旧版载荷")
        #expect(decodedLegacyPayload.jikeTopicID == nil)

        // 5) CapturePayload with jikeTopicID survives PendingRetryItem round-trip
        let topicPayload = CapturePayload(
            text: "发到指定圈子",
            jikeTopicID: "example-topic-id-99"
        )
        let retryItem = PendingRetryItem(
            payload: topicPayload,
            failedDestinations: [
                FailedDestinationEntry(
                    destinationID: UUID(),
                    destinationName: "即刻",
                    errorMessage: "timeout"
                )
            ]
        )
        let retryData = try JSONEncoder().encode(retryItem)
        let decodedRetry = try JSONDecoder().decode(PendingRetryItem.self, from: retryData)
        #expect(decodedRetry.payload.jikeTopicID == "example-topic-id-99")

        // 6) JikeTopicOption Codable & Equatable
        let topic = JikeTopicOption(
            id: "example-topic-id-01",
            content: "独立开发日常",
            label: "RECOMMEND",
            subscribersDescription: "1.2w 关注",
            enableForUserPost: true
        )
        let topicData = try JSONEncoder().encode(topic)
        let decodedTopic = try JSONDecoder().decode(JikeTopicOption.self, from: topicData)
        #expect(decodedTopic == topic)
    }

    @Test("AppSettings backward compatibility preserves screenshotWindowShadowEnabled default true")
    func appSettingsWindowShadowBackwardCompatibility() throws {
        let legacyJSON = #"{"launchAtLogin":false,"rememberPrivateSelection":true,"resetPublicSelectionOnOpen":true,"cleanupTempMediaOnSuccess":true,"lastPrivateSelectedIDs":[],"lastPublicSelectedIDs":[],"hasCompletedOnboarding":true}"#
        let legacyDecoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(legacyDecoded.screenshotWindowShadowEnabled == true)

        var updated = legacyDecoded
        updated.screenshotWindowShadowEnabled = false
        let encoded = try JSONEncoder().encode(updated)
        let roundTrip = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(roundTrip.screenshotWindowShadowEnabled == false)
    }
}
