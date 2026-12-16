import CMD4C
import Foundation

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
            let fmHash = fnv1aHash(kind: BlockKind.frontmatter.rawValue, html: fmHTML)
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

        let markdownNS = markdown as NSString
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

            var blocks: [RenderedBlock] = prefixBlocks
            blocks.reserveCapacity(prefixBlocks.count + cResult.block_count)

            for i in 0..<cResult.block_count {
                let b = cBlocks[i]
                let rawHTML: String
                if let htmlPtr = b.html, b.html_len > 0 {
                    let bytes = UnsafeBufferPointer(
                        start: UnsafeRawPointer(htmlPtr).assumingMemoryBound(to: UInt8.self),
                        count: b.html_len
                    )
                    rawHTML = String(decoding: bytes, as: UTF8.self)
                } else {
                    rawHTML = ""
                }
                let blockHasMarkmap = (b.flags & SUTTO_BLOCK_FLAG_HAS_MARKMAP.rawValue) != 0
                let blockLineStart = Int(b.line_start) + lineOffset
                let blockUTF16Start = Int(b.utf16_start) + utf16Offset
                let blockUTF16End = Int(b.utf16_end) + utf16Offset
                let html = blockHasMarkmap
                    ? attachMarkmapTrees(
                        inHTML: rawHTML,
                        sourceNS: markdownNS,
                        blockUTF16Start: blockUTF16Start,
                        blockUTF16End: blockUTF16End,
                        blockLineStart: blockLineStart
                    )
                    : rawHTML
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

    private static func fnv1aHash(kind: UInt32, html: String) -> UInt64 {
        var h: UInt64 = 14695981039346656037
        h ^= UInt64(kind)
        h &*= 1099511628211
        for byte in html.utf8 {
            h ^= UInt64(byte)
            h &*= 1099511628211
        }
        return h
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
                        let id = decodeBasicHTMLEntities(rawID)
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

    private static func decodeBasicHTMLEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static let markmapOpenMarker = "<div class=\"sutto-markmap-block\"><pre class=\"sutto-markmap-source\"><code class=\"language-markmap\">"
    private static let markmapCloseMarker = "</code></pre></div>"

    private static func attachMarkmapTrees(
        inHTML html: String,
        sourceNS: NSString,
        blockUTF16Start: Int,
        blockUTF16End: Int,
        blockLineStart: Int
    ) -> String {
        guard html.contains(markmapOpenMarker) else { return html }
        let fenceLocations = findMarkmapFenceBodyLocations(
            in: sourceNS,
            utf16Start: blockUTF16Start,
            utf16End: blockUTF16End,
            startLine: blockLineStart
        )

        var out = ""
        out.reserveCapacity(html.count + 256)
        var cursor = html.startIndex
        var fenceIdx = 0

        while let openRange = html.range(of: markmapOpenMarker, range: cursor..<html.endIndex),
              let closeRange = html.range(of: markmapCloseMarker, range: openRange.upperBound..<html.endIndex)
        {
            out.append(contentsOf: html[cursor..<openRange.lowerBound])
            let rawCode = String(html[openRange.upperBound..<closeRange.lowerBound])
            let decodedBody = decodeBasicHTMLEntities(rawCode)
            let loc = fenceIdx < fenceLocations.count
                ? fenceLocations[fenceIdx]
                : (lineStart: blockLineStart + 1, utf16Start: blockUTF16Start)
            fenceIdx += 1

            let doc = MarkmapParser.parse(
                decodedBody,
                fallbackTitle: "Mind Map",
                baseLineOffset: loc.lineStart,
                baseUTF16Offset: loc.utf16Start
            )
            if let json = MarkmapParser.encodeJSON(doc) {
                let escapedJSON = MarkdownExportHTML.escapeHTML(json)
                out.append("<div class=\"sutto-markmap-block\" data-markmap-tree=\"\(escapedJSON)\"><pre class=\"sutto-markmap-source\"><code class=\"language-markmap\">")
                out.append(rawCode)
                out.append(markmapCloseMarker)
            } else {
                out.append(contentsOf: html[openRange.lowerBound..<closeRange.upperBound])
            }
            cursor = closeRange.upperBound
        }
        out.append(contentsOf: html[cursor...])
        return out
    }

    private static func findMarkmapFenceBodyLocations(
        in text: NSString,
        utf16Start: Int,
        utf16End: Int,
        startLine: Int
    ) -> [(lineStart: Int, utf16Start: Int)] {
        let clampedStart = max(0, min(utf16Start, text.length))
        let clampedEnd = max(clampedStart, min(utf16End, text.length))
        guard clampedStart < clampedEnd else { return [] }

        var results: [(lineStart: Int, utf16Start: Int)] = []
        var pos = clampedStart
        var line = startLine
        var activeFence: (char: unichar, count: Int)? = nil

        while pos < clampedEnd {
            let nl = text.range(of: "\n", options: [], range: NSRange(location: pos, length: clampedEnd - pos))
            let nextPos = (nl.location == NSNotFound) ? clampedEnd : (nl.location + 1)
            var endNoNL = (nl.location == NSNotFound) ? clampedEnd : nl.location
            if endNoNL > pos && text.character(at: endNoNL - 1) == 0x0D {
                endNoNL -= 1
            }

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
            while i < end && (text.character(at: i) == 0x20 || text.character(at: i) == 0x09) {
                i += 1
            }
            if i < end && text.character(at: i) == 0x3E { // '>' blockquote prefix
                i += 1
                if i < end && text.character(at: i) == 0x20 { i += 1 }
                continue
            }
            if allowListPrefix, i + 1 < end {
                let c = text.character(at: i)
                if (c == 0x2D || c == 0x2A || c == 0x2B) && (text.character(at: i + 1) == 0x20 || text.character(at: i + 1) == 0x09) {
                    i += 2
                    continue
                }
                if c >= 0x30 && c <= 0x39 {
                    var d = i
                    while d < end && text.character(at: d) >= 0x30 && text.character(at: d) <= 0x39 && (d - i) < 9 {
                        d += 1
                    }
                    if d > i && d + 1 < end {
                        let p = text.character(at: d)
                        let a = text.character(at: d + 1)
                        if (p == 0x2E || p == 0x29) && (a == 0x20 || a == 0x09) {
                            i = d + 2
                            continue
                        }
                    }
                }
            }
            break
        }
        return i
    }
}
