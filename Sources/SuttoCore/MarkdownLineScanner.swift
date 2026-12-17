import Foundation

/// Pure UTF-16 `NSString` line and prefix scanning primitives shared across SuttoCore.
/// Keeps hot scanning loops allocation-free while guaranteeing identical Markdown line semantics.
enum MarkdownLineScanner {
    struct LineBounds {
        let endNoNL: Int
        let nextPos: Int
    }

    enum ListMarkerKind {
        case unordered(char: unichar)
        case ordered(digitsStart: Int, digitsEnd: Int, punctuation: unichar)
    }

    struct ListMarkerMatch {
        let kind: ListMarkerKind
        let afterMarker: Int
    }

    struct TaskCheckboxMatch {
        let isChecked: Bool
        let boxEnd: Int
        let afterSpace: Int
    }

    @inline(__always)
    static func isSpaceOrTab(_ c: unichar) -> Bool {
        c == 0x20 || c == 0x09
    }

    /// Finds the next LF boundary within `[searchFrom ?? lineStart, limit)` and trims a trailing CR.
    @inline(__always)
    static func nextLineBounds(
        in text: NSString,
        from lineStart: Int,
        searchFrom: Int? = nil,
        limit: Int
    ) -> LineBounds {
        let probe = searchFrom ?? lineStart
        let nl = text.range(of: "\n", options: [], range: NSRange(location: probe, length: limit - probe))
        let nextPos = (nl.location == NSNotFound) ? limit : (nl.location + 1)
        var endNoNL = (nl.location == NSNotFound) ? limit : nl.location
        if endNoNL > lineStart && text.character(at: endNoNL - 1) == 0x0D {
            endNoNL -= 1
        }
        return LineBounds(endNoNL: endNoNL, nextPos: nextPos)
    }

    /// Matches a Setext heading underline (`===` -> level 1, `---` -> level 2) with optional trailing whitespace.
    static func matchSetextUnderline(in text: NSString, start: Int, end: Int) -> Int? {
        guard start < end else { return nil }
        let ch = text.character(at: start)
        guard ch == 0x3D || ch == 0x2D else { return nil } // '=' or '-'
        var i = start
        var run = 0
        while i < end && text.character(at: i) == ch {
            i += 1
            run += 1
        }
        guard run >= 1 else { return nil }
        while i < end {
            if !isSpaceOrTab(text.character(at: i)) { return nil }
            i += 1
        }
        return ch == 0x3D ? 1 : 2
    }

    /// Matches an ATX heading (`#{1,6}` followed by space/tab or EOL) and trims optional closing `#` runs.
    static func matchATXHeading(in text: NSString, start: Int, end: Int) -> (level: Int, title: String)? {
        guard start < end, text.character(at: start) == 0x23 else { return nil }
        var h = start
        while h < end && text.character(at: h) == 0x23 && (h - start) < 7 {
            h += 1
        }
        let level = h - start
        guard level >= 1 && level <= 6 else { return nil }
        guard h == end || isSpaceOrTab(text.character(at: h)) else { return nil }

        var titleStart = h
        while titleStart < end && isSpaceOrTab(text.character(at: titleStart)) {
            titleStart += 1
        }
        var titleEnd = end
        while titleEnd > titleStart && isSpaceOrTab(text.character(at: titleEnd - 1)) {
            titleEnd -= 1
        }
        var hashTrim = titleEnd
        while hashTrim > titleStart && text.character(at: hashTrim - 1) == 0x23 {
            hashTrim -= 1
        }
        if hashTrim < titleEnd && (hashTrim == titleStart || isSpaceOrTab(text.character(at: hashTrim - 1))) {
            titleEnd = hashTrim
            while titleEnd > titleStart && isSpaceOrTab(text.character(at: titleEnd - 1)) {
                titleEnd -= 1
            }
        }
        let title = text.substring(with: NSRange(location: titleStart, length: max(0, titleEnd - titleStart)))
        return (level, title)
    }

    /// Returns `true` if `text[start..<end]` is a thematic break (`---`, `***`, `___`, optional spaces/tabs).
    static func isThematicBreak(in text: NSString, start: Int, end: Int) -> Bool {
        guard start < end else { return false }
        let ch = text.character(at: start)
        guard ch == 0x2D || ch == 0x2A || ch == 0x5F else { return false }
        var count = 0
        var i = start
        while i < end {
            let c = text.character(at: i)
            if c == ch {
                count += 1
            } else if !isSpaceOrTab(c) {
                return false
            }
            i += 1
        }
        return count >= 3
    }

    static func isThematicBreak(_ line: String) -> Bool {
        let ns = line as NSString
        var i = 0
        let end = ns.length
        while i < end && isSpaceOrTab(ns.character(at: i)) {
            i += 1
        }
        return isThematicBreak(in: ns, start: i, end: end)
    }

    /// Finds an exact-length run of `count` backticks starting at or after `start` within `[start, end)`.
    static func findClosingBacktickRun(in text: NSString, from start: Int, end: Int, count: Int) -> Int? {
        var i = start
        while i < end {
            if text.character(at: i) == 0x60 {
                var run = 0
                while i + run < end && text.character(at: i + run) == 0x60 {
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

    /// Strips matching outer double or single YAML quotes.
    static func unquoteYAML(_ s: String) -> String {
        guard s.count >= 2 else { return s }
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    /// Matches an unordered (`- `, `* `, `+ `) or ordered (`1. `, `1) `) list marker at `pos`.
    static func matchListMarker(
        in text: NSString,
        at pos: Int,
        end: Int,
        allowTabAfterMarker: Bool
    ) -> ListMarkerMatch? {
        guard pos < end else { return nil }
        let ch = text.character(at: pos)
        if (ch == 0x2D || ch == 0x2A || ch == 0x2B), pos + 1 < end {
            let after = text.character(at: pos + 1)
            if after == 0x20 || (allowTabAfterMarker && after == 0x09) {
                return ListMarkerMatch(kind: .unordered(char: ch), afterMarker: pos + 2)
            }
        } else if ch >= 0x30 && ch <= 0x39 {
            var d = pos
            while d < end && text.character(at: d) >= 0x30 && text.character(at: d) <= 0x39 && (d - pos) < 9 {
                d += 1
            }
            if d > pos && d + 1 < end {
                let punct = text.character(at: d)
                let after = text.character(at: d + 1)
                if (punct == 0x2E || punct == 0x29) && (after == 0x20 || (allowTabAfterMarker && after == 0x09)) {
                    return ListMarkerMatch(
                        kind: .ordered(digitsStart: pos, digitsEnd: d, punctuation: punct),
                        afterMarker: d + 2
                    )
                }
            }
        }
        return nil
    }

    /// Matches a GFM task checkbox (`[ ]`, `[x]`, `[X]`) followed by EOL or whitespace at `pos`.
    static func matchTaskCheckbox(
        in text: NSString,
        at pos: Int,
        end: Int,
        allowTabAfterBox: Bool
    ) -> TaskCheckboxMatch? {
        guard pos + 3 <= end,
              text.character(at: pos) == 0x5B,
              text.character(at: pos + 2) == 0x5D
        else { return nil }
        let mark = text.character(at: pos + 1)
        let isChecked = (mark == 0x78 || mark == 0x58)
        guard mark == 0x20 || isChecked else { return nil }
        let after = pos + 3
        if after == end {
            return TaskCheckboxMatch(isChecked: isChecked, boxEnd: after, afterSpace: after)
        }
        let next = text.character(at: after)
        guard next == 0x20 || (allowTabAfterBox && next == 0x09) else { return nil }
        return TaskCheckboxMatch(isChecked: isChecked, boxEnd: after, afterSpace: after + 1)
    }
}
