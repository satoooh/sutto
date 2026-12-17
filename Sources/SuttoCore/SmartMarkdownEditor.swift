import Foundation

public struct SmartEditResult: Sendable, Equatable {
    public let replacementRange: NSRange
    public let replacementText: String
    public let newSelectedRange: NSRange

    public init(replacementRange: NSRange, replacementText: String, newSelectedRange: NSRange) {
        self.replacementRange = replacementRange
        self.replacementText = replacementText
        self.newSelectedRange = newSelectedRange
    }
}

/// Pure, non-intrusive smart Markdown editing helpers.
/// Every operation returns a single `SmartEditResult` suitable for 1-step Undo via `NSTextView`.
public enum SmartMarkdownEditor {
    /// Handles Enter on Markdown list items (`- `, `* `, `+ `, `- [ ] `, `- [x] `, `1. `) and blockquotes (`> `).
    /// Skips fenced code blocks and thematic breaks (`* * *`, `- - -`).
    public static func handleNewline(
        in text: NSString,
        selectedRange: NSRange,
        isInsideCodeFence: Bool = false
    ) -> SmartEditResult? {
        guard !isInsideCodeFence, selectedRange.length == 0, selectedRange.location <= text.length else {
            return nil
        }
        let lineRange = lfLineRange(in: text, for: NSRange(location: selectedRange.location, length: 0))
        let lineEndNoNL = trimmedLineEnd(in: text, lineRange: lineRange)
        let cursorInLine = selectedRange.location - lineRange.location
        let lineStr = text.substring(with: NSRange(location: lineRange.location, length: lineEndNoNL - lineRange.location))

        if isEditorThematicBreak(lineStr) { return nil }
        guard let parsed = parseContinuablePrefix(lineStr) else { return nil }
        guard cursorInLine >= parsed.prefixUTF16Length else { return nil }

        let rest = (lineStr as NSString).substring(from: parsed.prefixUTF16Length)
        let restTrimmed = rest.trimmingCharacters(in: .whitespaces)

        if restTrimmed.isEmpty && selectedRange.location == lineEndNoNL {
            let clearRange = NSRange(location: lineRange.location, length: lineEndNoNL - lineRange.location)
            return SmartEditResult(
                replacementRange: clearRange,
                replacementText: "",
                newSelectedRange: NSRange(location: lineRange.location, length: 0)
            )
        }

        let insertion = "\n" + parsed.nextLinePrefix
        let newCaret = selectedRange.location + (insertion as NSString).length
        return SmartEditResult(
            replacementRange: selectedRange,
            replacementText: insertion,
            newSelectedRange: NSRange(location: newCaret, length: 0)
        )
    }

    /// Indents (`isBacktab == false`) or outdents (`isBacktab == true`) Markdown list lines cleanly.
    /// - Maps start & exclusive end independently through every line edit so emojis/surrogates are NEVER split!
    /// - Uses ordered-list marker width (e.g. 3 spaces for `1. `) so nested ordered lists actually nest in GFM.
    /// - Skips blank lines (no trailing spaces) and skips fenced code blocks.
    public static func handleTab(
        in text: NSString,
        selectedRange: NSRange,
        isBacktab: Bool,
        isInsideCodeFence: Bool = false,
        tabWidth: Int = 2
    ) -> SmartEditResult? {
        guard !isInsideCodeFence, selectedRange.location <= text.length else { return nil }
        let clampedLen = min(selectedRange.length, text.length - selectedRange.location)
        let safeRange = NSRange(location: selectedRange.location, length: clampedLen)
        let linesRange = lfLineRange(in: text, for: safeRange)
        let blockStr = text.substring(with: linesRange)
        let lines = splitLinesPreservingEndings(blockStr)

        let listInfos = lines.map { listMarkerWidth(of: $0.content, defaultIndent: max(2, tabWidth)) }
        guard let firstListWidth = listInfos.compactMap({ $0 }).first else { return nil }

        let origStart = safeRange.location
        let origEnd = safeRange.location + safeRange.length

        var mappedStart = origStart
        var mappedEnd = origEnd
        var newBlock = ""
        newBlock.reserveCapacity(blockStr.count + lines.count * 4)

        var origCursor = linesRange.location
        var cumulativeDelta = 0
        var anyChanged = false

        for (idx, line) in lines.enumerated() {
            let lineUTF16Len = (line.content as NSString).length
            let endingUTF16Len = (line.ending as NSString).length
            let lineStartOrig = origCursor
            let lineEndOrig = origCursor + lineUTF16Len + endingUTF16Len

            let isBlankLine = line.content.trimmingCharacters(in: .whitespaces).isEmpty
            let indentStep = listInfos[idx] ?? firstListWidth

            let delta: Int
            var updatedContent = line.content

            if isBlankLine {
                delta = 0
            } else if isBacktab {
                let maxRemove = min(indentStep, leadingIndentLength(line.content))
                if maxRemove > 0 {
                    var removed = 0
                    while removed < maxRemove, let first = updatedContent.first {
                        if first == "\t" {
                            updatedContent.removeFirst()
                            removed += 1
                            break
                        } else if first == " " {
                            updatedContent.removeFirst()
                            removed += 1
                        } else {
                            break
                        }
                    }
                    delta = -removed
                } else {
                    delta = 0
                }
            } else {
                let pad = String(repeating: " ", count: indentStep)
                updatedContent = pad + line.content
                delta = indentStep
            }

            if delta != 0 { anyChanged = true }

            // Map origStart and origEnd if they fall inside this line
            let blockEnd = linesRange.location + linesRange.length
            let isLastLine = (idx == lines.count - 1)
            func mapBoundary(_ pt: Int, into target: inout Int) {
                if pt >= lineStartOrig && pt < lineEndOrig {
                    let inLine = pt - lineStartOrig
                    if delta > 0 {
                        target = lineStartOrig + cumulativeDelta + inLine + delta
                    } else if delta < 0 {
                        target = lineStartOrig + cumulativeDelta + max(0, inLine + delta)
                    } else {
                        target = pt + cumulativeDelta
                    }
                } else if pt == blockEnd && isLastLine {
                    target = lineEndOrig + cumulativeDelta + delta
                }
            }
            mapBoundary(origStart, into: &mappedStart)
            mapBoundary(origEnd, into: &mappedEnd)

            newBlock.append(updatedContent)
            newBlock.append(line.ending)
            cumulativeDelta += delta
            origCursor = lineEndOrig
        }

        guard anyChanged else { return nil }
        let newTotalLen = text.length + cumulativeDelta
        let clampedStart = max(0, min(mappedStart, newTotalLen))
        let clampedEnd = max(clampedStart, min(mappedEnd, newTotalLen))
        return SmartEditResult(
            replacementRange: linesRange,
            replacementText: newBlock,
            newSelectedRange: NSRange(location: clampedStart, length: clampedEnd - clampedStart)
        )
    }

    /// Wraps a non-empty selection with `prefix` and `suffix`, or toggles them off if already wrapped.
    /// Avoids mistaking `**bold**` as `*italic*` when toggling single `*`.
    public static func wrapSelection(
        in text: NSString,
        selectedRange: NSRange,
        prefix: String,
        suffix: String,
        toggleIfWrapped: Bool = true
    ) -> SmartEditResult? {
        guard selectedRange.length > 0,
              selectedRange.location + selectedRange.length <= text.length
        else { return nil }

        let pLen = (prefix as NSString).length
        let sLen = (suffix as NSString).length
        let selected = text.substring(with: selectedRange)
        let isSingleStar = (prefix == "*" && suffix == "*")

        // Case 1: surrounding text already has prefix + suffix
        if toggleIfWrapped,
           selectedRange.location >= pLen,
           selectedRange.location + selectedRange.length + sLen <= text.length
        {
            let beforeStart = selectedRange.location - pLen
            let afterStart = selectedRange.location + selectedRange.length
            let before = text.substring(with: NSRange(location: beforeStart, length: pLen))
            let after = text.substring(with: NSRange(location: afterStart, length: sLen))
            let isActuallyBold = isSingleStar
                && ((beforeStart > 0 && text.character(at: beforeStart - 1) == 0x2A)
                    || (afterStart + 1 < text.length && text.character(at: afterStart + 1) == 0x2A))
            if before == prefix && after == suffix && !isActuallyBold {
                let outer = NSRange(location: beforeStart, length: pLen + selectedRange.length + sLen)
                return SmartEditResult(
                    replacementRange: outer,
                    replacementText: selected,
                    newSelectedRange: NSRange(location: beforeStart, length: selectedRange.length)
                )
            }
        }

        // Case 2: selection itself starts with prefix and ends with suffix
        if toggleIfWrapped,
           selectedRange.length > pLen + sLen,
           selected.hasPrefix(prefix),
           selected.hasSuffix(suffix)
        {
            let isActuallyBold = isSingleStar && selected.hasPrefix("**") && selected.hasSuffix("**")
            if !isActuallyBold {
                let inner = (selected as NSString).substring(with: NSRange(location: pLen, length: selectedRange.length - pLen - sLen))
                return SmartEditResult(
                    replacementRange: selectedRange,
                    replacementText: inner,
                    newSelectedRange: NSRange(location: selectedRange.location, length: (inner as NSString).length)
                )
            }
        }

        let wrapped = prefix + selected + suffix
        return SmartEditResult(
            replacementRange: selectedRange,
            replacementText: wrapped,
            newSelectedRange: NSRange(location: selectedRange.location + pLen, length: selectedRange.length)
        )
    }

    /// Wraps a non-empty single-line selection into `[selected](url)` when pasting a valid HTTP(S) URL
    /// or invoking Cmd+K.
    /// When `requireValidURL == true` (smart paste), refuses to corrupt selections that are themselves URLs,
    /// sit inside a link destination `(...)`, sit inside inline/fenced code, or contain `[` / `]`.
    public static func linkifySelection(
        in text: NSString,
        selectedRange: NSRange,
        urlString: String?,
        requireValidURL: Bool,
        isInsideCodeFence: Bool = false
    ) -> SmartEditResult? {
        guard selectedRange.length > 0,
              selectedRange.location + selectedRange.length <= text.length
        else { return nil }

        let selected = text.substring(with: selectedRange)
        if requireValidURL {
            guard !isInsideCodeFence,
                  !selected.contains("\n"),
                  !selected.contains("\r"),
                  !selected.contains("["),
                  !selected.contains("]"),
                  !selected.contains("`"),
                  !isValidHTTPURL(selected),
                  !isInsideLinkDestinationOrCodeSpan(in: text, range: selectedRange)
            else {
                return nil
            }
            guard let rawURL = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
                  isValidHTTPURL(rawURL)
            else {
                return nil
            }
            let dest = serializeMarkdownLinkDestination(rawURL)
            let replacement = "[\(selected)](\(dest))"
            let caretEnd = selectedRange.location + (replacement as NSString).length
            return SmartEditResult(
                replacementRange: selectedRange,
                replacementText: replacement,
                newSelectedRange: NSRange(location: caretEnd, length: 0)
            )
        }

        let safeLabel = selected
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
        let safeLabelLen = (safeLabel as NSString).length
        let dest: String
        if let rawURL = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
           isValidHTTPURL(rawURL)
        {
            dest = serializeMarkdownLinkDestination(rawURL)
        } else {
            dest = "https://"
        }
        let replacement = "[\(safeLabel)](\(dest))"
        let urlStart = selectedRange.location + 1 + safeLabelLen + 2
        return SmartEditResult(
            replacementRange: selectedRange,
            replacementText: replacement,
            newSelectedRange: NSRange(location: urlStart, length: (dest as NSString).length)
        )
    }

    public static func isValidHTTPURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
              let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = comps.host,
              !host.isEmpty
        else {
            return false
        }
        return true
    }

    private static func serializeMarkdownLinkDestination(_ url: String) -> String {
        var depth = 0
        var balanced = true
        for ch in url {
            if ch == "(" { depth += 1 }
            else if ch == ")" {
                depth -= 1
                if depth < 0 { balanced = false; break }
            }
        }
        if !balanced || depth != 0 {
            if !url.contains("<") && !url.contains(">") {
                return "<\(url)>"
            }
            return url
                .replacingOccurrences(of: "(", with: "%28")
                .replacingOccurrences(of: ")", with: "%29")
        }
        return url
    }

    private static func isInsideLinkDestinationOrCodeSpan(in text: NSString, range: NSRange) -> Bool {
        let lineRange = lfLineRange(in: text, for: NSRange(location: range.location, length: 0))
        let prefixLen = range.location - lineRange.location
        guard prefixLen > 0 else { return false }
        let prefix = text.substring(with: NSRange(location: lineRange.location, length: prefixLen))

        // Inside inline code span if odd number of unescaped backticks precede the selection on this line
        var backticks = 0
        var escaped = false
        for ch in prefix {
            if escaped { escaped = false; continue }
            if ch == "\\" { escaped = true; continue }
            if ch == "`" { backticks += 1 }
        }
        if backticks % 2 == 1 { return true }

        // Inside `[...](...` destination if last `](` on the line has no closing `)` before selection
        if let lastOpen = prefix.range(of: "](", options: .backwards) {
            let afterOpen = prefix[lastOpen.upperBound...]
            if !afterOpen.contains(")") {
                return true
            }
        }
        return false
    }

    private struct ContinuablePrefix {
        let prefixUTF16Length: Int
        let nextLinePrefix: String
    }

    private static func parseContinuablePrefix(_ line: String) -> ContinuablePrefix? {
        let ns = line as NSString
        let len = ns.length
        var i = 0
        while i < len && (ns.character(at: i) == 0x20 || ns.character(at: i) == 0x09) {
            i += 1
        }
        guard i < len else { return nil }
        let indent = ns.substring(to: i)
        let first = ns.character(at: i)

        // Blockquote: `> `
        if first == 0x3E {
            let hasSpace = (i + 1 < len && ns.character(at: i + 1) == 0x20)
            guard hasSpace || i + 1 == len else { return nil }
            let prefixLen = hasSpace ? (i + 2) : (i + 1)
            return ContinuablePrefix(prefixUTF16Length: prefixLen, nextLinePrefix: indent + "> ")
        }

        // Unordered/ordered list + optional task checkbox
        guard let marker = MarkdownLineScanner.matchListMarker(in: ns, at: i, end: len, allowTabAfterMarker: false) else {
            return nil
        }
        switch marker.kind {
        case .unordered(let ch):
            let markerChar = String(UnicodeScalar(ch)!)
            if let box = MarkdownLineScanner.matchTaskCheckbox(in: ns, at: marker.afterMarker, end: len, allowTabAfterBox: false) {
                return ContinuablePrefix(
                    prefixUTF16Length: box.afterSpace,
                    nextLinePrefix: "\(indent)\(markerChar) [ ] "
                )
            }
            return ContinuablePrefix(
                prefixUTF16Length: marker.afterMarker,
                nextLinePrefix: "\(indent)\(markerChar) "
            )
        case .ordered(let digitsStart, let digitsEnd, let punct):
            let numStr = ns.substring(with: NSRange(location: digitsStart, length: digitsEnd - digitsStart))
            let num = Int(numStr) ?? 1
            let punctChar = String(UnicodeScalar(punct)!)
            return ContinuablePrefix(
                prefixUTF16Length: marker.afterMarker,
                nextLinePrefix: "\(indent)\(num + 1)\(punctChar) "
            )
        }
    }

    /// Handles `Tab` / `Shift+Tab` inside a Markdown pipe table (validated by a contiguous delimiter row):
    /// moves between data cells, skips the delimiter row in both directions, and on forward `Tab` from
    /// the last cell of the last row appends a new empty pipe row matching columns and indentation.
    /// Never activates inside code fences or on plain prose like `|x| + |y|`.
    public static func handleTableTab(
        in text: NSString,
        selectedRange: NSRange,
        isBacktab: Bool,
        isInsideCodeFence: Bool = false
    ) -> SmartEditResult? {
        guard !isInsideCodeFence, selectedRange.location <= text.length else { return nil }
        guard let block = parseTableBlock(in: text, atUTF16Offset: selectedRange.location) else {
            return nil
        }

        let currentRow = block.rows[block.currentRowIndex]
        let cells = currentRow.cells
        guard !cells.isEmpty else { return nil }

        // If caret is on the delimiter row itself, step directly to the immediately adjacent row
        if currentRow.isDelimiter {
            let adjacent = block.currentRowIndex + (isBacktab ? -1 : 1)
            if block.rows.indices.contains(adjacent),
               let cell = isBacktab ? block.rows[adjacent].cells.last : block.rows[adjacent].cells.first
            {
                return selectionOnlyResult(cell.inner)
            }
            return isBacktab ? nil : appendEmptyTableRow(after: currentRow, columnCount: cells.count)
        }

        let caret = selectedRange.location
        // Caret before the opening pipe: forward Tab selects cell 0; Backtab leaves table
        if caret < currentRow.firstPipeUTF16 {
            return isBacktab ? nil : selectionOnlyResult(cells[0].inner)
        }

        let currentIndex = cells.firstIndex { caret <= $0.outerEnd } ?? (cells.count - 1)

        if isBacktab {
            if currentIndex > 0 {
                return selectionOnlyResult(cells[currentIndex - 1].inner)
            }
            return adjacentDataRowCell(in: block, from: block.currentRowIndex, backwards: true)
                .map(selectionOnlyResult)
        }

        // Forward Tab within current row
        if currentIndex + 1 < cells.count {
            return selectionOnlyResult(cells[currentIndex + 1].inner)
        }

        // Jump to first cell of next non-delimiter table row
        if let cell = adjacentDataRowCell(in: block, from: block.currentRowIndex, backwards: false) {
            return selectionOnlyResult(cell)
        }

        // At the last cell of the last data row (including header-only + delimiter): append after the last table row
        let anchorRow = block.rows[block.rows.count - 1]
        return appendEmptyTableRow(after: anchorRow, columnCount: cells.count)
    }

    private static func adjacentDataRowCell(
        in block: TableBlockInfo,
        from rowIndex: Int,
        backwards: Bool
    ) -> NSRange? {
        let step = backwards ? -1 : 1
        var idx = rowIndex + step
        while idx >= 0 && idx < block.rows.count {
            if !block.rows[idx].isDelimiter {
                return backwards ? block.rows[idx].cells.last?.inner : block.rows[idx].cells.first?.inner
            }
            idx += step
        }
        return nil
    }

    /// Handles `Return` on a Markdown pipe table row (validated by a contiguous delimiter row):
    /// inserts a fresh empty row (always below the delimiter when triggered from the header),
    /// or clears an empty trailing body row to exit the table cleanly (e.g. pressing Return twice).
    public static func handleTableNewline(
        in text: NSString,
        selectedRange: NSRange,
        isInsideCodeFence: Bool = false
    ) -> SmartEditResult? {
        guard !isInsideCodeFence, selectedRange.location <= text.length else {
            return nil
        }
        guard let block = parseTableBlock(in: text, atUTF16Offset: selectedRange.location) else {
            return nil
        }
        let currentRow = block.rows[block.currentRowIndex]
        let cells = currentRow.cells
        guard !cells.isEmpty else { return nil }

        // Require selection to stay on the current row
        let selEnd = selectedRange.location + selectedRange.length
        guard selEnd <= currentRow.lineEndNoNL else { return nil }

        // Allow Return with empty caret on the row, or when a single cell is selected (e.g. right after Tab)
        if selectedRange.length > 0 {
            let matchesSingleCell = cells.contains {
                selectedRange.location >= $0.inner.location && selEnd <= ($0.inner.location + $0.inner.length)
            }
            guard matchesSingleCell else { return nil }
        }

        // On the delimiter row itself, only handle caret at line end to append the first body row
        if currentRow.isDelimiter {
            guard selectedRange.length == 0 && selectedRange.location == currentRow.lineEndNoNL else {
                return nil
            }
            return appendEmptyTableRow(after: currentRow, columnCount: cells.count)
        }

        // Pressing Return on an all-empty trailing body row clears it and exits the table (works from any caret position on that row)
        let isBodyRow = block.currentRowIndex > block.delimiterRowIndex
        let isTrailingRow = block.currentRowIndex == block.rows.count - 1
        let allEmpty = cells.allSatisfy { $0.inner.length == 0 }
        if isBodyRow && isTrailingRow && allEmpty {
            return SmartEditResult(
                replacementRange: NSRange(location: currentRow.lineRange.location, length: currentRow.lineEndNoNL - currentRow.lineRange.location),
                replacementText: "",
                newSelectedRange: NSRange(location: currentRow.lineRange.location, length: 0)
            )
        }

        // On the header row, insert the new row BELOW the delimiter row so the table structure stays valid
        if block.currentRowIndex < block.delimiterRowIndex {
            let delimiterRow = block.rows[block.delimiterRowIndex]
            return appendEmptyTableRow(after: delimiterRow, columnCount: cells.count)
        }

        // On a body row, insert a new empty row directly below the current row
        return appendEmptyTableRow(after: currentRow, columnCount: cells.count)
    }

    private struct TableCellSpan {
        let inner: NSRange
        let outerEnd: Int
    }

    private struct TableRowInfo {
        let lineRange: NSRange
        let lineEndNoNL: Int
        let firstPipeUTF16: Int
        let leadingIndent: String
        let cells: [TableCellSpan]
        let isDelimiter: Bool
    }

    private struct TableBlockInfo {
        let rows: [TableRowInfo]
        let currentRowIndex: Int
        let delimiterRowIndex: Int
    }

    private static func selectionOnlyResult(_ range: NSRange) -> SmartEditResult {
        SmartEditResult(
            replacementRange: NSRange(location: range.location, length: 0),
            replacementText: "",
            newSelectedRange: range
        )
    }

    private static func appendEmptyTableRow(after row: TableRowInfo, columnCount: Int) -> SmartEditResult {
        let newRow = "\n" + row.leadingIndent + makeEmptyTableRow(columnCount: columnCount)
        let indentUTF16 = (row.leadingIndent as NSString).length
        let firstCellCaret = row.lineEndNoNL + 1 + indentUTF16 + 2 // after "\n" + indent + "| "
        return SmartEditResult(
            replacementRange: NSRange(location: row.lineEndNoNL, length: 0),
            replacementText: newRow,
            newSelectedRange: NSRange(location: firstCellCaret, length: 0)
        )
    }

    private static func makeEmptyTableRow(columnCount: Int) -> String {
        let cols = max(1, columnCount)
        return "|" + String(repeating: "  |", count: cols)
    }

    private static func parseTableBlock(in text: NSString, atUTF16Offset offset: Int) -> TableBlockInfo? {
        let curLineRange = lfLineRange(in: text, for: NSRange(location: offset, length: 0))
        guard let curRow = parseTableRow(in: text, lineRange: curLineRange) else {
            return nil
        }

        // Scan upward for contiguous pipe-table rows (bounded to 200 rows)
        var upperRows: [TableRowInfo] = []
        var scanPos = curLineRange.location
        var steps = 0
        while scanPos > 0 && steps < 200 {
            let prevRange = lfLineRange(in: text, for: NSRange(location: scanPos - 1, length: 0))
            guard let row = parseTableRow(in: text, lineRange: prevRange) else { break }
            upperRows.append(row)
            scanPos = prevRange.location
            steps += 1
        }
        upperRows.reverse()

        // Scan downward for contiguous pipe-table rows (bounded to 200 rows)
        var lowerRows: [TableRowInfo] = []
        var nextPos = curLineRange.location + curLineRange.length
        steps = 0
        while nextPos < text.length && steps < 200 {
            let nextRange = lfLineRange(in: text, for: NSRange(location: nextPos, length: 0))
            guard let row = parseTableRow(in: text, lineRange: nextRange) else { break }
            lowerRows.append(row)
            let advance = nextRange.location + nextRange.length
            if advance <= nextPos { break }
            nextPos = advance
            steps += 1
        }

        var rows = upperRows
        let currentIdx = rows.count
        rows.append(curRow)
        rows.append(contentsOf: lowerRows)

        // GFM pipe tables require at least a header row (row 0) followed immediately by a delimiter row (row 1)
        guard rows.count >= 2, rows[1].isDelimiter else {
            return nil
        }
        return TableBlockInfo(rows: rows, currentRowIndex: currentIdx, delimiterRowIndex: 1)
    }

    private static func isUnicodeWhitespace(_ codeUnit: unichar) -> Bool {
        if MarkdownLineScanner.isSpaceOrTab(codeUnit) { return true }
        guard let scalar = UnicodeScalar(codeUnit) else { return false }
        return CharacterSet.whitespaces.contains(scalar)
    }

    private static func isEditorThematicBreak(_ line: String) -> Bool {
        MarkdownLineScanner.isThematicBreak(line.trimmingCharacters(in: .whitespaces))
    }

    private static func parseTableRow(in text: NSString, lineRange: NSRange) -> TableRowInfo? {
        let lineStart = lineRange.location
        let lineEndNoNL = trimmedLineEnd(in: text, lineRange: lineRange)
        var firstNonWS = lineStart
        while firstNonWS < lineEndNoNL && isUnicodeWhitespace(text.character(at: firstNonWS)) {
            firstNonWS += 1
        }
        var lastNonWS = lineEndNoNL
        while lastNonWS > firstNonWS && isUnicodeWhitespace(text.character(at: lastNonWS - 1)) {
            lastNonWS -= 1
        }
        guard lastNonWS - firstNonWS >= 3,
              text.character(at: firstNonWS) == 0x7C,
              text.character(at: lastNonWS - 1) == 0x7C
        else {
            return nil
        }

        var pipeOffsets: [Int] = []
        var escaped = false
        for i in firstNonWS..<lastNonWS {
            let ch = text.character(at: i)
            if escaped {
                escaped = false
                continue
            }
            if ch == 0x5C {
                escaped = true
                continue
            }
            if ch == 0x7C {
                pipeOffsets.append(i)
            }
        }
        guard pipeOffsets.count >= 2 else { return nil }

        var spans: [TableCellSpan] = []
        spans.reserveCapacity(pipeOffsets.count - 1)
        for i in 0..<(pipeOffsets.count - 1) {
            let leftPipe = pipeOffsets[i]
            let rightPipe = pipeOffsets[i + 1]
            var start = leftPipe + 1
            var end = rightPipe
            while start < end && MarkdownLineScanner.isSpaceOrTab(text.character(at: start)) {
                start += 1
            }
            while end > start && MarkdownLineScanner.isSpaceOrTab(text.character(at: end - 1)) {
                end -= 1
            }
            let innerRange: NSRange
            if start == end {
                let caretPos = (leftPipe + 1 < rightPipe && text.character(at: leftPipe + 1) == 0x20)
                    ? (leftPipe + 2)
                    : (leftPipe + 1)
                innerRange = NSRange(location: caretPos, length: 0)
            } else {
                innerRange = NSRange(location: start, length: end - start)
            }
            spans.append(TableCellSpan(inner: innerRange, outerEnd: rightPipe))
        }

        var asciiIndentEnd = lineStart
        while asciiIndentEnd < lineEndNoNL && MarkdownLineScanner.isSpaceOrTab(text.character(at: asciiIndentEnd)) {
            asciiIndentEnd += 1
        }
        let indent = asciiIndentEnd > lineStart
            ? text.substring(with: NSRange(location: lineStart, length: asciiIndentEnd - lineStart))
            : ""
        let delimiter = isDelimiterCells(in: text, cells: spans)
        return TableRowInfo(
            lineRange: lineRange,
            lineEndNoNL: lineEndNoNL,
            firstPipeUTF16: pipeOffsets[0],
            leadingIndent: indent,
            cells: spans,
            isDelimiter: delimiter
        )
    }

    private static func isDelimiterCells(in text: NSString, cells: [TableCellSpan]) -> Bool {
        guard !cells.isEmpty else { return false }
        for cell in cells {
            let len = cell.inner.length
            guard len > 0 else { return false }
            let start = cell.inner.location
            let last = start + len - 1
            var dashCount = 0
            for pos in start...last {
                let ch = text.character(at: pos)
                if ch == 0x2D { // '-'
                    dashCount += 1
                } else if ch == 0x3A { // ':'
                    if pos != start && pos != last {
                        return false
                    }
                } else {
                    return false
                }
            }
            if dashCount == 0 { return false }
        }
        return true
    }

    private static func listMarkerWidth(of line: String, defaultIndent: Int = 2) -> Int? {
        if isEditorThematicBreak(line) { return nil }
        let ns = line as NSString
        let len = ns.length
        var i = 0
        while i < len && MarkdownLineScanner.isSpaceOrTab(ns.character(at: i)) {
            i += 1
        }
        guard let marker = MarkdownLineScanner.matchListMarker(in: ns, at: i, end: len, allowTabAfterMarker: false) else {
            return nil
        }
        switch marker.kind {
        case .unordered:
            return max(2, defaultIndent)
        case .ordered(let digitsStart, let digitsEnd, _):
            return max(defaultIndent, (digitsEnd - digitsStart) + 2)
        }
    }

    private static func leadingIndentLength(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " || ch == "\t" { count += 1 } else { break }
        }
        return count
    }

    private static func lfLineRange(in text: NSString, for range: NSRange) -> NSRange {
        let total = text.length
        guard total > 0 else { return NSRange(location: 0, length: 0) }
        let safeStart = max(0, min(range.location, total))
        let safeEnd = max(safeStart, min(range.location + range.length, total))

        let lineStart: Int
        if safeStart == 0 {
            lineStart = 0
        } else {
            let nl = text.range(of: "\n", options: .backwards, range: NSRange(location: 0, length: safeStart))
            lineStart = (nl.location == NSNotFound) ? 0 : (nl.location + 1)
        }

        let probeEnd = (safeEnd > safeStart && text.character(at: safeEnd - 1) == 0x0A) ? (safeEnd - 1) : safeEnd
        let lineEnd: Int
        if probeEnd >= total {
            lineEnd = total
        } else {
            let nl = text.range(of: "\n", options: [], range: NSRange(location: probeEnd, length: total - probeEnd))
            lineEnd = (nl.location == NSNotFound) ? total : (nl.location + 1)
        }
        return NSRange(location: lineStart, length: max(0, lineEnd - lineStart))
    }

    private static func trimmedLineEnd(in text: NSString, lineRange: NSRange) -> Int {
        var end = lineRange.location + lineRange.length
        while end > lineRange.location {
            let ch = text.character(at: end - 1)
            if ch == 0x0A || ch == 0x0D { end -= 1 } else { break }
        }
        return end
    }

    private static func splitLinesPreservingEndings(_ block: String) -> [(content: String, ending: String)] {
        let ns = block as NSString
        var result: [(String, String)] = []
        var pos = 0
        while pos < ns.length {
            let nl = ns.range(of: "\n", options: [], range: NSRange(location: pos, length: ns.length - pos))
            let nextPos = (nl.location == NSNotFound) ? ns.length : (nl.location + 1)
            let lr = NSRange(location: pos, length: nextPos - pos)
            let endNoNL = trimmedLineEnd(in: ns, lineRange: lr)
            let content = ns.substring(with: NSRange(location: pos, length: endNoNL - pos))
            let ending = ns.substring(with: NSRange(location: endNoNL, length: nextPos - endNoNL))
            result.append((content, ending))
            pos = nextPos
        }
        if result.isEmpty {
            result.append(("", ""))
        }
        return result
    }
}
