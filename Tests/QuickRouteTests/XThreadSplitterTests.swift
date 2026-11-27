import Foundation
import QuickRouteCore
import Testing

@Suite("XThreadSplitter Tests")
struct XThreadSplitterTests {
    @Test("TC-CORE-06: Returns empty array for blank input and unchanged single segment when <= 280 weighted length")
    func shortAndBoundaryTexts() {
        #expect(XThreadSplitter.split("").isEmpty)
        #expect(XThreadSplitter.split("   \n\n\t  ").isEmpty)

        let shortText = "  保留单条前后空格时原样返回  "
        #expect(XThreadSplitter.split(shortText) == [shortText])

        let exactASCII = String(repeating: "a", count: 280)
        #expect(XThreadSplitter.split(exactASCII) == [exactASCII])

        let exactCJK = String(repeating: "字", count: 140)
        #expect(XThreadSplitter.split(exactCJK) == [exactCJK])

        let overASCII = String(repeating: "a", count: 281)
        let splitASCII = XThreadSplitter.split(overASCII)
        #expect(splitASCII.count == 2)
        #expect(splitASCII.allSatisfy { XTextCounter.count($0).weightedLength <= XTextCounter.defaultLimit })
        #expect(splitASCII.joined() == overASCII)

        let overCJK = String(repeating: "字", count: 141)
        let splitCJK = XThreadSplitter.split(overCJK)
        #expect(splitCJK.count == 2)
        #expect(splitCJK.allSatisfy { XTextCounter.count($0).weightedLength <= XTextCounter.defaultLimit })
        #expect(splitCJK.joined() == overCJK)
    }

    @Test("TC-CORE-06: Prefers paragraph breaks and line breaks over mid-paragraph splits")
    func prioritizesParagraphAndLineBreaks() {
        // Two paragraphs of 90 CJK chars each (180 + 2 + 180 = 362 > 280)
        let para1 = String(repeating: "甲", count: 90)
        let para2 = String(repeating: "乙", count: 90)
        let twoParagraphs = "\(para1)\n\n\(para2)"

        let segments = XThreadSplitter.split(twoParagraphs)
        #expect(segments == [para1, para2])

        // Single line breaks inside a long post should split on line boundaries
        let line1 = String(repeating: "一", count: 80) // 160
        let line2 = String(repeating: "二", count: 80) // 160
        let linesText = "\(line1)\n\(line2)"
        #expect(XThreadSplitter.split(linesText) == [line1, line2])

        // Three short paragraphs where para1+para2 fits in 280 -> preserves internal \n\n
        let shortA = String(repeating: "甲", count: 50) // 100
        let shortB = String(repeating: "乙", count: 50) // 100
        let longC = String(repeating: "丙", count: 90)  // 180
        let threeParas = "\(shortA)\n\n\(shortB)\n\n\(longC)"
        let grouped = XThreadSplitter.split(threeParas)
        #expect(grouped == ["\(shortA)\n\n\(shortB)", longC])
    }

    @Test("TC-CORE-06: Splits Chinese news prose on sentence endings without breaking decimals, abbreviations, or creating tiny orphans")
    func splitsChineseNewsProseCleanly() {
        let twoPartArticle = """
        《中国新闻周刊》11月9号发表了一篇和AI就业相关的报道。里面提到有一位做了十几年的影视老板，他转去做了AI短剧。一段时间之后，他的感受是没有哪次困难能比得上这一次，他在里面算了一笔账，以前50万成本的短剧编剧能拿到5万，但是现在5万块钱的AI漫剧编剧只能分到5000块。效率虽然提升了，但是编剧拿到的钱却少了很多。就是AI对就业的影响，现阶段不是说哪些工作会直接消失，而是这个工作的收益会变得越来越小。今年上半年，AI短剧上线了22万部，破亿播放的只有0.47%，大部分中小团队其实根本赚不到钱。
        """
        #expect(XTextCounter.count(twoPartArticle).weightedLength == 470)
        let twoSegments = XThreadSplitter.split(twoPartArticle)
        #expect(twoSegments.count == 2)
        #expect(twoSegments.allSatisfy { XTextCounter.count($0).weightedLength <= 280 })
        #expect(twoSegments[0].hasSuffix("。"))

        // Extend slightly past 560 weighted chars (like 579/280 in real usage) -> 3 balanced segments without tiny orphan tail
        let threePartArticle = twoPartArticle + "真正跑出来的依然是极少数掌握流量和分发渠道的头部玩家，剩下绝大多数内容只是在低价内卷中消耗精力。"
        let totalWeight = XTextCounter.count(threePartArticle).weightedLength
        #expect(totalWeight > 560)

        let segments = XThreadSplitter.split(threePartArticle)
        #expect(segments.count == 3)

        for segment in segments {
            let weight = XTextCounter.count(segment).weightedLength
            #expect(weight > 40, "Should avoid awkward tiny orphan tail, got weight \(weight) in: \(segment)")
            #expect(weight <= XTextCounter.defaultLimit)
        }

        // Must never split inside "0.47%" or "AI"
        let combined = segments.joined()
        #expect(combined.contains("0.47%"))
        #expect(segments.contains { $0.contains("0.47%") })
        #expect(!segments.contains { $0.hasSuffix("0.") || $0.hasPrefix("47%") })
        #expect(!segments.contains { $0.hasSuffix("A") && !$0.hasSuffix("AI") })

        // Sentences should end cleanly on sentence punctuation
        #expect(segments[0].hasSuffix("。"))
        #expect(segments[1].hasSuffix("。"))
    }

    @Test("TC-CORE-06: Keeps closing quotes and brackets attached to the preceding sentence")
    func keepsClosingQuotesAndBracketsTogether() {
        let prefix = String(repeating: "前", count: 100) // 200 weight
        let quoted = "他说：“今天一定要把体验做好。”" // 30 weight
        let suffix = String(repeating: "后", count: 90) // 180 weight
        let text = prefix + quoted + suffix

        let segments = XThreadSplitter.split(text)
        #expect(segments.count == 2)
        #expect(segments[0].hasSuffix("。”"))
        #expect(!segments[1].hasPrefix("”"))
        #expect(!segments[1].hasPrefix("。"))

        let bracketed = String(repeating: "甲", count: 105) + "（补充说明。）" + String(repeating: "乙", count: 90)
        let bracketSegments = XThreadSplitter.split(bracketed)
        #expect(bracketSegments.count == 2)
        #expect(bracketSegments[0].hasSuffix("。）"))
        #expect(!bracketSegments[1].hasPrefix("）"))
    }

    @Test("TC-CORE-06: Preserves English word boundaries, full URLs, and ZWJ emojis")
    func preservesWordsURLsAndEmojis() {
        let words = Array(repeating: "QuickRoute", count: 40).joined(separator: " ")
        let wordSegments = XThreadSplitter.split(words)
        #expect(wordSegments.count >= 2)
        for seg in wordSegments {
            #expect(XTextCounter.count(seg).weightedLength <= 280)
            let tokens = seg.split(separator: " ")
            #expect(tokens.allSatisfy { $0 == "QuickRoute" })
        }

        let longURL = "https://example.com/articles/2026/11/deep-dive-into-swift-concurrency-and-structured-task-groups?utm_source=quickroute&ref=thread"
        let textWithURL = String(repeating: "a", count: 265) + " " + longURL + " " + String(repeating: "b", count: 100)
        let urlSegments = XThreadSplitter.split(textWithURL)
        #expect(urlSegments.count == 2)
        #expect(urlSegments.allSatisfy { XTextCounter.count($0).weightedLength <= 280 })
        #expect(urlSegments.contains { $0.contains(longURL) })

        // ZWJ family emoji must never be broken apart
        let emojiText = String(repeating: "👨‍👩‍👧‍👦", count: 160) // 320 weight
        let emojiSegments = XThreadSplitter.split(emojiText)
        #expect(emojiSegments.count == 2)
        for seg in emojiSegments {
            #expect(XTextCounter.count(seg).weightedLength <= 280)
            #expect(seg.allSatisfy { $0 == "👨‍👩‍👧‍👦" })
        }
    }

    @Test("TC-CORE-06: Safely splits long unpunctuated string and keeps every chunk within limit")
    func fallbackCharacterSplitForUnpunctuatedText() {
        let blob = String(repeating: "测", count: 300) // 600 weight, 3 tweets
        let segments = XThreadSplitter.split(blob)
        #expect(segments.count == 3)
        #expect(segments.allSatisfy { XTextCounter.count($0).weightedLength <= 280 })
        #expect(segments.joined() == blob)
    }
}
