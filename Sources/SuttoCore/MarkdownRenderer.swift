import CMD4C
import Foundation
import os

public enum BlockKind: UInt32, Sendable, Equatable, Codable {
    case paragraph = 0
    case heading = 1
    case code = 2
    case quote = 3
    case list = 4
    case table = 5
    case hr = 6
    case alert = 7
    case math = 8
    case other = 9
    case footnoteSection = 10
    case frontmatter = 11

    init(cKind: SuttoBlockKind) {
        self = BlockKind(rawValue: cKind.rawValue) ?? .other
    }
}

public struct RenderedBlock: Sendable, Equatable {
    public let kind: BlockKind
    public let srcByteStart: Int
    public let srcByteEnd: Int
    public let lineStart: Int
    public let lineEnd: Int
    public let utf16Start: Int
    public let utf16End: Int
    public let contentHash: UInt64
    public let hasMath: Bool
    public let hasMermaid: Bool
    public let hasAlert: Bool
    public let hasMedia: Bool
    public let hasMarkmap: Bool
    public let html: String

    public init(
        kind: BlockKind,
        srcByteStart: Int,
        srcByteEnd: Int,
        lineStart: Int,
        lineEnd: Int,
        utf16Start: Int,
        utf16End: Int,
        contentHash: UInt64,
        hasMath: Bool,
        hasMermaid: Bool,
        hasAlert: Bool,
        hasMedia: Bool = false,
        hasMarkmap: Bool = false,
        html: String
    ) {
        self.kind = kind
        self.srcByteStart = srcByteStart
        self.srcByteEnd = srcByteEnd
        self.lineStart = lineStart
        self.lineEnd = lineEnd
        self.utf16Start = utf16Start
        self.utf16End = utf16End
        self.contentHash = contentHash
        self.hasMath = hasMath
        self.hasMermaid = hasMermaid
        self.hasAlert = hasAlert
        self.hasMedia = hasMedia
        self.hasMarkmap = hasMarkmap
        self.html = html
    }
}

public struct RenderedDocument: Sendable, Equatable {
    public let blocks: [RenderedBlock]
    public let hasMath: Bool
    public let hasMermaid: Bool
    public let hasAlerts: Bool
    public let hasMarkmap: Bool
    public let didFail: Bool

    public init(
        blocks: [RenderedBlock],
        hasMath: Bool,
        hasMermaid: Bool,
        hasAlerts: Bool,
        hasMarkmap: Bool = false,
        didFail: Bool = false
    ) {
        self.blocks = blocks
        self.hasMath = hasMath
        self.hasMermaid = hasMermaid
        self.hasAlerts = hasAlerts
        self.hasMarkmap = hasMarkmap
        self.didFail = didFail
    }

    public static let empty = RenderedDocument(blocks: [], hasMath: false, hasMermaid: false, hasAlerts: false, hasMarkmap: false, didFail: false)
    public static let failed = RenderedDocument(blocks: [], hasMath: false, hasMermaid: false, hasAlerts: false, hasMarkmap: false, didFail: true)
}

public enum MarkdownRenderer {
    public static func render(_ markdown: String, settings: ExtensionSettings = .defaults) -> RenderedDocument {
        if markdown.isEmpty {
            return .empty
        }

        let frontmatter = FrontmatterParser.extract(from: markdown)
        let parseInput = frontmatter?.bodyMarkdown ?? markdown
        let byteOffset = frontmatter?.bodyStartByte ?? 0
        let utf16Offset = frontmatter?.bodyStartUTF16 ?? 0
        let lineOffset = frontmatter?.bodyStartLine ?? 0

        var prefixBlocks: [RenderedBlock] = []
        if let fm = frontmatter {
            let fmHTML = FrontmatterParser.renderHTML(for: fm)
            let fmHash = FNV1a.hash(
                fmHTML.utf8,
                seed: (FNV1a.offsetBasis ^ UInt64(BlockKind.frontmatter.rawValue)) &* FNV1a.prime
            )
            prefixBlocks.append(
                RenderedBlock(
                    kind: .frontmatter,
                    srcByteStart: 0,
                    srcByteEnd: fm.bodyStartByte,
                    lineStart: 0,
                    lineEnd: max(0, fm.bodyStartLine - 1),
                    utf16Start: 0,
                    utf16End: fm.bodyStartUTF16,
                    contentHash: fmHash,
                    hasMath: false,
                    hasMermaid: false,
                    hasAlert: false,
                    hasMedia: false,
                    html: fmHTML
                )
            )
        }

        if parseInput.isEmpty {
            return RenderedDocument(blocks: prefixBlocks, hasMath: false, hasMermaid: false, hasAlerts: false, didFail: false)
        }

        var flags: UInt32 = 0
        if settings.githubAlertsEnabled {
            flags |= SUTTO_OPT_GITHUB_ALERTS.rawValue
        }
        if settings.texMathEnabled {
            flags |= SUTTO_OPT_TEX_MATH.rawValue
        }
        if settings.mermaidEnabled {
            flags |= SUTTO_OPT_MERMAID.rawValue
        }
        if settings.markmapEnabled {
            flags |= SUTTO_OPT_MARKMAP.rawValue
        }

        var utf8 = parseInput
        return utf8.withUTF8 { buffer -> RenderedDocument in
            guard let base = buffer.baseAddress else {
                return RenderedDocument(blocks: prefixBlocks, hasMath: false, hasMermaid: false, hasAlerts: false, hasMarkmap: false, didFail: false)
            }
            let rawPtr = UnsafeRawPointer(base).assumingMemoryBound(to: CChar.self)
            var cResult = sutto_md4c_render(rawPtr, buffer.count, flags)
            defer { sutto_md4c_free(&cResult) }

            guard cResult.status == 0 else {
                return .failed
            }
            guard cResult.block_count > 0, let cBlocks = cResult.blocks else {
                return RenderedDocument(blocks: prefixBlocks, hasMath: false, hasMermaid: false, hasAlerts: false, hasMarkmap: false, didFail: false)
            }

            let mapHTML = (cResult.doc_flags & SUTTO_BLOCK_FLAG_HAS_MARKMAP.rawValue) == 0
                ? [] : renderMaps(in: UnsafeBufferPointer(start: cBlocks, count: cResult.block_count),
                                  source: markdown, utf16Offset: utf16Offset, lineOffset: lineOffset)
            var mapIndex = 0
            var blocks: [RenderedBlock] = prefixBlocks
            blocks.reserveCapacity(prefixBlocks.count + cResult.block_count)

            for i in 0..<cResult.block_count {
                let b = cBlocks[i]
                let blockHasMarkmap = (b.flags & SUTTO_BLOCK_FLAG_HAS_MARKMAP.rawValue) != 0
                let html: String
                if blockHasMarkmap {
                    html = mapHTML[mapIndex]
                    mapIndex += 1
                } else if b.html_backref != 0 {
                    html = blocks[blocks.count - Int(b.html_backref)].html
                } else {
                    html = rawHTML(b)
                }
                let blockLineStart = Int(b.line_start) + lineOffset
                let blockUTF16Start = Int(b.utf16_start) + utf16Offset
                let blockUTF16End = Int(b.utf16_end) + utf16Offset
                blocks.append(
                    RenderedBlock(
                        kind: BlockKind(cKind: b.kind),
                        srcByteStart: Int(b.src_byte_start) + byteOffset,
                        srcByteEnd: Int(b.src_byte_end) + byteOffset,
                        lineStart: blockLineStart,
                        lineEnd: Int(b.line_end) + lineOffset,
                        utf16Start: blockUTF16Start,
                        utf16End: blockUTF16End,
                        contentHash: b.content_hash,
                        hasMath: (b.flags & SUTTO_BLOCK_FLAG_HAS_MATH.rawValue) != 0,
                        hasMermaid: (b.flags & SUTTO_BLOCK_FLAG_HAS_MERMAID.rawValue) != 0,
                        hasAlert: (b.flags & SUTTO_BLOCK_FLAG_HAS_ALERT.rawValue) != 0,
                        hasMedia: (b.flags & SUTTO_BLOCK_FLAG_HAS_MEDIA.rawValue) != 0,
                        hasMarkmap: blockHasMarkmap,
                        html: html
                    )
                )
            }

            return RenderedDocument(
                blocks: blocks,
                hasMath: (cResult.doc_flags & SUTTO_BLOCK_FLAG_HAS_MATH.rawValue) != 0,
                hasMermaid: (cResult.doc_flags & SUTTO_BLOCK_FLAG_HAS_MERMAID.rawValue) != 0,
                hasAlerts: (cResult.doc_flags & SUTTO_BLOCK_FLAG_HAS_ALERT.rawValue) != 0,
                hasMarkmap: (cResult.doc_flags & SUTTO_BLOCK_FLAG_HAS_MARKMAP.rawValue) != 0,
                didFail: false
            )
        }
    }

    public struct RenderedHeadingTarget: Sendable, Equatable {
        public let id: String
        public let lineStart: Int
        public let utf16Start: Int
        public let blockIndex: Int

        public init(id: String, lineStart: Int, utf16Start: Int, blockIndex: Int) {
            self.id = id
            self.lineStart = lineStart
            self.utf16Start = utf16Start
            self.blockIndex = blockIndex
        }
    }

    /// Finds the rendered heading block whose `sutto_md4c.c`-emitted `id="..."` matches `fragment`.
    /// Uses the C renderer directly so links, entities, images, multi-line Setext headings,
    /// blockquoted/list headings, ASCII case folding, and `-1`/`-2` deduplication match 100%.
    public static func findHeadingTarget(
        matchingFragment rawFragment: String,
        in markdown: String,
        settings: ExtensionSettings = .defaults,
        decodePercentEncoding: Bool = false
    ) -> RenderedHeadingTarget? {
        let stripped = rawFragment.hasPrefix("#") ? String(rawFragment.dropFirst()) : rawFragment
        let normalized = (decodePercentEncoding ? (stripped.removingPercentEncoding ?? stripped) : stripped)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }

        let rendered = render(markdown, settings: settings)
        let targets = extractHeadingTargets(from: rendered.blocks)
        if let exact = targets.first(where: { $0.id == normalized }) {
            return exact
        }
        let asciiLower = asciiLowercased(normalized)
        return targets.first(where: { asciiLowercased($0.id) == asciiLower })
    }

    public static func extractHeadingTargets(from blocks: [RenderedBlock]) -> [RenderedHeadingTarget] {
        var result: [RenderedHeadingTarget] = []
        for (blockIndex, block) in blocks.enumerated() {
            let html = block.html
            var searchStart = html.startIndex
            while let lt = html.range(of: "<h", range: searchStart..<html.endIndex) {
                let digitIdx = lt.upperBound
                guard digitIdx < html.endIndex,
                      let levelChar = html[digitIdx].asciiValue,
                      levelChar >= 0x31 && levelChar <= 0x36
                else {
                    searchStart = lt.upperBound
                    continue
                }
                let afterDigit = html.index(after: digitIdx)
                guard afterDigit < html.endIndex,
                      html[afterDigit] == " " || html[afterDigit] == ">"
                else {
                    searchStart = afterDigit
                    continue
                }
                guard let tagEnd = html.range(of: ">", range: afterDigit..<html.endIndex) else {
                    break
                }
                let tagSlice = html[afterDigit..<tagEnd.lowerBound]
                if let idAttr = tagSlice.range(of: "id=\"") {
                    let idStart = idAttr.upperBound
                    if let idEnd = tagSlice[idStart...].firstIndex(of: "\"") {
                        let rawID = String(tagSlice[idStart..<idEnd])
                        let id = MarkdownExportHTML.unescapeHTML(rawID)
                        if !id.isEmpty {
                            result.append(RenderedHeadingTarget(
                                id: id,
                                lineStart: block.lineStart,
                                utf16Start: block.utf16Start,
                                blockIndex: blockIndex
                            ))
                        }
                    }
                }
                searchStart = tagEnd.upperBound
            }
        }
        return result
    }

    private static func asciiLowercased(_ s: String) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(s.utf8.count)
        for b in s.utf8 {
            if b >= 0x41 && b <= 0x5A {
                bytes.append(b + 32)
            } else {
                bytes.append(b)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func rawHTML(_ block: SuttoRenderedBlock) -> String {
        guard let html = block.html, block.html_len > 0 else { return "" }
        let bytes = UnsafeRawPointer(html).assumingMemoryBound(to: UInt8.self)
        return String(decoding: UnsafeBufferPointer(start: bytes, count: block.html_len), as: UTF8.self)
    }

    private struct MapInput: Sendable {
        let html: String
        let standalone: Bool
        let start: Int
        let end: Int
        let line: Int
    }

    private static func renderMaps(
        in blocks: UnsafeBufferPointer<SuttoRenderedBlock>, source: String, utf16Offset: Int, lineOffset: Int
    ) -> [String] {
        // Only immutable Swift values cross threads. The C arena and block
        // pointers remain confined to this call, and the two ranges stay ordered.
        let inputs = blocks.compactMap { block -> MapInput? in
            guard block.flags & SUTTO_BLOCK_FLAG_HAS_MARKMAP.rawValue != 0 else { return nil }
            return MapInput(html: rawHTML(block), standalone: block.kind == SUTTO_BLOCK_CODE,
                            start: Int(block.utf16_start) + utf16Offset, end: Int(block.utf16_end) + utf16Offset,
                            line: Int(block.line_start) + lineOffset)
        }
        @Sendable func render(_ range: Range<Int>) -> [String] {
            let ns = source as NSString
            return inputs[range].map {
                attachMarkmapTrees(inHTML: $0.html, standalone: $0.standalone, sourceNS: ns,
                                   blockUTF16Start: $0.start, blockUTF16End: $0.end, blockLineStart: $0.line)
            }
        }
        // Keep small renders and individual fence edits on the caller's thread.
        guard inputs.count >= 32 else { return render(inputs.indices) }
        let halves = OSAllocatedUnfairLock(initialState: [[String]](repeating: [], count: 2))
        DispatchQueue.concurrentPerform(iterations: 2) { part in
            let html = render((part * inputs.count / 2)..<((part + 1) * inputs.count / 2))
            halves.withLock { $0[part] = html }
        }
        return halves.withLock { $0[0] + $0[1] }
    }

    private static let markmapOpenMarker = "<div class=\"sutto-markmap-block\"><pre class=\"sutto-markmap-source\"><code class=\"language-markmap\">"
    private static let markmapCloseMarker = "</code></pre></div>"

    private typealias FenceLocation = (lineStart: Int, utf16Start: Int)

    // MD4C escapes exactly five ASCII characters in code bodies. Decode them
    // once, without interpreting a literal '&amp;lt;' as '<'. Preserve the
    // existing Foundation behavior for nonstandard or joined entity boundaries.
    private static func markmapSource(_ escaped: String) -> String {
        let bytes = escaped.utf8
        guard bytes.contains(0x26) else { return escaped }
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var i = bytes.startIndex
        while i < bytes.endIndex {
            guard bytes[i] == 0x26 else {
                output.append(bytes[i])
                i = bytes.index(after: i)
                continue
            }
            let rest = bytes[i...]
            let decoded: UInt8
            let length: Int
            if rest.starts(with: "&amp;".utf8) { (decoded, length) = (0x26, 5) }
            else if rest.starts(with: "&lt;".utf8) { (decoded, length) = (0x3C, 4) }
            else if rest.starts(with: "&gt;".utf8) { (decoded, length) = (0x3E, 4) }
            else if rest.starts(with: "&quot;".utf8) { (decoded, length) = (0x22, 6) }
            else if rest.starts(with: "&#39;".utf8) { (decoded, length) = (0x27, 5) }
            else { return MarkdownExportHTML.unescapeHTML(escaped) }
            let end = bytes.index(i, offsetBy: length)
            guard i.samePosition(in: escaped) != nil, end.samePosition(in: escaped) != nil else {
                return MarkdownExportHTML.unescapeHTML(escaped)
            }
            output.append(decoded)
            i = end
        }
        return String(decoding: output, as: UTF8.self)
    }

    private static func markmapHTML(rawCode: String, at location: FenceLocation) -> String? {
        let document = MarkmapParser.parse(
            markmapSource(rawCode),
            baseLineOffset: location.lineStart,
            baseUTF16Offset: location.utf16Start
        )
        guard let json = MarkmapParser.encodeJSON(document) else { return nil }
        let attribute = MarkdownExportHTML.escapeHTML(json)
        return "<div class=\"sutto-markmap-block\" data-markmap-tree=\"\(attribute)\"><pre class=\"sutto-markmap-source\"><code class=\"language-markmap\">\(rawCode)\(markmapCloseMarker)"
    }

    private static func attachMarkmapTrees(
        inHTML html: String,
        standalone: Bool,
        sourceNS: NSString,
        blockUTF16Start: Int,
        blockUTF16End: Int,
        blockLineStart: Int
    ) -> String {
        let locations = findMarkmapFenceBodyLocations(
            in: sourceNS,
            utf16Start: blockUTF16Start,
            utf16End: blockUTF16End,
            startLine: blockLineStart,
            firstOnly: standalone
        )
        let fallback = (lineStart: blockLineStart + 1, utf16Start: blockUTF16Start)

        // A top-level MD_BLOCK_CODE emits exactly one wrapper. Only containers
        // can have surrounding markup, more fences, or several sibling trees.
        if standalone, html.hasPrefix(markmapOpenMarker), html.hasSuffix(markmapCloseMarker) {
            let body = html.utf8.dropFirst(markmapOpenMarker.utf8.count).dropLast(markmapCloseMarker.utf8.count)
            return markmapHTML(rawCode: String(decoding: body, as: UTF8.self), at: locations.first ?? fallback) ?? html
        }

        var out = ""
        out.reserveCapacity(html.utf8.count + 256)
        var cursor = html.startIndex
        var index = 0
        while let open = html.range(of: markmapOpenMarker, range: cursor..<html.endIndex),
              let close = html.range(of: markmapCloseMarker, range: open.upperBound..<html.endIndex) {
            out.append(contentsOf: html[cursor..<open.lowerBound])
            let raw = String(html[open.upperBound..<close.lowerBound])
            let location = index < locations.count ? locations[index] : fallback
            if let rendered = markmapHTML(rawCode: raw, at: location) {
                out.append(rendered)
            } else {
                out.append(contentsOf: html[open.lowerBound..<close.upperBound])
            }
            cursor = close.upperBound
            index += 1
        }
        out.append(contentsOf: html[cursor...])
        return out
    }

    private static func findMarkmapFenceBodyLocations(
        in text: NSString,
        utf16Start: Int,
        utf16End: Int,
        startLine: Int,
        firstOnly: Bool
    ) -> [FenceLocation] {
        let clampedStart = max(0, min(utf16Start, text.length))
        let clampedEnd = max(clampedStart, min(utf16End, text.length))
        guard clampedStart < clampedEnd else { return [] }

        var results: [FenceLocation] = []
        var pos = clampedStart
        var line = startLine
        var activeFence: (char: unichar, count: Int)? = nil

        while pos < clampedEnd {
            let bounds = MarkdownLineScanner.nextLineBounds(in: text, from: pos, limit: clampedEnd)
            let endNoNL = bounds.endNoNL
            let nextPos = bounds.nextPos

            let scanStart = skipContainerLinePrefixes(in: text, start: pos, end: endNoNL, allowListPrefix: activeFence == nil)
            if let fence = MarkdownSyntaxHighlighter.parseFenceLine(in: text, start: scanStart, end: endNoNL) {
                if let active = activeFence {
                    if fence.char == active.char && fence.count >= active.count && fence.isClosingOnly {
                        activeFence = nil
                    }
                } else {
                    activeFence = (fence.char, fence.count)
                    if fence.infoLanguage == "markmap" {
                        results.append((lineStart: line + 1, utf16Start: nextPos))
                        if firstOnly { break }
                    }
                }
            }

            line += 1
            if nextPos <= pos { break }
            pos = nextPos
        }

        return results
    }

    private static func skipContainerLinePrefixes(
        in text: NSString,
        start: Int,
        end: Int,
        allowListPrefix: Bool
    ) -> Int {
        var i = start
        while i < end {
            while i < end && MarkdownLineScanner.isSpaceOrTab(text.character(at: i)) {
                i += 1
            }
            if i < end && text.character(at: i) == 0x3E {
                i += 1
                if i < end && text.character(at: i) == 0x20 { i += 1 }
                continue
            }
            if allowListPrefix,
               let marker = MarkdownLineScanner.matchListMarker(in: text, at: i, end: end, allowTabAfterMarker: true)
            {
                i = marker.afterMarker
                continue
            }
            break
        }
        return i
    }
}
