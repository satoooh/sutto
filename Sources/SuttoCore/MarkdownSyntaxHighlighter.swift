import Foundation

public enum MarkdownHighlightTokenKind: Sendable, Equatable {
    case syntaxMarker
    case heading
    case strong
    case emphasis
    case strikethrough
    case inlineCode
    case codeFence
    case codeBlock
    case blockquote
    case linkText
    case linkURL
    case taskChecked
}

public struct MarkdownHighlightSpan: Sendable, Equatable {
    public let range: NSRange
    public let kind: MarkdownHighlightTokenKind

    public init(range: NSRange, kind: MarkdownHighlightTokenKind) {
        self.range = range
        self.kind = kind
    }
}

/// Fast full-document fenced-code-block interval index (` ``` ` and `~~~`).
/// Built with a single O(N) scan using native `NSString.range(of: "\n")` jumps (<0.2 ms for 100 KiB),
/// allowing O(log F) fence queries for arbitrary-length code blocks (even 10,000+ lines).
public struct MarkdownFenceIndex: Sendable, Equatable {
    public struct FenceRegion: Sendable, Equatable {
        public let openerLineStart: Int
        public let contentStart: Int
        public let contentEnd: Int
        public let fenceChar: UInt16
        public let fenceCount: Int
        public let infoLanguage: String

        public var isMarkdownBodyFence: Bool {
            infoLanguage == "markmap"
        }

        public init(
            openerLineStart: Int,
            contentStart: Int,
            contentEnd: Int,
            fenceChar: UInt16,
            fenceCount: Int,
            infoLanguage: String = ""
        ) {
            self.openerLineStart = openerLineStart
            self.contentStart = contentStart
            self.contentEnd = contentEnd
            self.fenceChar = fenceChar
            self.fenceCount = fenceCount
            self.infoLanguage = infoLanguage
        }
    }

    public let regions: [FenceRegion]

    public init(text: NSString) {
        var found: [FenceRegion] = []
        let total = text.length
        guard total >= 3 else {
            self.regions = []
            return
        }

        // Fast-path: jump directly between ` ``` ` and `~~~` occurrences using native CFString search
        // instead of scanning every newline (sub-millisecond even on 10 MiB documents).
        var pos = 0
        var activeOpenerStart = -1
        var activeContentStart = -1
        var activeChar: unichar = 0
        var activeCount = 0
        var activeInfoLanguage = ""

        var nextTick = text.range(of: "```", options: [], range: NSRange(location: 0, length: total)).location
        var nextTilde = text.range(of: "~~~", options: [], range: NSRange(location: 0, length: total)).location

        while nextTick != NSNotFound || nextTilde != NSNotFound {
            let matchLoc: Int
            let isTick: Bool
            if nextTick != NSNotFound && (nextTilde == NSNotFound || nextTick <= nextTilde) {
                matchLoc = nextTick
                isTick = true
            } else {
                matchLoc = nextTilde
                isTick = false
            }

            // Advance past any stale cached position already consumed by a previous line skip
            if matchLoc < pos {
                if isTick {
                    nextTick = pos < total
                        ? text.range(of: "```", options: [], range: NSRange(location: pos, length: total - pos)).location
                        : NSNotFound
                } else {
                    nextTilde = pos < total
                        ? text.range(of: "~~~", options: [], range: NSRange(location: pos, length: total - pos)).location
                        : NSNotFound
                }
                continue
            }

            // A CommonMark fence can have at most 3 leading spaces after `\n` (or start of text).
            var lineStart = matchLoc
            var spaces = 0
            while lineStart > 0 && spaces < 3 && text.character(at: lineStart - 1) == 0x20 {
                lineStart -= 1
                spaces += 1
            }
            let atLineStart = (lineStart == 0 || text.character(at: lineStart - 1) == 0x0A)

            if atLineStart {
                let nlRange = text.range(of: "\n", options: [], range: NSRange(location: matchLoc, length: total - matchLoc))
                let lineEndWithNL = (nlRange.location == NSNotFound) ? total : (nlRange.location + 1)
                var lineEnd = (nlRange.location == NSNotFound) ? total : nlRange.location
                if lineEnd > lineStart && text.character(at: lineEnd - 1) == 0x0D {
                    lineEnd -= 1
                }

                if let fence = MarkdownSyntaxHighlighter.parseFenceLine(in: text, start: lineStart, end: lineEnd) {
                    if activeOpenerStart >= 0 {
                        if fence.char == activeChar && fence.count >= activeCount && fence.isClosingOnly {
                            found.append(FenceRegion(
                                openerLineStart: activeOpenerStart,
                                contentStart: activeContentStart,
                                contentEnd: lineStart,
                                fenceChar: activeChar,
                                fenceCount: activeCount,
                                infoLanguage: activeInfoLanguage
                            ))
                            activeOpenerStart = -1
                        }
                    } else {
                        activeOpenerStart = lineStart
                        activeContentStart = lineEndWithNL
                        activeChar = fence.char
                        activeCount = fence.count
                        activeInfoLanguage = fence.infoLanguage
                    }
                }
                pos = lineEndWithNL
            } else {
                pos = matchLoc + 3
            }

            if isTick {
                nextTick = pos < total
                    ? text.range(of: "```", options: [], range: NSRange(location: pos, length: total - pos)).location
                    : NSNotFound
            } else {
                nextTilde = pos < total
                    ? text.range(of: "~~~", options: [], range: NSRange(location: pos, length: total - pos)).location
                    : NSNotFound
            }
        }

        if activeOpenerStart >= 0 {
            found.append(FenceRegion(
                openerLineStart: activeOpenerStart,
                contentStart: activeContentStart,
                contentEnd: total,
                fenceChar: activeChar,
                fenceCount: activeCount,
                infoLanguage: activeInfoLanguage
            ))
        }
        self.regions = found
    }

    /// Returns the active fence region immediately BEFORE `utf16Offset`, or `nil` if outside a code fence.
    public func openFenceRegion(atUTF16Offset offset: Int) -> FenceRegion? {
        guard !regions.isEmpty else { return nil }
        var lo = 0
        var hi = regions.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if regions[mid].contentEnd <= offset {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        guard lo < regions.count else { return nil }
        let r = regions[lo]
        if offset >= r.contentStart && offset < r.contentEnd {
            return r
        }
        return nil
    }

    /// Returns the active fence state immediately BEFORE `utf16Offset`, or `nil` if outside a code fence.
    public func openFence(atUTF16Offset offset: Int) -> (char: unichar, count: Int)? {
        guard let r = openFenceRegion(atUTF16Offset: offset) else { return nil }
        return (r.fenceChar, r.fenceCount)
    }

    public func isInsideCodeFence(atUTF16Offset offset: Int) -> Bool {
        openFenceRegion(atUTF16Offset: offset) != nil
    }

    public func isInsideNonMarkdownCodeFence(atUTF16Offset offset: Int) -> Bool {
        guard let region = openFenceRegion(atUTF16Offset: offset) else { return false }
        return !region.isMarkdownBodyFence
    }
}

/// Strictly linear-time, viewport-scoped Markdown syntax highlighter operating directly on UTF-16 `NSString` slices.
/// - Per-line negative memoization guarantees O(n) worst-case even on pathological malformed input (e.g. 100k repeated `[a](`).
/// - Bounded per-line and per-pass UTF-16 budgets prevent stalls on gigantic single-line files.
/// - Uses `MarkdownFenceIndex` so arbitrarily long fenced code blocks (>80 lines) never lose fence state.
public enum MarkdownSyntaxHighlighter {
    public static let maxLineScanUTF16 = 8192
    public static let maxViewportScanUTF16 = 24576

    public static func highlightSpans(
        in text: NSString,
        visibleRange: NSRange,
        fenceIndex: MarkdownFenceIndex? = nil
    ) -> [MarkdownHighlightSpan] {
        let totalLen = text.length
        guard totalLen > 0, visibleRange.length > 0 else { return [] }

        let safeStart = max(0, min(visibleRange.location, totalLen))
        let cappedLen = min(visibleRange.length, maxViewportScanUTF16)
        let safeEnd = max(safeStart, min(safeStart + cappedLen, totalLen))
        guard safeEnd > safeStart else { return [] }

        // Expand start/end to line boundaries ONLY when line length is within budget;
        // for huge single-line files, stay strictly bounded to [safeStart, safeEnd).
        let rawLineStart = findLineStart(in: text, beforeOrAt: safeStart)
        let expandedStart = (safeStart - rawLineStart <= maxLineScanUTF16) ? rawLineStart : safeStart
        let rawLineEnd = findLineEnd(in: text, afterOrAt: max(expandedStart, safeEnd - 1))
        let expandedEnd = min(totalLen, min(rawLineEnd, expandedStart + maxViewportScanUTF16))

        let resolvedIndex = fenceIndex ?? MarkdownFenceIndex(text: text)
        var fenceState: (char: unichar, count: Int, isMarkdownBody: Bool, nestedCode: (char: unichar, count: Int)?)? =
            resolvedIndex.openFenceRegion(atUTF16Offset: expandedStart).map {
                ($0.fenceChar, $0.fenceCount, $0.isMarkdownBodyFence, nil)
            }

        var spans: [MarkdownHighlightSpan] = []
        spans.reserveCapacity(64)

        var pos = expandedStart
        while pos < expandedEnd {
            let nl = text.range(of: "\n", options: [], range: NSRange(location: pos, length: expandedEnd - pos))
            let nextPos = (nl.location == NSNotFound) ? expandedEnd : (nl.location + 1)
            var lineEnd = (nl.location == NSNotFound) ? expandedEnd : nl.location
            if lineEnd > pos && text.character(at: lineEnd - 1) == 0x0D {
                lineEnd -= 1
            }

            let isFullLineStart = (pos == 0 || text.character(at: pos - 1) == 0x0A)
            let scanEnd = min(lineEnd, pos + maxLineScanUTF16)
            let contentRange = NSRange(location: pos, length: max(0, scanEnd - pos))

            if isFullLineStart, let fence = parseFenceLine(in: text, start: pos, end: scanEnd) {
                if var active = fenceState {
                    spans.append(MarkdownHighlightSpan(range: contentRange, kind: .codeFence))
                    if fence.char == active.char && fence.count >= active.count && fence.isClosingOnly {
                        fenceState = nil
                    } else if active.isMarkdownBody {
                        if let nested = active.nestedCode {
                            if fence.char == nested.char && fence.count >= nested.count && fence.isClosingOnly {
                                active.nestedCode = nil
                                fenceState = active
                            }
                        } else {
                            active.nestedCode = (fence.char, fence.count)
                            fenceState = active
                        }
                    }
                } else {
                    fenceState = (fence.char, fence.count, fence.infoLanguage == "markmap", nil)
                    spans.append(MarkdownHighlightSpan(range: contentRange, kind: .codeFence))
                }
            } else if let active = fenceState {
                if active.isMarkdownBody && active.nestedCode == nil {
                    if isFullLineStart {
                        highlightNormalLine(in: text, range: contentRange, into: &spans)
                    } else {
                        highlightInlineSpans(in: text, start: contentRange.location, end: contentRange.location + contentRange.length, into: &spans)
                    }
                } else if contentRange.length > 0 {
                    spans.append(MarkdownHighlightSpan(range: contentRange, kind: .codeBlock))
                }
            } else if isFullLineStart {
                highlightNormalLine(in: text, range: contentRange, into: &spans)
            } else {
                highlightInlineSpans(in: text, start: contentRange.location, end: contentRange.location + contentRange.length, into: &spans)
            }

            if nextPos <= pos { break }
            pos = nextPos
        }

        return spans
    }

    internal struct FenceMatch {
        let char: unichar
        let count: Int
        let isClosingOnly: Bool
        let infoLanguage: String
    }

    internal static func parseFenceLine(in text: NSString, start: Int, end: Int) -> FenceMatch? {
        var i = start
        var leadingSpaces = 0
        while i < end && text.character(at: i) == 0x20 && leadingSpaces < 3 {
            i += 1
            leadingSpaces += 1
        }
        guard i < end else { return nil }
        let ch = text.character(at: i)
        guard ch == 0x60 || ch == 0x7E else { return nil } // '`' or '~'
        var count = 0
        while i < end && text.character(at: i) == ch {
            i += 1
            count += 1
        }
        guard count >= 3 else { return nil }
        while i < end && (text.character(at: i) == 0x20 || text.character(at: i) == 0x09) {
            i += 1
        }
        let tokenStart = i
        var tokenEnd = i
        while i < end {
            let c = text.character(at: i)
            if ch == 0x60 && c == 0x60 {
                return nil
            }
            if c == 0x20 || c == 0x09 {
                break
            }
            tokenEnd = i + 1
            i += 1
        }
        while i < end {
            if ch == 0x60 && text.character(at: i) == 0x60 {
                return nil
            }
            i += 1
        }
        let infoLanguage = tokenEnd > tokenStart
            ? text.substring(with: NSRange(location: tokenStart, length: tokenEnd - tokenStart)).lowercased()
            : ""
        return FenceMatch(char: ch, count: count, isClosingOnly: infoLanguage.isEmpty, infoLanguage: infoLanguage)
    }

    private static func findLineStart(in text: NSString, beforeOrAt offset: Int) -> Int {
        guard offset > 0 else { return 0 }
        let floor = max(0, offset - maxLineScanUTF16)
        let nl = text.range(of: "\n", options: .backwards, range: NSRange(location: floor, length: offset - floor))
        return nl.location == NSNotFound ? floor : (nl.location + 1)
    }

    private static func findLineEnd(in text: NSString, afterOrAt offset: Int) -> Int {
        let total = text.length
        guard offset < total else { return total }
        let ceiling = min(total, offset + maxLineScanUTF16)
        let nl = text.range(of: "\n", options: [], range: NSRange(location: offset, length: ceiling - offset))
        return nl.location == NSNotFound ? ceiling : (nl.location + 1)
    }

    private static func highlightNormalLine(in text: NSString, range: NSRange, into spans: inout [MarkdownHighlightSpan]) {
        guard range.length > 0 else { return }
        let start = range.location
        let end = range.location + range.length

        var i = start
        while i < end && (text.character(at: i) == 0x20 || text.character(at: i) == 0x09) {
            i += 1
        }
        guard i < end else { return }
        let first = text.character(at: i)

        // ATX Heading: #{1,6} followed by space/tab or end of line
        if first == 0x23 {
            var hEnd = i
            while hEnd < end && text.character(at: hEnd) == 0x23 && (hEnd - i) < 7 {
                hEnd += 1
            }
            let level = hEnd - i
            if level >= 1 && level <= 6 && (hEnd == end || text.character(at: hEnd) == 0x20 || text.character(at: hEnd) == 0x09) {
                let markerEnd = (hEnd < end) ? hEnd + 1 : hEnd
                spans.append(MarkdownHighlightSpan(range: NSRange(location: i, length: markerEnd - i), kind: .syntaxMarker))
                if markerEnd < end {
                    spans.append(MarkdownHighlightSpan(range: NSRange(location: markerEnd, length: end - markerEnd), kind: .heading))
                    highlightInlineSpans(in: text, start: markerEnd, end: end, into: &spans)
                }
                return
            }
        }

        // Thematic break: --- / *** / ___
        if isThematicBreak(in: text, start: i, end: end) {
            spans.append(MarkdownHighlightSpan(range: NSRange(location: i, length: end - i), kind: .syntaxMarker))
            return
        }

        // Blockquote: > ...
        if first == 0x3E {
            var qEnd = i + 1
            if qEnd < end && text.character(at: qEnd) == 0x20 { qEnd += 1 }
            spans.append(MarkdownHighlightSpan(range: NSRange(location: i, length: qEnd - i), kind: .syntaxMarker))
            if qEnd < end {
                spans.append(MarkdownHighlightSpan(range: NSRange(location: qEnd, length: end - qEnd), kind: .blockquote))
                highlightInlineSpans(in: text, start: qEnd, end: end, into: &spans)
            }
            return
        }

        // Unordered list (- / * / +) and optional GFM task checkbox
        var inlineStart = i
        if (first == 0x2D || first == 0x2A || first == 0x2B),
           i + 1 < end,
           (text.character(at: i + 1) == 0x20 || text.character(at: i + 1) == 0x09)
        {
            spans.append(MarkdownHighlightSpan(range: NSRange(location: i, length: 2), kind: .syntaxMarker))
            inlineStart = i + 2
            if let taskEnd = matchTaskCheckbox(in: text, at: inlineStart, end: end, into: &spans) {
                inlineStart = taskEnd
            }
        } else if first >= 0x30 && first <= 0x39 {
            var d = i
            while d < end && text.character(at: d) >= 0x30 && text.character(at: d) <= 0x39 && (d - i) < 9 {
                d += 1
            }
            if d > i && d + 1 < end {
                let punct = text.character(at: d)
                let after = text.character(at: d + 1)
                if (punct == 0x2E || punct == 0x29) && (after == 0x20 || after == 0x09) {
                    spans.append(MarkdownHighlightSpan(range: NSRange(location: i, length: (d + 2) - i), kind: .syntaxMarker))
                    inlineStart = d + 2
                    if let taskEnd = matchTaskCheckbox(in: text, at: inlineStart, end: end, into: &spans) {
                        inlineStart = taskEnd
                    }
                }
            }
        }

        highlightInlineSpans(in: text, start: inlineStart, end: end, into: &spans)
    }

    private static func matchTaskCheckbox(
        in text: NSString,
        at pos: Int,
        end: Int,
        into spans: inout [MarkdownHighlightSpan]
    ) -> Int? {
        guard pos + 3 <= end,
              text.character(at: pos) == 0x5B,
              text.character(at: pos + 2) == 0x5D
        else { return nil }
        let mark = text.character(at: pos + 1)
        let isChecked = (mark == 0x78 || mark == 0x58)
        guard mark == 0x20 || isChecked else { return nil }
        let after = pos + 3
        guard after == end || text.character(at: after) == 0x20 || text.character(at: after) == 0x09 else {
            return nil
        }
        spans.append(MarkdownHighlightSpan(
            range: NSRange(location: pos, length: 3),
            kind: isChecked ? .taskChecked : .syntaxMarker
        ))
        return min(end, after + 1)
    }

    private static func isThematicBreak(in text: NSString, start: Int, end: Int) -> Bool {
        guard start < end else { return false }
        let ch = text.character(at: start)
        guard ch == 0x2D || ch == 0x2A || ch == 0x5F else { return false }
        var count = 0
        var i = start
        while i < end {
            let c = text.character(at: i)
            if c == ch {
                count += 1
            } else if c != 0x20 && c != 0x09 {
                return false
            }
            i += 1
        }
        return count >= 3
    }

    private static func highlightInlineSpans(
        in text: NSString,
        start: Int,
        end: Int,
        into spans: inout [MarkdownHighlightSpan]
    ) {
        // Negative memoization per delimiter kind guarantees O(n) worst-case per line
        var noClosingDoubleStar = false
        var noClosingDoubleUnder = false
        var noClosingDoubleTilde = false
        var noClosingSingleStar = false
        var noClosingParenForLink = false
        var noClosingBacktickLen1 = false
        var remainingLinkScanBudget = (end - start) * 2

        var i = start
        while i < end {
            let ch = text.character(at: i)

            if ch == 0x5C && i + 1 < end {
                i += 2
                continue
            }

            // Inline code span (`...` or ``...``)
            if ch == 0x60 {
                var tickCount = 0
                while i + tickCount < end && text.character(at: i + tickCount) == 0x60 {
                    tickCount += 1
                }
                if tickCount == 1 && noClosingBacktickLen1 {
                    i += 1
                    continue
                }
                if let closeIdx = findClosingRun(char: 0x60, count: tickCount, in: text, from: i + tickCount, end: end) {
                    spans.append(MarkdownHighlightSpan(range: NSRange(location: i, length: tickCount), kind: .syntaxMarker))
                    let innerLen = closeIdx - (i + tickCount)
                    if innerLen > 0 {
                        spans.append(MarkdownHighlightSpan(range: NSRange(location: i + tickCount, length: innerLen), kind: .inlineCode))
                    }
                    spans.append(MarkdownHighlightSpan(range: NSRange(location: closeIdx, length: tickCount), kind: .syntaxMarker))
                    i = closeIdx + tickCount
                    continue
                } else if tickCount == 1 {
                    noClosingBacktickLen1 = true
                }
                i += tickCount
                continue
            }

            // Strong (**...** or __...__)
            if (ch == 0x2A || ch == 0x5F) && i + 1 < end && text.character(at: i + 1) == ch {
                let alreadyFailed = (ch == 0x2A) ? noClosingDoubleStar : noClosingDoubleUnder
                if !alreadyFailed {
                    if let closeIdx = findClosingDelimiter(char: ch, count: 2, in: text, from: i + 2, end: end) {
                        spans.append(MarkdownHighlightSpan(range: NSRange(location: i, length: 2), kind: .syntaxMarker))
                        let innerLen = closeIdx - (i + 2)
                        if innerLen > 0 {
                            spans.append(MarkdownHighlightSpan(range: NSRange(location: i + 2, length: innerLen), kind: .strong))
                        }
                        spans.append(MarkdownHighlightSpan(range: NSRange(location: closeIdx, length: 2), kind: .syntaxMarker))
                        i = closeIdx + 2
                        continue
                    } else {
                        if ch == 0x2A { noClosingDoubleStar = true } else { noClosingDoubleUnder = true }
                    }
                }
                i += 2
                continue
            }

            // Strikethrough (~~...~~)
            if ch == 0x7E && i + 1 < end && text.character(at: i + 1) == 0x7E {
                if !noClosingDoubleTilde {
                    if let closeIdx = findClosingDelimiter(char: 0x7E, count: 2, in: text, from: i + 2, end: end) {
                        spans.append(MarkdownHighlightSpan(range: NSRange(location: i, length: 2), kind: .syntaxMarker))
                        let innerLen = closeIdx - (i + 2)
                        if innerLen > 0 {
                            spans.append(MarkdownHighlightSpan(range: NSRange(location: i + 2, length: innerLen), kind: .strikethrough))
                        }
                        spans.append(MarkdownHighlightSpan(range: NSRange(location: closeIdx, length: 2), kind: .syntaxMarker))
                        i = closeIdx + 2
                        continue
                    } else {
                        noClosingDoubleTilde = true
                    }
                }
                i += 2
                continue
            }

            // Emphasis (*...*)
            if ch == 0x2A && i + 1 < end && text.character(at: i + 1) != 0x20 && text.character(at: i + 1) != 0x2A {
                if !noClosingSingleStar {
                    if let closeIdx = findClosingDelimiter(char: 0x2A, count: 1, in: text, from: i + 1, end: end) {
                        spans.append(MarkdownHighlightSpan(range: NSRange(location: i, length: 1), kind: .syntaxMarker))
                        let innerLen = closeIdx - (i + 1)
                        if innerLen > 0 {
                            spans.append(MarkdownHighlightSpan(range: NSRange(location: i + 1, length: innerLen), kind: .emphasis))
                        }
                        spans.append(MarkdownHighlightSpan(range: NSRange(location: closeIdx, length: 1), kind: .syntaxMarker))
                        i = closeIdx + 1
                        continue
                    } else {
                        noClosingSingleStar = true
                    }
                }
            }

            // Image or link: ![alt](url) or [label](url)
            if !noClosingParenForLink && remainingLinkScanBudget > 0
                && (ch == 0x5B || (ch == 0x21 && i + 1 < end && text.character(at: i + 1) == 0x5B))
            {
                let openBracket = (ch == 0x21) ? i + 1 : i
                switch parseInlineLink(in: text, openBracket: openBracket, end: end, budget: &remainingLinkScanBudget) {
                case .matched(let labelEnd, let urlEnd):
                    spans.append(MarkdownHighlightSpan(range: NSRange(location: i, length: (openBracket + 1) - i), kind: .syntaxMarker))
                    if labelEnd > openBracket + 1 {
                        spans.append(MarkdownHighlightSpan(
                            range: NSRange(location: openBracket + 1, length: labelEnd - (openBracket + 1)),
                            kind: .linkText
                        ))
                    }
                    spans.append(MarkdownHighlightSpan(range: NSRange(location: labelEnd, length: 2), kind: .syntaxMarker))
                    if urlEnd > labelEnd + 2 {
                        spans.append(MarkdownHighlightSpan(
                            range: NSRange(location: labelEnd + 2, length: urlEnd - (labelEnd + 2)),
                            kind: .linkURL
                        ))
                    }
                    spans.append(MarkdownHighlightSpan(range: NSRange(location: urlEnd, length: 1), kind: .syntaxMarker))
                    i = urlEnd + 1
                    continue
                case .noClosingParenInRemainder:
                    noClosingParenForLink = true
                case .notALink:
                    break
                }
            }

            i += 1
        }
    }

    private enum InlineLinkOutcome {
        case matched(labelEnd: Int, urlEnd: Int)
        case notALink
        case noClosingParenInRemainder
    }

    private static func findClosingRun(char: unichar, count: Int, in text: NSString, from start: Int, end: Int) -> Int? {
        var i = start
        while i < end {
            if text.character(at: i) == char {
                var run = 0
                while i + run < end && text.character(at: i + run) == char {
                    run += 1
                }
                if run == count {
                    return i
                }
                i += run
                continue
            }
            i += 1
        }
        return nil
    }

    private static func findClosingDelimiter(char: unichar, count: Int, in text: NSString, from start: Int, end: Int) -> Int? {
        var i = start
        while i + count <= end {
            let c = text.character(at: i)
            if c == 0x5C {
                i += 2
                continue
            }
            if c == char {
                var matched = true
                for k in 0..<count where text.character(at: i + k) != char {
                    matched = false
                    break
                }
                if matched && i > start && text.character(at: i - 1) != 0x20 {
                    if count == 1 && i + 1 < end && text.character(at: i + 1) == char {
                        i += 2
                        continue
                    }
                    return i
                }
            }
            i += 1
        }
        return nil
    }

    private static func parseInlineLink(
        in text: NSString,
        openBracket: Int,
        end: Int,
        budget: inout Int
    ) -> InlineLinkOutcome {
        var j = openBracket + 1
        while j < end {
            budget -= 1
            if budget <= 0 { return .noClosingParenInRemainder }
            let c = text.character(at: j)
            if c == 0x5C {
                j += 2
                continue
            }
            if c == 0x5D {
                break
            }
            if c == 0x5B {
                return .notALink
            }
            j += 1
        }
        guard j + 1 < end,
              text.character(at: j) == 0x5D,
              text.character(at: j + 1) == 0x28
        else { return .notALink }

        var k = j + 2
        var parenDepth = 0
        var sawCloseParen = false
        while k < end {
            budget -= 1
            if budget <= 0 { return .noClosingParenInRemainder }
            let c = text.character(at: k)
            if c == 0x5C {
                k += 2
                continue
            }
            if c == 0x28 {
                parenDepth += 1
            } else if c == 0x29 {
                sawCloseParen = true
                if parenDepth == 0 {
                    return .matched(labelEnd: j, urlEnd: k)
                }
                parenDepth -= 1
            }
            k += 1
        }
        // Reached end of line with no unmatched closing ')' -> no later link opener on this line can close either
        return (!sawCloseParen || parenDepth == 0) ? .noClosingParenInRemainder : .notALink
    }
}
