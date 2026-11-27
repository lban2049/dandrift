import Foundation

/// X 平台超长正文智能语义拆分器。
///
/// 严格复用 `XTextCounter` 权重规则（ASCII 计 1、CJK 与 Emoji 计 2、URL 固定计 23），
/// 在超出单条上限（默认 `280`）时通过动态规划在最小化条数与兼顾分段均衡的前提下，
/// 依语义优先级（段落空行 → 单换行 → 句末标点 → 句内停顿 → 空白符 → 安全字符边界）拆分，
/// 同时保护 URL、英文单词、小数/版本号、Emoji 与右引号/右括号不被拆断。
public enum XThreadSplitter: Sendable {
    private struct Atom {
        let range: Range<String.Index>
        let weight: Int
        let isURL: Bool
        let isNewline: Bool
        let isHorizontalWhitespace: Bool
        let isWhitespaceOrNewline: Bool
        let isASCIIAlphaNumeric: Bool
        let singleScalar: UnicodeScalar?
    }

    private struct DPState {
        let count: Int
        let cost: Int
        let prevSplitIdx: Int
    }

    private enum BoundaryCost {
        static let paragraphBreak = 0
        static let lineBreak = 1_500
        static let sentenceEnd = 6_000
        static let clauseBreak = 35_000
        static let whitespace = 150_000
        static let safeCharFallback = 1_000_000
        static let discouraged = 5_000_000
    }

    /// 将正文拆分为满足单条 X 权重上限的有序片段列表。
    ///
    /// - Parameters:
    ///   - text: 原始正文。
    ///   - limit: 单条最大加权长度，默认 `280`。
    /// - Returns: 空白文本返回 `[]`；未超限原样返回 `[text]`；超限返回拆后各段（保留段内换行，清理边界首尾空白）。
    public static func split(_ text: String, limit: Int = XTextCounter.defaultLimit) -> [String] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }

        let safeLimit = max(1, limit)
        if !XTextCounter.count(text, limit: safeLimit).isOverLimit {
            return [text]
        }

        let atoms = tokenize(text)
        guard !atoms.isEmpty else {
            return []
        }

        let count = atoms.count
        var prefixWeights = [Int](repeating: 0, count: count + 1)
        for idx in 0..<count {
            prefixWeights[idx + 1] = prefixWeights[idx] + atoms[idx].weight
        }

        // nextNonWS[i]: first non-whitespace atom index >= i (or count)
        var nextNonWS = [Int](repeating: count, count: count + 1)
        var next = count
        for idx in stride(from: count - 1, through: 0, by: -1) {
            if !atoms[idx].isWhitespaceOrNewline {
                next = idx
            }
            nextNonWS[idx] = next
        }

        // prevNonWSEnd[i]: index right after the last non-whitespace atom < i (or 0)
        var prevNonWSEnd = [Int](repeating: 0, count: count + 1)
        var lastEnd = 0
        for idx in 1...count {
            if !atoms[idx - 1].isWhitespaceOrNewline {
                lastEnd = idx
            }
            prevNonWSEnd[idx] = lastEnd
        }

        // Candidate split points: 0, every non-whitespace atom start i (1..<count), and count.
        var splitPoints: [Int] = [0]
        splitPoints.reserveCapacity(count + 1)
        for idx in 1..<count where !atoms[idx].isWhitespaceOrNewline {
            splitPoints.append(idx)
        }
        splitPoints.append(count)

        let m = splitPoints.count
        var dp = [DPState?](repeating: nil, count: m)
        dp[0] = DPState(count: 0, cost: 0, prevSplitIdx: -1)

        for pos in 1..<m {
            let i = splitPoints[pos]
            let trimmedEnd = prevNonWSEnd[i]
            let bCost = boundaryCost(at: i, atoms: atoms, prevNonWSEnd: prevNonWSEnd)

            var best: DPState?
            for prevPos in stride(from: pos - 1, through: 0, by: -1) {
                guard let prevState = dp[prevPos] else {
                    continue
                }
                let j = splitPoints[prevPos]
                let trimmedStart = nextNonWS[j]
                guard trimmedStart < trimmedEnd else {
                    continue
                }

                let weight = prefixWeights[trimmedEnd] - prefixWeights[trimmedStart]
                if weight > safeLimit {
                    // Only allow exceeding safeLimit if it is a single indivisible atom (e.g. URL when limit < 23).
                    if prevPos == pos - 1 && (trimmedEnd - trimmedStart) == 1 {
                        // Fall through to keep progress
                    } else {
                        break
                    }
                }

                let orphanPenalty = weight < 40 ? (40 - weight) * 300 : 0
                let balancePenalty = (weight * weight) / 40
                let candidateCount = prevState.count + 1
                let candidateCost = prevState.cost + bCost + orphanPenalty + balancePenalty

                if let currentBest = best {
                    if candidateCount < currentBest.count ||
                        (candidateCount == currentBest.count && candidateCost < currentBest.cost) {
                        best = DPState(count: candidateCount, cost: candidateCost, prevSplitIdx: prevPos)
                    }
                } else {
                    best = DPState(count: candidateCount, cost: candidateCost, prevSplitIdx: prevPos)
                }
            }
            dp[pos] = best
        }

        // Reconstruct slices from DP table.
        var boundaries: [(start: Int, end: Int)] = []
        var cursor = m - 1
        while cursor > 0, let state = dp[cursor] {
            let prevPos = state.prevSplitIdx
            guard prevPos >= 0 else { break }
            let start = nextNonWS[splitPoints[prevPos]]
            let end = prevNonWSEnd[splitPoints[cursor]]
            if start < end {
                boundaries.append((start, end))
            }
            cursor = prevPos
        }
        boundaries.reverse()

        let result = boundaries.compactMap { pair -> String? in
            let startIndex = atoms[pair.start].range.lowerBound
            let endIndex = atoms[pair.end - 1].range.upperBound
            let slice = String(text[startIndex..<endIndex])
            return slice.isEmpty ? nil : slice
        }

        // Invariant fallback: ensure no segment ever exceeds safeLimit due to URL boundary interaction.
        return enforceLimit(result, limit: safeLimit)
    }

    // MARK: - Tokenization & Boundary Classification

    private static func tokenize(_ text: String) -> [Atom] {
        let urlRanges = XTextCounter.detectURLRanges(in: text)
        var atoms: [Atom] = []
        atoms.reserveCapacity(text.count)

        var cursor = text.startIndex
        for urlRange in urlRanges {
            if cursor < urlRange.lowerBound {
                appendPlainAtoms(in: text, range: cursor..<urlRange.lowerBound, into: &atoms)
            }
            atoms.append(
                Atom(
                    range: urlRange,
                    weight: XTextCounter.urlWeight,
                    isURL: true,
                    isNewline: false,
                    isHorizontalWhitespace: false,
                    isWhitespaceOrNewline: false,
                    isASCIIAlphaNumeric: false,
                    singleScalar: nil
                )
            )
            cursor = urlRange.upperBound
        }
        if cursor < text.endIndex {
            appendPlainAtoms(in: text, range: cursor..<text.endIndex, into: &atoms)
        }
        return atoms
    }

    private static func appendPlainAtoms(
        in text: String,
        range: Range<String.Index>,
        into atoms: inout [Atom]
    ) {
        var idx = range.lowerBound
        while idx < range.upperBound {
            let nextIdx = text.index(after: idx)
            let char = text[idx]
            let isNewline = char.unicodeScalars.allSatisfy { CharacterSet.newlines.contains($0) }
            let isWS = char.isWhitespace
            let isHorizWS = isWS && !isNewline
            let isASCIIAlnum = char.isASCII && (char.isLetter || char.isNumber)
            let scalar = char.unicodeScalars.count == 1 ? char.unicodeScalars.first : nil

            atoms.append(
                Atom(
                    range: idx..<nextIdx,
                    weight: XTextCounter.characterWeight(char),
                    isURL: false,
                    isNewline: isNewline,
                    isHorizontalWhitespace: isHorizWS,
                    isWhitespaceOrNewline: isWS,
                    isASCIIAlphaNumeric: isASCIIAlnum,
                    singleScalar: scalar
                )
            )
            idx = nextIdx
        }
    }

    private static func boundaryCost(
        at splitIdx: Int,
        atoms: [Atom],
        prevNonWSEnd: [Int]
    ) -> Int {
        if splitIdx >= atoms.count {
            return 0
        }

        let k = prevNonWSEnd[splitIdx]
        var newlineCount = 0
        if k < splitIdx {
            for idx in k..<splitIdx where atoms[idx].isNewline {
                newlineCount += 1
            }
        }

        if newlineCount >= 2 {
            return BoundaryCost.paragraphBreak
        }
        if newlineCount == 1 {
            return BoundaryCost.lineBreak
        }

        let nextAtom = atoms[splitIdx]

        // Never start the next segment with a closing quote/bracket or trailing punctuation.
        if isUnambiguousClosing(nextAtom) || isASCIIQuote(nextAtom) || isPunctuation(nextAtom) {
            return BoundaryCost.discouraged
        }

        // Never leave a dangling opening quote/bracket at the end of the preceding segment.
        if k > 0 {
            let lastAtom = atoms[k - 1]
            if isUnambiguousOpening(lastAtom) {
                return BoundaryCost.discouraged
            }
            if isASCIIQuote(lastAtom) && isOpeningASCIIQuote(at: k - 1, atoms: atoms) {
                return BoundaryCost.discouraged
            }
        }

        // Walk backwards across closing quotes/brackets to inspect the semantic punctuation anchor.
        var anchorIdx = k - 1
        while anchorIdx >= 0 {
            let candidate = atoms[anchorIdx]
            if isUnambiguousClosing(candidate) {
                anchorIdx -= 1
            } else if isASCIIQuote(candidate) && !isOpeningASCIIQuote(at: anchorIdx, atoms: atoms) {
                anchorIdx -= 1
            } else {
                break
            }
        }

        if anchorIdx >= 0 {
            let anchor = atoms[anchorIdx]
            let noWhitespace = (k == splitIdx)

            if isSentencePunctuation(anchor) {
                if anchor.singleScalar == "…" && noWhitespace && nextAtom.singleScalar == "…" {
                    return BoundaryCost.discouraged
                }
                if anchor.singleScalar == "." && noWhitespace {
                    if nextAtom.singleScalar == "." || nextAtom.isASCIIAlphaNumeric {
                        return BoundaryCost.discouraged
                    }
                }
                return BoundaryCost.sentenceEnd
            }

            if isClausePunctuation(anchor) {
                if (anchor.singleScalar == "," || anchor.singleScalar == ":") && noWhitespace {
                    if anchorIdx > 0 && atoms[anchorIdx - 1].isASCIIAlphaNumeric && nextAtom.isASCIIAlphaNumeric {
                        return BoundaryCost.discouraged
                    }
                }
                return BoundaryCost.clauseBreak
            }
        }

        if k < splitIdx {
            return BoundaryCost.whitespace
        }

        if k > 0 && atoms[k - 1].isASCIIAlphaNumeric && nextAtom.isASCIIAlphaNumeric {
            return BoundaryCost.discouraged
        }

        return BoundaryCost.safeCharFallback
    }

    private static func isUnambiguousOpening(_ atom: Atom) -> Bool {
        guard let scalar = atom.singleScalar else { return false }
        switch scalar {
        case "“", "‘", "「", "『", "【", "《", "（", "(", "[", "{":
            return true
        default:
            return false
        }
    }

    private static func isUnambiguousClosing(_ atom: Atom) -> Bool {
        guard let scalar = atom.singleScalar else { return false }
        switch scalar {
        case "”", "’", "」", "』", "】", "》", "）", ")", "]", "}":
            return true
        default:
            return false
        }
    }

    private static func isASCIIQuote(_ atom: Atom) -> Bool {
        guard let scalar = atom.singleScalar else { return false }
        return scalar == "\"" || scalar == "'"
    }

    private static func isOpeningASCIIQuote(at index: Int, atoms: [Atom]) -> Bool {
        guard index > 0 else { return true }
        let prev = atoms[index - 1]
        return prev.isWhitespaceOrNewline || isUnambiguousOpening(prev)
    }

    private static func isSentencePunctuation(_ atom: Atom) -> Bool {
        guard let scalar = atom.singleScalar else { return false }
        switch scalar {
        case "。", "！", "？", "；", "…", ".", "!", "?", ";":
            return true
        default:
            return false
        }
    }

    private static func isClausePunctuation(_ atom: Atom) -> Bool {
        guard let scalar = atom.singleScalar else { return false }
        switch scalar {
        case "，", "、", "：", ",", ":":
            return true
        default:
            return false
        }
    }

    private static func isPunctuation(_ atom: Atom) -> Bool {
        isSentencePunctuation(atom) || isClausePunctuation(atom)
    }

    private static func enforceLimit(_ segments: [String], limit: Int) -> [String] {
        var finalSegments: [String] = []
        finalSegments.reserveCapacity(segments.count)
        for segment in segments {
            if XTextCounter.count(segment, limit: limit).weightedLength <= limit {
                finalSegments.append(segment)
                continue
            }
            // Conservative character-level fallback if a segment still slightly exceeds limit.
            var buffer = ""
            for char in segment {
                let candidate = buffer + String(char)
                if !buffer.isEmpty && XTextCounter.count(candidate, limit: limit).weightedLength > limit {
                    let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        finalSegments.append(trimmed)
                    }
                    buffer = String(char)
                } else {
                    buffer = candidate
                }
            }
            let tail = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                finalSegments.append(tail)
            }
        }
        return finalSegments
    }
}
