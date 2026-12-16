import Foundation

public struct MarkdownHeadingItem: Sendable, Equatable {
    public let level: Int
    public let title: String
    public let lineStart: Int
    public let utf16Start: Int

    public init(level: Int, title: String, lineStart: Int, utf16Start: Int) {
        self.level = level
        self.title = title
        self.lineStart = lineStart
        self.utf16Start = utf16Start
    }
}

/// Fast, single-pass ATX & Setext heading extractor synchronized with LF line numbering (matching MD4C).
/// Skips fenced code blocks cleanly and works in Editor-only, Split, and Preview modes without a WKWebView.
public enum MarkdownOutlineExtractor {
    public static func extractHeadings(from text: String) -> [MarkdownHeadingItem] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        let total = ns.length
        var headings: [MarkdownHeadingItem] = []

        var fenceChar: unichar = 0
        var fenceLen: Int = 0
        var lineIndex = 0
        var pos = 0

        var prevCandidateTitle: String? = nil
        var prevCandidateLine: Int = 0
        var prevCandidateUTF16: Int = 0

        while pos < total {
            let nl = ns.range(of: "\n", options: [], range: NSRange(location: pos, length: total - pos))
            let nextPos = (nl.location == NSNotFound) ? total : (nl.location + 1)
            var endNoNL = (nl.location == NSNotFound) ? total : nl.location
            if endNoNL > pos && ns.character(at: endNoNL - 1) == 0x0D {
                endNoNL -= 1
            }

            var i = pos
            var spaces = 0
            while i < endNoNL && ns.character(at: i) == 0x20 && spaces < 3 {
                i += 1
                spaces += 1
            }

            if i < endNoNL {
                let ch = ns.character(at: i)
                if let fence = MarkdownSyntaxHighlighter.parseFenceLine(in: ns, start: pos, end: endNoNL) {
                    if fenceLen == 0 {
                        fenceChar = fence.char
                        fenceLen = fence.count
                    } else if fence.char == fenceChar && fence.count >= fenceLen && fence.isClosingOnly {
                        fenceChar = 0
                        fenceLen = 0
                    }
                    prevCandidateTitle = nil
                } else if fenceLen == 0 {
                    // Check Setext underline (`===` or `---`) when preceded by a plain paragraph line
                    if let prevTitle = prevCandidateTitle,
                       let setextLevel = matchSetextUnderline(in: ns, start: i, end: endNoNL)
                    {
                        headings.append(MarkdownHeadingItem(
                            level: setextLevel,
                            title: prevTitle,
                            lineStart: prevCandidateLine,
                            utf16Start: prevCandidateUTF16
                        ))
                        prevCandidateTitle = nil
                    } else if ch == 0x23 {
                        var h = i
                        while h < endNoNL && ns.character(at: h) == 0x23 && (h - i) < 7 {
                            h += 1
                        }
                        let level = h - i
                        if level >= 1 && level <= 6 && (h == endNoNL || ns.character(at: h) == 0x20 || ns.character(at: h) == 0x09) {
                            var titleStart = h
                            while titleStart < endNoNL && (ns.character(at: titleStart) == 0x20 || ns.character(at: titleStart) == 0x09) {
                                titleStart += 1
                            }
                            var titleEnd = endNoNL
                            while titleEnd > titleStart && (ns.character(at: titleEnd - 1) == 0x20 || ns.character(at: titleEnd - 1) == 0x09) {
                                titleEnd -= 1
                            }
                            var hashTrim = titleEnd
                            while hashTrim > titleStart && ns.character(at: hashTrim - 1) == 0x23 {
                                hashTrim -= 1
                            }
                            if hashTrim < titleEnd && (hashTrim == titleStart || ns.character(at: hashTrim - 1) == 0x20 || ns.character(at: hashTrim - 1) == 0x09) {
                                titleEnd = hashTrim
                                while titleEnd > titleStart && (ns.character(at: titleEnd - 1) == 0x20 || ns.character(at: titleEnd - 1) == 0x09) {
                                    titleEnd -= 1
                                }
                            }
                            let rawTitle = ns.substring(with: NSRange(location: titleStart, length: max(0, titleEnd - titleStart)))
                            if !rawTitle.isEmpty {
                                headings.append(MarkdownHeadingItem(
                                    level: level,
                                    title: rawTitle,
                                    lineStart: lineIndex,
                                    utf16Start: pos
                                ))
                            }
                            prevCandidateTitle = nil
                        } else {
                            let plain = ns.substring(with: NSRange(location: i, length: endNoNL - i)).trimmingCharacters(in: .whitespaces)
                            prevCandidateTitle = plain.isEmpty ? nil : plain
                            prevCandidateLine = lineIndex
                            prevCandidateUTF16 = pos
                        }
                    } else if ch == 0x3E || ((ch == 0x2D || ch == 0x2A || ch == 0x2B) && i + 1 < endNoNL && ns.character(at: i + 1) == 0x20) {
                        prevCandidateTitle = nil
                    } else {
                        let plain = ns.substring(with: NSRange(location: i, length: endNoNL - i)).trimmingCharacters(in: .whitespaces)
                        prevCandidateTitle = plain.isEmpty ? nil : plain
                        prevCandidateLine = lineIndex
                        prevCandidateUTF16 = pos
                    }
                } else {
                    prevCandidateTitle = nil
                }
            } else {
                prevCandidateTitle = nil
            }

            lineIndex += 1
            if nextPos <= pos { break }
            pos = nextPos
        }

        return headings
    }

    private static func matchSetextUnderline(in ns: NSString, start: Int, end: Int) -> Int? {
        guard start < end else { return nil }
        let ch = ns.character(at: start)
        guard ch == 0x3D || ch == 0x2D else { return nil } // '=' or '-'
        var i = start
        var run = 0
        while i < end && ns.character(at: i) == ch {
            i += 1
            run += 1
        }
        guard run >= 1 else { return nil }
        while i < end {
            let c = ns.character(at: i)
            if c != 0x20 && c != 0x09 { return nil }
            i += 1
        }
        return ch == 0x3D ? 1 : 2
    }

    public static func filter(_ headings: [MarkdownHeadingItem], query: String) -> [MarkdownHeadingItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return headings }
        let tokens = trimmed.lowercased().split(whereSeparator: { $0.isWhitespace })
        return headings.filter { item in
            let lower = item.title.lowercased()
            return tokens.allSatisfy { lower.contains($0) }
        }
    }
}
