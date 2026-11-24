import Foundation

/// 捕捉载荷中附带的本地图片附件。
public struct AttachmentImage: Identifiable, Codable, Equatable, Sendable {
    /// 附件唯一标识。
    public let id: UUID

    /// 本地图片文件地址。
    public var localURL: URL

    /// 图片 MIME 类型（例如 `image/png`、`image/jpeg`）。
    public let mimeType: String

    /// 附件创建时间。
    public let createdAt: Date

    /// 创建一个图片附件模型。
    public init(
        id: UUID = UUID(),
        localURL: URL,
        mimeType: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.localURL = localURL
        self.mimeType = mimeType
        self.createdAt = createdAt
    }
}

/// 统一捕捉输入载荷模型，封装正文文本、图片附件及标签提取逻辑。
public struct CapturePayload: Identifiable, Codable, Equatable, Sendable {
    /// 载荷唯一标识。
    public let id: UUID

    /// 用户输入的正文文本。
    public var text: String

    /// 附加的本地图片列表。
    public var images: [AttachmentImage]

    /// 载荷创建时间。
    public let createdAt: Date

    /// 创建一个捕捉载荷实例。
    public init(
        id: UUID = UUID(),
        text: String = "",
        images: [AttachmentImage] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.text = text
        self.images = images
        self.createdAt = createdAt
    }

    /// 只要去空白文本非空或存在附件图片，即视为可提交载荷。
    public var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty
    }

    /// 从正文自动提取 `#tag`（忽略 URL 内 `#anchor`），保持首次出现顺序且去重。
    public var extractedTags: [String] {
        Self.extractTags(from: text)
    }

    private static func extractTags(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }

        let maskedText = maskURLs(in: text)
        let pattern = #"(?:^|[\s(\[「『"'，。！？、；：])#([\p{L}\p{N}_-]+(?:/[\p{L}\p{N}_-]+)*)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }

        let nsText = maskedText as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = regex.matches(in: maskedText, range: fullRange)

        var seen = Set<String>()
        var result: [String] = []
        for match in matches {
            guard match.numberOfRanges > 1 else { continue }
            let tagRange = match.range(at: 1)
            guard tagRange.location != NSNotFound else { continue }
            let tag = nsText.substring(with: tagRange)
            if seen.insert(tag).inserted {
                result.append(tag)
            }
        }
        return result
    }

    private static func maskURLs(in text: String) -> String {
        let urlPattern = #"https?://[^\s<>()\[\]{}"']+"#
        guard let regex = try? NSRegularExpression(pattern: urlPattern, options: [.caseInsensitive]) else {
            return text
        }
        let mutable = NSMutableString(string: text)
        let fullRange = NSRange(location: 0, length: mutable.length)
        let matches = regex.matches(in: text, range: fullRange)
        for match in matches.reversed() {
            mutable.replaceCharacters(in: match.range, with: " ")
        }
        return mutable as String
    }
}

/// X 平台加权字数统计结果。
public struct XTextCountResult: Equatable, Sendable {
    /// 按 X 规则计算的加权字符总长度。
    public let weightedLength: Int

    /// 允许的最大加权字符上限（默认 `280`）。
    public let limit: Int

    /// 是否超出字数上限。
    public var isOverLimit: Bool {
        weightedLength > limit
    }

    /// 距离上限的剩余字数（超限时为负数）。
    public var remaining: Int {
        limit - weightedLength
    }

    /// 创建字数统计结果。
    public init(weightedLength: Int, limit: Int = XTextCounter.defaultLimit) {
        self.weightedLength = weightedLength
        self.limit = limit
    }
}

/// X 平台发帖字数权重计算工具。
///
/// 规则：ASCII / 拉丁等标准字符计 `1`，CJK 与 Emoji 计 `2`，URL 统一按 `23` 计权，默认上限 `280`。
public enum XTextCounter: Sendable {
    /// X 标准推文加权字数上限。
    public static let defaultLimit = 280

    /// X 平台单条 URL 固定折算权重。
    public static let urlWeight = 23

    /// 计算给定文本在 X 平台下的加权字数。
    public static func count(_ text: String, limit: Int = defaultLimit) -> XTextCountResult {
        guard !text.isEmpty else {
            return XTextCountResult(weightedLength: 0, limit: limit)
        }

        let urlRanges = detectURLRanges(in: text)
        var totalWeight = urlRanges.count * urlWeight

        var cursor = text.startIndex
        for range in urlRanges {
            if cursor < range.lowerBound {
                totalWeight += weightedLengthOfPlainSegment(text[cursor..<range.lowerBound])
            }
            cursor = range.upperBound
        }
        if cursor < text.endIndex {
            totalWeight += weightedLengthOfPlainSegment(text[cursor..<text.endIndex])
        }

        return XTextCountResult(weightedLength: totalWeight, limit: limit)
    }

    private static func detectURLRanges(in text: String) -> [Range<String.Index>] {
        let pattern = #"https?://[^\s<>()\[\]{}"']+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        let trailingPunctuation = CharacterSet(charactersIn: ".,!?;:。，！？；：")

        return matches.compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            var end = range.upperBound
            while end > range.lowerBound {
                let prev = text.index(before: end)
                let scalars = text[prev].unicodeScalars
                if scalars.count == 1, let scalar = scalars.first, trailingPunctuation.contains(scalar) {
                    end = prev
                } else {
                    break
                }
            }
            return end > range.lowerBound ? range.lowerBound..<end : nil
        }
    }

    private static func weightedLengthOfPlainSegment(_ segment: Substring) -> Int {
        var total = 0
        for character in segment {
            total += characterWeight(character)
        }
        return total
    }

    private static func characterWeight(_ character: Character) -> Int {
        let scalars = character.unicodeScalars
        let hasEmoji = scalars.contains { scalar in
            if scalar.properties.isEmojiPresentation {
                return true
            }
            if scalar.properties.isEmoji && scalar.value >= 0x2000 {
                return true
            }
            return scalar.value == 0x20E3
        }
        if hasEmoji {
            return 2
        }

        let allWeightOne = scalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x0000...0x10FF,
                 0x2000...0x200D,
                 0x2010...0x201F,
                 0x2032...0x2037:
                return true
            default:
                return false
            }
        }
        return allWeightOne ? 1 : 2
    }
}
