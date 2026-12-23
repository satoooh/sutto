import Foundation

/// A single changed region in the last successfully rendered document.
/// Reparse only when the block types and surrounding separators rule out
/// changes to Markdown outside that region.
struct PreviewLocalEdit {
    private enum Scope { case inline, isolated, headings }

    private let first: Int
    private let last: Int
    private let scope: Scope
    private let replacement: NSRange
    private var utf16Delta: Int

    init?(delta: EditDelta, oldSlice: String, blocks: [RenderedBlock]) {
        let start = delta.utf16Location
        let end = start + delta.utf16Length
        guard let first = Self.blockIndex(at: start, in: blocks),
              start > blocks[first].utf16Start else { return nil }
        let block = blocks[first]
        let last = end <= block.utf16End ? first : first + 1
        guard last < blocks.count, end >= blocks[last].utf16Start, end <= blocks[last].utf16End else { return nil }

        switch block.kind {
        case .paragraph where blocks[last].kind == .paragraph:
            scope = first == last && block.lineStart == block.lineEnd
                && Self.isSafeInlineParagraphText(oldSlice) && Self.isSafeInlineParagraphText(delta.replacement)
                ? .inline : .isolated
        case .list where first == last && start >= block.utf16Start + 2:
            scope = .isolated
        case .code, .table:
            guard first == last else { return nil }
            scope = .isolated
        case .heading where first == last:
            scope = .headings
        default:
            return nil
        }
        self.first = first
        self.last = last
        let length = delta.replacement.utf16.count
        replacement = NSRange(location: start - block.utf16Start, length: length)
        utf16Delta = length - delta.utf16Length
    }

    mutating func coalesce(_ delta: EditDelta, oldSlice: String, blocks: [RenderedBlock]) -> Bool {
        let block = blocks[first]
        guard scope == .inline, delta.utf16Location > block.utf16Start,
              delta.utf16Location + delta.utf16Length <= block.utf16End + utf16Delta,
              Self.isSafeInlineParagraphText(oldSlice), Self.isSafeInlineParagraphText(delta.replacement)
        else { return false }
        utf16Delta += delta.replacement.utf16.count - delta.utf16Length
        return true
    }

    func render(
        in mirror: PreviewDocumentMirror, replacing old: [RenderedBlock], settings: ExtensionSettings
    ) -> (document: RenderedDocument, patch: BlockDiffPatch)? {
        if scope == .headings {
            return renderHeadings(in: mirror, replacing: old, settings: settings)
        }
        let start = old[first]
        let end = old[last].utf16End + utf16Delta
        let length = end - start.utf16Start
        guard length > 0,
              scope == .inline || isolated(in: mirror, block: start, end: end),
              let slice = mirror.substring(utf16Location: start.utf16Start, utf16Length: length),
              let firstByte = slice.utf8.first, firstByte != 0x20, firstByte != 0x09,
              !Self.containsLinkRefMarkerUTF8(slice)
        else { return nil }

        let local = MarkdownRenderer.render(slice, settings: settings)
        guard !local.didFail, let tail = local.blocks.last,
              local.blocks[0].srcByteStart == 0, local.blocks[0].utf16Start == 0,
              scope == .inline || tail.utf16End == length,
              matchesScope(local.blocks, slice: slice, old: start)
        else { return nil }

        var blocks: [RenderedBlock] = []
        blocks.reserveCapacity(old.count - (last - first + 1) + local.blocks.count)
        blocks.append(contentsOf: old[..<first])
        for block in local.blocks {
            guard let shifted = block.shifted(bytes: start.srcByteStart, units: start.utf16Start, lines: start.lineStart)
            else { return nil }
            blocks.append(shifted)
        }

        // Deleting between unpaired surrogates can join them into one scalar.
        // Measure the repaired slice, including any whitespace MD4C trims.
        let byteDelta = slice.utf8.count - (old[last].srcByteEnd - start.srcByteStart)
        let lineDelta = tail.lineEnd - (old[last].lineEnd - start.lineStart)
        let suffix = old[(last + 1)...]
        var movedMaps = false
        if utf16Delta == 0 && byteDelta == 0 && lineDelta == 0 {
            blocks.append(contentsOf: suffix)
        } else {
            for block in suffix {
                guard let shifted = block.shifted(bytes: byteDelta, units: utf16Delta, lines: lineDelta)
                else { return nil }
                if block.hasMarkmap && (utf16Delta != 0 || lineDelta != 0) { movedMaps = true }
                blocks.append(shifted)
            }
        }

        let patch: BlockDiffPatch
        if movedMaps || first != last || local.blocks.count != 1 {
            patch = BlockDiffer.diff(old: old, new: blocks)
        } else if BlockDiffer.sameVisualContent(start, blocks[first]) {
            patch = BlockDiffPatch(hunks: [])
        } else {
            patch = BlockDiffPatch(hunks: [
                BlockEditHunk(oldStart: first, deleteCount: 1, inserted: [BlockPatchItem(block: blocks[first])])
            ])
        }

        return (Self.document(with: blocks), patch)
    }

    private static func document(with blocks: [RenderedBlock]) -> RenderedDocument {
        var math = false, mermaid = false, alerts = false, markmap = false
        for block in blocks {
            math = math || block.hasMath
            mermaid = mermaid || block.hasMermaid
            alerts = alerts || block.hasAlert
            markmap = markmap || block.hasMarkmap
        }
        return RenderedDocument(blocks: blocks, hasMath: math, hasMermaid: mermaid,
                                hasAlerts: alerts, hasMarkmap: markmap)
    }

    // Slug assignment depends on every preceding heading, including generated
    // numeric suffixes. Reparse the ordered ATX headings through MD4C itself.
    // Setext headings, trimmed closing markers and headings inside containers
    // require their surrounding Markdown, so leave those documents to the full parser.
    private func renderHeadings(
        in mirror: PreviewDocumentMirror, replacing old: [RenderedBlock], settings: ExtensionSettings
    ) -> (document: RenderedDocument, patch: BlockDiffPatch)? {
        var source = ""
        var byteDelta = 0
        var count = 0
        for (index, block) in old.enumerated() {
            switch block.kind {
            case .heading:
                let start = block.utf16Start + (index > first ? utf16Delta : 0)
                let end = block.utf16End + (index >= first ? utf16Delta : 0)
                guard block.lineStart == block.lineEnd,
                      mirror.utf16Unit(at: start) == 0x23,
                      end == mirror.utf16Length || mirror.utf16Unit(at: end) == 10 || mirror.utf16Unit(at: end) == 13,
                      let line = mirror.substring(utf16Location: start, utf16Length: end - start)
                else { return nil }
                if index == first {
                    guard !line.utf8.contains(10), !line.utf8.contains(13), !Self.containsLinkRefMarkerUTF8(line)
                    else { return nil }
                    byteDelta = line.utf8.count - (block.srcByteEnd - block.srcByteStart)
                }
                source.append(line)
                source.append("\n\n")
                count += 1
            case .list, .quote, .alert, .footnoteSection, .other:
                if Self.hasNestedHeading(in: block.html) { return nil }
            default:
                continue
            }
        }

        let headings = MarkdownRenderer.render(source, settings: settings)
        guard !headings.didFail, headings.blocks.count == count else { return nil }
        var blocks: [RenderedBlock] = []
        blocks.reserveCapacity(old.count)
        var cursor = 0
        for (index, block) in old.enumerated() {
            let bytes = index > first ? byteDelta : 0
            let units = index > first ? utf16Delta : 0
            if block.kind == .heading {
                let heading = headings.blocks[cursor]
                cursor += 1
                guard heading.kind == .heading,
                      let positioned = heading.shifted(bytes: block.srcByteStart + bytes - heading.srcByteStart,
                                                       units: block.utf16Start + units - heading.utf16Start,
                                                       lines: block.lineStart - heading.lineStart)
                else { return nil }
                blocks.append(positioned)
            } else if bytes == 0 && units == 0 {
                blocks.append(block)
            } else {
                guard let moved = block.shifted(bytes: bytes, units: units, lines: 0) else { return nil }
                blocks.append(moved)
            }
        }
        return (Self.document(with: blocks), BlockDiffer.diff(old: old, new: blocks))
    }

    private func isolated(in mirror: PreviewDocumentMirror, block: RenderedBlock, end: Int) -> Bool {
        let start = block.utf16Start
        // A blank line on each side prevents lazy continuation and Setext/table lookahead.
        guard start == 0 || (mirror.utf16Unit(at: start - 2) == 10 && mirror.utf16Unit(at: start - 1) == 10)
        else { return false }
        if end == mirror.utf16Length { return true }
        guard mirror.utf16Unit(at: end) == 10 && mirror.utf16Unit(at: end + 1) == 10 else { return false }
        if block.kind == .list, let next = mirror.utf16Unit(at: end + 2) {
            // A following indented line or sibling marker can extend the list across the gap.
            return ![9, 10, 13, 32, 45].contains(next)
        }
        return true
    }

    private func matchesScope(_ blocks: [RenderedBlock], slice: String, old: RenderedBlock) -> Bool {
        switch old.kind {
        case .paragraph:
            return (scope != .inline || blocks.count == 1) && blocks.allSatisfy { $0.kind == .paragraph }
        case .table:
            return blocks.count == 1 && blocks[0].kind == .table
        case .list:
            // A heading inside a container participates in global slug numbering.
            // An open fence in a list can consume blank lines beyond the old span.
            return blocks.count == 1 && blocks[0].kind == .list
                && !Self.hasNestedHeading(in: old.html, checkCode: true)
                && !Self.hasNestedHeading(in: blocks[0].html, checkCode: true)
                && !slice.utf8.contains(13)
                && slice.utf8.split(separator: 10, omittingEmptySubsequences: false).allSatisfy {
                    $0.starts(with: [0x2D, 0x20]) && $0.count > 2
                }
        case .code:
            guard blocks.count == 1 && blocks[0].kind == .code else { return false }
            let ns = slice as NSString
            let firstLine = MarkdownLineScanner.nextLineBounds(in: ns, from: 0, limit: ns.length)
            let lastBreak = ns.range(of: "\n", options: .backwards).location
            guard lastBreak != NSNotFound, replacement.location >= firstLine.nextPos,
                  NSMaxRange(replacement) <= lastBreak,
                  let opener = MarkdownSyntaxHighlighter.parseFenceLine(in: ns, start: 0, end: firstLine.endNoNL),
                  let closer = MarkdownSyntaxHighlighter.parseFenceLine(in: ns, start: lastBreak + 1, end: ns.length)
            else { return false }
            return closer.isClosingOnly && opener.char == closer.char && closer.count >= opener.count
        default:
            return false
        }
    }

    // MD4C escapes user-provided '<' and emits its own tags in lowercase ASCII.
    // No Unicode collation or substring construction is needed on this path.
    private static func hasNestedHeading(in html: String, checkCode: Bool = false) -> Bool {
        var text = html
        return text.withUTF8 { bytes in
            for i in bytes.indices where bytes[i] == 0x3C {
                let tag = bytes[(i + 1)...]
                if tag.first == 0x68 || (checkCode && tag.starts(with: "pre".utf8)) { return true }
            }
            return false
        }
    }

    private static func blockIndex(at offset: Int, in blocks: [RenderedBlock]) -> Int? {
        var lo = 0, hi = blocks.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if offset < blocks[mid].utf16Start {
                hi = mid
            } else if offset > blocks[mid].utf16End {
                lo = mid + 1
            } else {
                return mid
            }
        }
        return nil
    }

    static func containsLinkRefMarkerUTF8(_ text: String) -> Bool {
        var prev: UInt8 = 0
        for byte in text.utf8 {
            if (prev == 0x5D && byte == 0x3A) || (prev == 0x5B && byte == 0x5E) { // "]:" or "[^"
                return true
            }
            prev = byte
        }
        return false
    }

    private static func isSafeInlineParagraphText(_ s: String) -> Bool {
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x0A, 0x0D, // \n, \r
                 0x5B, 0x5D, // [, ] (links / reference definitions)
                 0x3A,       // : (reference definitions / autolinks)
                 0x60, 0x7E, // `, ~ (code fences / strikethrough)
                 0x24,       // $ (TeX math)
                 0x3C, 0x3E, // <, > (HTML / blockquotes / autolinks)
                 0x7C,       // | (tables)
                 0x5C:       // \ (escapes / hard breaks)
                return false
            default:
                continue
            }
        }
        return true
    }
}

private extension RenderedBlock {
    // Only scan attributes generated by MarkdownRenderer. A quote inside a JSON
    // string always has a preceding backslash, so a comma followed immediately by
    // &quot; can only introduce an object key (never quoted text in a title).
    private static let treeAttribute = Data("<div class=\"sutto-markmap-block\" data-markmap-tree=\"".utf8)
    private static let utf16Key = Data(",&quot;utf16Start&quot;:".utf8)
    private static let lineKey = Data(",&quot;lineStart&quot;:".utf8)

    private func shiftingMarkmapHTML(_ html: String, key: Data, by delta: Int) -> String? {
        let source = Data(html.utf8)
        var result = Data()
        result.reserveCapacity(source.count)
        var cursor = 0
        var copied = 0
        while let attribute = source.range(of: Self.treeAttribute, in: cursor..<source.endIndex) {
            cursor = attribute.upperBound
            guard let end = source[cursor...].firstIndex(of: 0x22),
                  end > cursor, source[end - 1] == 0x7D else { return nil }
            let before = copied
            while let field = source.range(of: key, in: cursor..<end) {
                let start = field.upperBound
                cursor = start
                while cursor < end && (48...57).contains(source[cursor]) { cursor += 1 }
                guard let offset = Int(String(decoding: source[start..<cursor], as: UTF8.self)),
                      offset + delta >= 0 else { return nil }
                result.append(source[copied..<start])
                result.append(contentsOf: String(offset + delta).utf8)
                copied = cursor
            }
            guard copied > before else { return nil }
            cursor = end + 1
        }
        guard copied > 0 else { return nil }
        result.append(source[copied...])
        return String(decoding: result, as: UTF8.self)
    }

    func shifted(bytes: Int, units: Int, lines: Int) -> RenderedBlock? {
        var html = self.html
        if hasMarkmap && units != 0 {
            guard let moved = shiftingMarkmapHTML(html, key: Self.utf16Key, by: units) else { return nil }
            html = moved
        }
        if hasMarkmap && lines != 0 {
            guard let moved = shiftingMarkmapHTML(html, key: Self.lineKey, by: lines) else { return nil }
            html = moved
        }
        return RenderedBlock(
            kind: kind,
            srcByteStart: srcByteStart + bytes,
            srcByteEnd: srcByteEnd + bytes,
            lineStart: lineStart + lines,
            lineEnd: lineEnd + lines,
            utf16Start: utf16Start + units,
            utf16End: utf16End + units,
            contentHash: contentHash,
            hasMath: hasMath,
            hasMermaid: hasMermaid,
            hasAlert: hasAlert,
            hasMedia: hasMedia,
            hasMarkmap: hasMarkmap,
            html: html
        )
    }
}
