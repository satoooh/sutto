import Foundation

public enum MarkmapInlineToken: Codable, Sendable, Equatable {
    case text(String)
    case strong(String)
    case emphasis(String)
    case code(String)
    case strikethrough(String)
    case link(label: String, url: String)

    private enum CodingKeys: String, CodingKey {
        case kind
        case text
        case label
        case url
    }

    private enum Kind: String, Codable {
        case text
        case strong
        case emphasis
        case code
        case strikethrough
        case link
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)
        switch kind {
        case .text:
            self = .text(try container.decode(String.self, forKey: .text))
        case .strong:
            self = .strong(try container.decode(String.self, forKey: .text))
        case .emphasis:
            self = .emphasis(try container.decode(String.self, forKey: .text))
        case .code:
            self = .code(try container.decode(String.self, forKey: .text))
        case .strikethrough:
            self = .strikethrough(try container.decode(String.self, forKey: .text))
        case .link:
            let label = try container.decode(String.self, forKey: .label)
            let url = try container.decode(String.self, forKey: .url)
            self = .link(label: label, url: url)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let s):
            try container.encode(Kind.text, forKey: .kind)
            try container.encode(s, forKey: .text)
        case .strong(let s):
            try container.encode(Kind.strong, forKey: .kind)
            try container.encode(s, forKey: .text)
        case .emphasis(let s):
            try container.encode(Kind.emphasis, forKey: .kind)
            try container.encode(s, forKey: .text)
        case .code(let s):
            try container.encode(Kind.code, forKey: .kind)
            try container.encode(s, forKey: .text)
        case .strikethrough(let s):
            try container.encode(Kind.strikethrough, forKey: .kind)
            try container.encode(s, forKey: .text)
        case .link(let label, let url):
            try container.encode(Kind.link, forKey: .kind)
            try container.encode(label, forKey: .label)
            try container.encode(url, forKey: .url)
        }
    }

    public var plainText: String {
        switch self {
        case .text(let s), .strong(let s), .emphasis(let s), .code(let s), .strikethrough(let s):
            return s
        case .link(let label, _):
            return label
        }
    }
}

public enum MarkmapLayout: String, Codable, Sendable, Equatable {
    case right
    case balanced
}

public struct MarkmapOptions: Codable, Sendable, Equatable {
    public var initialExpandLevel: Int?
    public var maxWidth: Int?
    public var layout: MarkmapLayout?

    public init(
        initialExpandLevel: Int? = nil,
        maxWidth: Int? = nil,
        layout: MarkmapLayout? = nil
    ) {
        self.initialExpandLevel = initialExpandLevel
        self.maxWidth = maxWidth
        self.layout = layout
    }
}

public struct MarkmapNode: Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let tokens: [MarkmapInlineToken]
    public let depth: Int
    public let lineStart: Int
    public let utf16Start: Int
    public let checked: Bool?
    public let children: [MarkmapNode]

    public init(
        id: String,
        title: String,
        tokens: [MarkmapInlineToken],
        depth: Int,
        lineStart: Int,
        utf16Start: Int,
        checked: Bool? = nil,
        children: [MarkmapNode] = []
    ) {
        self.id = id
        self.title = title
        self.tokens = tokens
        self.depth = depth
        self.lineStart = lineStart
        self.utf16Start = utf16Start
        self.checked = checked
        self.children = children
    }
}

public struct MarkmapDocument: Codable, Sendable, Equatable {
    public let root: MarkmapNode
    public let options: MarkmapOptions
    public let nodeCount: Int

    public init(root: MarkmapNode, options: MarkmapOptions, nodeCount: Int) {
        self.root = root
        self.options = options
        self.nodeCount = nodeCount
    }
}

public enum MarkmapParser {
    private final class NodeBuilder {
        let title: String
        let tokens: [MarkmapInlineToken]
        let lineStart: Int
        let utf16Start: Int
        let checked: Bool?
        var children: [NodeBuilder] = []

        init(
            title: String,
            tokens: [MarkmapInlineToken],
            lineStart: Int,
            utf16Start: Int,
            checked: Bool? = nil,
            children: [NodeBuilder] = []
        ) {
            self.title = title
            self.tokens = tokens
            self.lineStart = lineStart
            self.utf16Start = utf16Start
            self.checked = checked
            self.children = children
        }
    }

    public static func parse(
        _ markdown: String,
        fallbackTitle: String = "Mind Map",
        baseLineOffset: Int = 0,
        baseUTF16Offset: Int = 0
    ) -> MarkmapDocument {
        let frontmatter = FrontmatterParser.extract(from: markdown)
        let options = frontmatter.map { parseFrontmatterOptions(from: $0.rawYAML) } ?? MarkmapOptions()
        let bodyText = frontmatter?.bodyMarkdown ?? markdown
        let bodyLineOffset = baseLineOffset + (frontmatter?.bodyStartLine ?? 0)
        let bodyUTF16Offset = baseUTF16Offset + (frontmatter?.bodyStartUTF16 ?? 0)

        var topLevel: [NodeBuilder] = []
        var headingStack: [(level: Int, node: NodeBuilder)] = []
        var listStack: [(indent: Int, node: NodeBuilder)] = []
        var pendingPara: (text: String, line: Int, utf16: Int)? = nil

        var activeFenceChar: unichar = 0
        var activeFenceCount: Int = 0

        func attachToActiveHeading(_ node: NodeBuilder) {
            if let heading = headingStack.last?.node {
                heading.children.append(node)
            } else {
                topLevel.append(node)
            }
        }

        func flushPendingPara() {
            guard let para = pendingPara else { return }
            pendingPara = nil
            let trimmed = para.text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return }
            let parsed = parseInline(trimmed)
            guard !parsed.title.isEmpty else { return }
            listStack.removeAll()
            attachToActiveHeading(NodeBuilder(
                title: parsed.title,
                tokens: parsed.tokens,
                lineStart: para.line,
                utf16Start: para.utf16
            ))
        }

        func appendHeading(level: Int, rawTitle: String, line: Int, utf16: Int) {
            let trimmed = rawTitle.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return }
            let parsed = parseInline(trimmed)
            guard !parsed.title.isEmpty else { return }
            listStack.removeAll()
            while let last = headingStack.last, last.level >= level {
                headingStack.removeLast()
            }
            let node = NodeBuilder(
                title: parsed.title,
                tokens: parsed.tokens,
                lineStart: line,
                utf16Start: utf16
            )
            attachToActiveHeading(node)
            headingStack.append((level: level, node: node))
        }

        let ns = bodyText as NSString
        let total = ns.length
        var pos = 0
        var lineIdx = 0

        while pos < total {
            let nl = ns.range(of: "\n", options: [], range: NSRange(location: pos, length: total - pos))
            let nextPos = (nl.location == NSNotFound) ? total : (nl.location + 1)
            var endNoNL = (nl.location == NSNotFound) ? total : nl.location
            if endNoNL > pos && ns.character(at: endNoNL - 1) == 0x0D {
                endNoNL -= 1
            }

            let absLine = bodyLineOffset + lineIdx
            let absUTF16 = bodyUTF16Offset + pos

            if let fence = MarkdownSyntaxHighlighter.parseFenceLine(in: ns, start: pos, end: endNoNL) {
                if activeFenceCount > 0 {
                    if fence.char == activeFenceChar && fence.count >= activeFenceCount && fence.isClosingOnly {
                        activeFenceChar = 0
                        activeFenceCount = 0
                    }
                    lineIdx += 1
                    if nextPos <= pos { break }
                    pos = nextPos
                    continue
                } else {
                    flushPendingPara()
                    activeFenceChar = fence.char
                    activeFenceCount = fence.count
                    lineIdx += 1
                    if nextPos <= pos { break }
                    pos = nextPos
                    continue
                }
            }

            if activeFenceCount > 0 {
                lineIdx += 1
                if nextPos <= pos { break }
                pos = nextPos
                continue
            }

            let rawLine = ns.substring(with: NSRange(location: pos, length: endNoNL - pos))
            let (indentCols, firstNonWSIdx) = measureLeadingIndent(in: ns, start: pos, end: endNoNL)

            if firstNonWSIdx >= endNoNL {
                flushPendingPara()
                lineIdx += 1
                if nextPos <= pos { break }
                pos = nextPos
                continue
            }

            // Setext heading promotion when preceded by a single plain paragraph line
            if let para = pendingPara,
               indentCols <= 3,
               let setextLevel = matchSetextUnderline(in: ns, start: firstNonWSIdx, end: endNoNL)
            {
                pendingPara = nil
                appendHeading(level: setextLevel, rawTitle: para.text, line: para.line, utf16: para.utf16)
                lineIdx += 1
                if nextPos <= pos { break }
                pos = nextPos
                continue
            }

            // ATX heading (`#`..`######`)
            if indentCols <= 3,
               let atx = matchATXHeading(in: ns, start: firstNonWSIdx, end: endNoNL)
            {
                flushPendingPara()
                appendHeading(level: atx.level, rawTitle: atx.title, line: absLine, utf16: absUTF16)
                lineIdx += 1
                if nextPos <= pos { break }
                pos = nextPos
                continue
            }

            // Thematic break (`---`, `***`, `___`, `- - -`, `* * *`)
            if indentCols <= 3, isThematicBreak(in: ns, start: firstNonWSIdx, end: endNoNL) {
                flushPendingPara()
                lineIdx += 1
                if nextPos <= pos { break }
                pos = nextPos
                continue
            }

            // Unordered or ordered list item + optional GFM task checkbox
            if let listItem = matchListItem(in: ns, firstNonWS: firstNonWSIdx, end: endNoNL) {
                flushPendingPara()
                let parsed = parseInline(listItem.content)
                if !parsed.title.isEmpty || listItem.checked != nil {
                    let displayTitle = parsed.title.isEmpty ? " " : parsed.title
                    let node = NodeBuilder(
                        title: displayTitle,
                        tokens: parsed.tokens,
                        lineStart: absLine,
                        utf16Start: absUTF16,
                        checked: listItem.checked
                    )
                    while let last = listStack.last, last.indent >= indentCols {
                        listStack.removeLast()
                    }
                    if let parentList = listStack.last?.node {
                        parentList.children.append(node)
                    } else {
                        attachToActiveHeading(node)
                    }
                    listStack.append((indent: indentCols, node: node))
                }
                lineIdx += 1
                if nextPos <= pos { break }
                pos = nextPos
                continue
            }

            // Blockquote line: strip leading `> ` markers and emit directly as a leaf under the active heading
            if indentCols <= 3, ns.character(at: firstNonWSIdx) == 0x3E {
                flushPendingPara()
                var q = firstNonWSIdx
                while q < endNoNL && ns.character(at: q) == 0x3E {
                    q += 1
                    while q < endNoNL && (ns.character(at: q) == 0x20 || ns.character(at: q) == 0x09) {
                        q += 1
                    }
                }
                let quoteText = ns.substring(with: NSRange(location: q, length: max(0, endNoNL - q)))
                    .trimmingCharacters(in: .whitespaces)
                if !quoteText.isEmpty {
                    let parsed = parseInline(quoteText)
                    if !parsed.title.isEmpty {
                        listStack.removeAll()
                        attachToActiveHeading(NodeBuilder(
                            title: parsed.title,
                            tokens: parsed.tokens,
                            lineStart: absLine,
                            utf16Start: absUTF16
                        ))
                    }
                }
                lineIdx += 1
                if nextPos <= pos { break }
                pos = nextPos
                continue
            }

            // Plain non-empty line: flush any earlier pending line and buffer this one (for potential Setext underline)
            flushPendingPara()
            let trimmedLine = rawLine.trimmingCharacters(in: .whitespaces)
            if !trimmedLine.isEmpty {
                pendingPara = (text: trimmedLine, line: absLine, utf16: absUTF16)
            }

            lineIdx += 1
            if nextPos <= pos { break }
            pos = nextPos
        }

        flushPendingPara()

        let rootBuilder: NodeBuilder
        if topLevel.count == 1 {
            rootBuilder = topLevel[0]
        } else {
            let trimmedFallback = fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = trimmedFallback.isEmpty ? "Mind Map" : trimmedFallback
            rootBuilder = NodeBuilder(
                title: resolvedTitle,
                tokens: [.text(resolvedTitle)],
                lineStart: baseLineOffset,
                utf16Start: baseUTF16Offset,
                checked: nil,
                children: topLevel
            )
        }

        var totalNodes = 0
        let rootNode = finalizeNode(rootBuilder, depth: 0, parentId: "", siblingIndex: 0, nodeCount: &totalNodes)
        return MarkmapDocument(root: rootNode, options: options, nodeCount: totalNodes)
    }

    public static func encodeJSON(_ doc: MarkmapDocument) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(doc) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func finalizeNode(
        _ builder: NodeBuilder,
        depth: Int,
        parentId: String,
        siblingIndex: Int,
        nodeCount: inout Int
    ) -> MarkmapNode {
        nodeCount += 1
        let slug = normalizeTitleForID(builder.title)
        let id = "\(parentId)/\(slug)#\(siblingIndex)"

        var seenByTitle: [String: Int] = [:]
        var finalizedChildren: [MarkmapNode] = []
        finalizedChildren.reserveCapacity(builder.children.count)
        for child in builder.children {
            let childSlug = normalizeTitleForID(child.title)
            let occ = seenByTitle[childSlug, default: 0]
            seenByTitle[childSlug] = occ + 1
            finalizedChildren.append(
                finalizeNode(child, depth: depth + 1, parentId: id, siblingIndex: occ, nodeCount: &nodeCount)
            )
        }

        return MarkmapNode(
            id: id,
            title: builder.title,
            tokens: builder.tokens,
            depth: depth,
            lineStart: builder.lineStart,
            utf16Start: builder.utf16Start,
            checked: builder.checked,
            children: finalizedChildren
        )
    }

    private static func normalizeTitleForID(_ title: String) -> String {
        var out = ""
        out.reserveCapacity(title.count)
        var prevDash = false
        for scalar in title.lowercased().unicodeScalars {
            let v = scalar.value
            if (v >= 0x61 && v <= 0x7A) || (v >= 0x30 && v <= 0x39) || v == 0x5F || v >= 0x80 {
                out.unicodeScalars.append(scalar)
                prevDash = false
            } else if scalar == " " || scalar == "\t" || scalar == "-" || CharacterSet.punctuationCharacters.contains(scalar) {
                if !out.isEmpty && !prevDash {
                    out.append("-")
                    prevDash = true
                }
            }
        }
        while out.last == "-" {
            out.removeLast()
        }
        return out.isEmpty ? "node" : out
    }

    private static func measureLeadingIndent(in text: NSString, start: Int, end: Int) -> (cols: Int, firstNonWS: Int) {
        var cols = 0
        var i = start
        while i < end {
            let ch = text.character(at: i)
            if ch == 0x20 {
                cols += 1
            } else if ch == 0x09 {
                cols += 2
            } else {
                break
            }
            i += 1
        }
        return (cols, i)
    }

    private static func matchSetextUnderline(in text: NSString, start: Int, end: Int) -> Int? {
        guard start < end else { return nil }
        let ch = text.character(at: start)
        guard ch == 0x3D || ch == 0x2D else { return nil }
        var i = start
        var run = 0
        while i < end && text.character(at: i) == ch {
            i += 1
            run += 1
        }
        guard run >= 1 else { return nil }
        while i < end {
            let c = text.character(at: i)
            if c != 0x20 && c != 0x09 { return nil }
            i += 1
        }
        return ch == 0x3D ? 1 : 2
    }

    private static func matchATXHeading(in text: NSString, start: Int, end: Int) -> (level: Int, title: String)? {
        guard start < end, text.character(at: start) == 0x23 else { return nil }
        var h = start
        while h < end && text.character(at: h) == 0x23 && (h - start) < 7 {
            h += 1
        }
        let level = h - start
        guard level >= 1 && level <= 6 else { return nil }
        guard h == end || text.character(at: h) == 0x20 || text.character(at: h) == 0x09 else {
            return nil
        }
        var titleStart = h
        while titleStart < end && (text.character(at: titleStart) == 0x20 || text.character(at: titleStart) == 0x09) {
            titleStart += 1
        }
        var titleEnd = end
        while titleEnd > titleStart && (text.character(at: titleEnd - 1) == 0x20 || text.character(at: titleEnd - 1) == 0x09) {
            titleEnd -= 1
        }
        var hashTrim = titleEnd
        while hashTrim > titleStart && text.character(at: hashTrim - 1) == 0x23 {
            hashTrim -= 1
        }
        if hashTrim < titleEnd && (hashTrim == titleStart || text.character(at: hashTrim - 1) == 0x20 || text.character(at: hashTrim - 1) == 0x09) {
            titleEnd = hashTrim
            while titleEnd > titleStart && (text.character(at: titleEnd - 1) == 0x20 || text.character(at: titleEnd - 1) == 0x09) {
                titleEnd -= 1
            }
        }
        let title = text.substring(with: NSRange(location: titleStart, length: max(0, titleEnd - titleStart)))
        return (level, title)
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

    private static func matchListItem(
        in text: NSString,
        firstNonWS: Int,
        end: Int
    ) -> (content: String, checked: Bool?)? {
        guard firstNonWS < end else { return nil }
        let ch = text.character(at: firstNonWS)
        var afterMarker = -1

        if (ch == 0x2D || ch == 0x2A || ch == 0x2B),
           firstNonWS + 1 < end,
           (text.character(at: firstNonWS + 1) == 0x20 || text.character(at: firstNonWS + 1) == 0x09)
        {
            afterMarker = firstNonWS + 2
        } else if ch >= 0x30 && ch <= 0x39 {
            var d = firstNonWS
            while d < end && text.character(at: d) >= 0x30 && text.character(at: d) <= 0x39 && (d - firstNonWS) < 9 {
                d += 1
            }
            if d > firstNonWS && d + 1 < end {
                let punct = text.character(at: d)
                let after = text.character(at: d + 1)
                if (punct == 0x2E || punct == 0x29) && (after == 0x20 || after == 0x09) {
                    afterMarker = d + 2
                }
            }
        }

        guard afterMarker >= 0 else { return nil }
        while afterMarker < end && (text.character(at: afterMarker) == 0x20 || text.character(at: afterMarker) == 0x09) {
            afterMarker += 1
        }

        var checked: Bool? = nil
        if afterMarker + 3 <= end,
           text.character(at: afterMarker) == 0x5B,
           text.character(at: afterMarker + 2) == 0x5D
        {
            let mark = text.character(at: afterMarker + 1)
            let afterBox = afterMarker + 3
            if (mark == 0x20 || mark == 0x78 || mark == 0x58)
                && (afterBox == end || text.character(at: afterBox) == 0x20 || text.character(at: afterBox) == 0x09)
            {
                checked = (mark == 0x78 || mark == 0x58)
                afterMarker = afterBox
                while afterMarker < end && (text.character(at: afterMarker) == 0x20 || text.character(at: afterMarker) == 0x09) {
                    afterMarker += 1
                }
            }
        }

        let content = text.substring(with: NSRange(location: afterMarker, length: max(0, end - afterMarker)))
            .trimmingCharacters(in: .whitespaces)
        return (content, checked)
    }

    // MARK: - Frontmatter Options Parsing

    private static func parseFrontmatterOptions(from rawYAML: String) -> MarkmapOptions {
        var flat = MarkmapOptions()
        var nested = MarkmapOptions()
        var inMarkmapSection = false
        var inIgnoredSection = false

        for rawLine in rawYAML.components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            let trimmed = stripYAMLComment(from: line).trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            let isIndented = line.hasPrefix(" ") || line.hasPrefix("\t")
            if !isIndented {
                inMarkmapSection = false
                inIgnoredSection = false
                guard !trimmed.hasPrefix("- "), let colonIdx = trimmed.firstIndex(of: ":") else {
                    continue
                }
                let rawKey = unquoteYAML(String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespaces))
                let rawVal = unquoteYAML(String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces))
                if rawVal.isEmpty {
                    if rawKey.lowercased() == "markmap" {
                        inMarkmapSection = true
                    } else {
                        inIgnoredSection = true
                    }
                    continue
                }
                applyOption(key: rawKey, value: rawVal, into: &flat)
            } else if inMarkmapSection && !inIgnoredSection {
                guard !trimmed.hasPrefix("- "), let colonIdx = trimmed.firstIndex(of: ":") else {
                    continue
                }
                let rawKey = unquoteYAML(String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespaces))
                let rawVal = unquoteYAML(String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces))
                if !rawVal.isEmpty {
                    applyOption(key: rawKey, value: rawVal, into: &nested)
                }
            }
        }

        return MarkmapOptions(
            initialExpandLevel: nested.initialExpandLevel ?? flat.initialExpandLevel,
            maxWidth: nested.maxWidth ?? flat.maxWidth,
            layout: nested.layout ?? flat.layout
        )
    }

    private static func applyOption(key: String, value: String, into opts: inout MarkmapOptions) {
        switch key.lowercased() {
        case "initialexpandlevel", "initial_expand_level":
            if let v = Int(value), v >= -1 {
                opts.initialExpandLevel = v
            }
        case "maxwidth", "max_width":
            if let v = Int(value), v > 0 {
                opts.maxWidth = v
            }
        case "layout":
            if let layout = MarkmapLayout(rawValue: value.lowercased()) {
                opts.layout = layout
            }
        default:
            break
        }
    }

    private static func stripYAMLComment(from line: String) -> String {
        var inSingle = false
        var inDouble = false
        var prevSpace = true
        for idx in line.indices {
            let ch = line[idx]
            if ch == "'" && !inDouble {
                inSingle.toggle()
            } else if ch == "\"" && !inSingle {
                inDouble.toggle()
            } else if ch == "#" && !inSingle && !inDouble && prevSpace {
                return String(line[..<idx])
            }
            prevSpace = (ch == " " || ch == "\t")
        }
        return line
    }

    private static func unquoteYAML(_ s: String) -> String {
        guard s.count >= 2 else { return s }
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    // MARK: - Inline Markdown Parsing & URL Filtering

    private static func parseInline(_ raw: String) -> (title: String, tokens: [MarkmapInlineToken]) {
        let ns = raw as NSString
        let end = ns.length
        var tokens: [MarkmapInlineToken] = []
        var textBuf = ""

        func flushText() {
            if !textBuf.isEmpty {
                appendToken(.text(textBuf), into: &tokens)
                textBuf.removeAll(keepingCapacity: true)
            }
        }

        var i = 0
        while i < end {
            let ch = ns.character(at: i)

            // Backslash escape for ASCII punctuation
            if ch == 0x5C, i + 1 < end {
                let next = ns.character(at: i + 1)
                if isASCIIPunctuation(next), let scalar = UnicodeScalar(next) {
                    textBuf.unicodeScalars.append(scalar)
                    i += 2
                    continue
                }
            }

            // Inline code span
            if ch == 0x60 {
                var tickCount = 0
                while i + tickCount < end && ns.character(at: i + tickCount) == 0x60 {
                    tickCount += 1
                }
                if let closeIdx = findClosingBacktickRun(count: tickCount, in: ns, from: i + tickCount, end: end) {
                    flushText()
                    var code = ns.substring(with: NSRange(location: i + tickCount, length: closeIdx - (i + tickCount)))
                    if code.count >= 2 && code.hasPrefix(" ") && code.hasSuffix(" ") && code.contains(where: { $0 != " " }) {
                        code = String(code.dropFirst().dropLast())
                    }
                    appendToken(.code(code), into: &tokens)
                    i = closeIdx + tickCount
                    continue
                }
                textBuf.append(String(repeating: "`", count: tickCount))
                i += tickCount
                continue
            }

            // Image syntax `![alt](url)` -> preserve plain alt text without rendering unsafe external image
            if ch == 0x21, i + 1 < end, ns.character(at: i + 1) == 0x5B,
               let link = matchInlineLink(in: ns, openBracket: i + 1, end: end)
            {
                flushText()
                if !link.label.isEmpty {
                    appendToken(.text(link.label), into: &tokens)
                }
                i = link.afterCloseParen
                continue
            }

            // Link `[label](url)`
            if ch == 0x5B, let link = matchInlineLink(in: ns, openBracket: i, end: end) {
                flushText()
                let cleanLabel = unescapePlain(link.label)
                if isSafeLinkURL(link.url) {
                    appendToken(.link(label: cleanLabel, url: link.url), into: &tokens)
                } else {
                    appendToken(.text(cleanLabel), into: &tokens)
                }
                i = link.afterCloseParen
                continue
            }

            // Strong `**...**` or `__...__`
            if (ch == 0x2A || ch == 0x5F), i + 1 < end, ns.character(at: i + 1) == ch {
                let validBoundary = (ch == 0x2A) || isBoundaryBeforeUnderscore(in: ns, index: i)
                if validBoundary,
                   let closeIdx = findClosingDoubleDelimiter(char: ch, in: ns, from: i + 2, end: end)
                {
                    flushText()
                    let inner = unescapePlain(ns.substring(with: NSRange(location: i + 2, length: closeIdx - (i + 2))))
                    if !inner.isEmpty {
                        appendToken(.strong(inner), into: &tokens)
                    }
                    i = closeIdx + 2
                    continue
                }
            }

            // Strikethrough `~~...~~`
            if ch == 0x7E, i + 1 < end, ns.character(at: i + 1) == 0x7E,
               let closeIdx = findClosingDoubleDelimiter(char: 0x7E, in: ns, from: i + 2, end: end)
            {
                flushText()
                let inner = unescapePlain(ns.substring(with: NSRange(location: i + 2, length: closeIdx - (i + 2))))
                if !inner.isEmpty {
                    appendToken(.strikethrough(inner), into: &tokens)
                }
                i = closeIdx + 2
                continue
            }

            // Emphasis `*...*` or `_..._`
            if ch == 0x2A || ch == 0x5F {
                let validBoundary = (ch == 0x2A) || isBoundaryBeforeUnderscore(in: ns, index: i)
                if validBoundary,
                   i + 1 < end,
                   ns.character(at: i + 1) != ch,
                   !isSpaceOrTab(ns.character(at: i + 1)),
                   let closeIdx = findClosingSingleDelimiter(char: ch, in: ns, from: i + 1, end: end)
                {
                    flushText()
                    let inner = unescapePlain(ns.substring(with: NSRange(location: i + 1, length: closeIdx - (i + 1))))
                    if !inner.isEmpty {
                        appendToken(.emphasis(inner), into: &tokens)
                    }
                    i = closeIdx + 1
                    continue
                }
            }

            let range = ns.rangeOfComposedCharacterSequence(at: i)
            textBuf.append(ns.substring(with: range))
            i = range.location + range.length
        }

        flushText()
        let plainTitle = tokens.map(\.plainText).joined()
        return (plainTitle, tokens)
    }

    private static func appendToken(_ token: MarkmapInlineToken, into tokens: inout [MarkmapInlineToken]) {
        if case .text(let rhs) = token, case .text(let lhs)? = tokens.last {
            tokens[tokens.count - 1] = .text(lhs + rhs)
            return
        }
        tokens.append(token)
    }

    private static func isASCIIPunctuation(_ c: unichar) -> Bool {
        (c >= 0x21 && c <= 0x2F)
            || (c >= 0x3A && c <= 0x40)
            || (c >= 0x5B && c <= 0x60)
            || (c >= 0x7B && c <= 0x7E)
    }

    private static func isSpaceOrTab(_ c: unichar) -> Bool {
        c == 0x20 || c == 0x09
    }

    private static func isWordChar(_ c: unichar) -> Bool {
        (c >= 0x30 && c <= 0x39)
            || (c >= 0x41 && c <= 0x5A)
            || (c >= 0x61 && c <= 0x7A)
            || c >= 0x80
    }

    private static func isBoundaryBeforeUnderscore(in ns: NSString, index: Int) -> Bool {
        guard index > 0 else { return true }
        return !isWordChar(ns.character(at: index - 1))
    }

    private static func isBoundaryAfterUnderscore(in ns: NSString, indexAfter: Int, end: Int) -> Bool {
        guard indexAfter < end else { return true }
        return !isWordChar(ns.character(at: indexAfter))
    }

    private static func findClosingBacktickRun(count: Int, in ns: NSString, from start: Int, end: Int) -> Int? {
        var i = start
        while i < end {
            if ns.character(at: i) == 0x60 {
                var run = 0
                while i + run < end && ns.character(at: i + run) == 0x60 {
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

    private static func findClosingDoubleDelimiter(char: unichar, in ns: NSString, from start: Int, end: Int) -> Int? {
        var i = start
        while i + 1 < end {
            let c = ns.character(at: i)
            if c == 0x5C {
                i += 2
                continue
            }
            if c == char && ns.character(at: i + 1) == char && i > start && !isSpaceOrTab(ns.character(at: i - 1)) {
                if char == 0x5F && !isBoundaryAfterUnderscore(in: ns, indexAfter: i + 2, end: end) {
                    i += 2
                    continue
                }
                return i
            }
            i += 1
        }
        return nil
    }

    private static func findClosingSingleDelimiter(char: unichar, in ns: NSString, from start: Int, end: Int) -> Int? {
        var i = start
        while i < end {
            let c = ns.character(at: i)
            if c == 0x5C {
                i += 2
                continue
            }
            if c == char {
                if i + 1 < end && ns.character(at: i + 1) == char {
                    i += 2
                    continue
                }
                if i > start && !isSpaceOrTab(ns.character(at: i - 1)) {
                    if char == 0x5F && !isBoundaryAfterUnderscore(in: ns, indexAfter: i + 1, end: end) {
                        i += 1
                        continue
                    }
                    return i
                }
            }
            i += 1
        }
        return nil
    }

    private static func matchInlineLink(
        in ns: NSString,
        openBracket: Int,
        end: Int
    ) -> (label: String, url: String, afterCloseParen: Int)? {
        var j = openBracket + 1
        while j < end {
            let c = ns.character(at: j)
            if c == 0x5C {
                j += 2
                continue
            }
            if c == 0x5D {
                break
            }
            if c == 0x5B {
                return nil
            }
            j += 1
        }
        guard j + 1 < end, ns.character(at: j) == 0x5D, ns.character(at: j + 1) == 0x28 else {
            return nil
        }

        var k = j + 2
        var parenDepth = 0
        while k < end {
            let c = ns.character(at: k)
            if c == 0x5C {
                k += 2
                continue
            }
            if c == 0x28 {
                parenDepth += 1
            } else if c == 0x29 {
                if parenDepth == 0 {
                    let label = ns.substring(with: NSRange(location: openBracket + 1, length: j - (openBracket + 1)))
                    let rawDest = ns.substring(with: NSRange(location: j + 2, length: k - (j + 2)))
                    let cleanedURL = extractLinkURL(from: rawDest)
                    return (label, cleanedURL, k + 1)
                }
                parenDepth -= 1
            }
            k += 1
        }
        return nil
    }

    private static func extractLinkURL(from rawDest: String) -> String {
        let trimmed = rawDest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("<"), let closeAngle = trimmed.dropFirst().firstIndex(of: ">") {
            return String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeAngle])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let ws = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }) {
            return String(trimmed[..<ws])
        }
        return trimmed
    }

    public static func isSafeLinkURL(_ rawURL: String) -> Bool {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        for scalar in trimmed.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F {
                return false
            }
        }
        if trimmed.hasPrefix("#") {
            return trimmed.count > 1
        }

        var foundColon = false
        for ch in trimmed {
            if ch == ":" {
                foundColon = true
                break
            }
            if ch == "/" || ch == "?" || ch == "#" {
                break
            }
        }

        if foundColon {
            guard let comps = URLComponents(string: trimmed),
                  let scheme = comps.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = comps.host,
                  !host.isEmpty
            else {
                return false
            }
            return true
        }

        // Relative link without URI scheme: allow only relative `.md` / `.markdown` targets
        let pathOnly = trimmed
            .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?
            .split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let lowerPath = pathOnly.lowercased()
        guard !pathOnly.hasPrefix("/"),
              lowerPath.hasSuffix(".md") || lowerPath.hasSuffix(".markdown")
        else {
            return false
        }
        return lowerPath.count > (lowerPath.hasSuffix(".md") ? 3 : 9)
    }

    private static func unescapePlain(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        let ns = s as NSString
        var out = ""
        out.reserveCapacity(s.count)
        var i = 0
        while i < ns.length {
            let c = ns.character(at: i)
            if c == 0x5C, i + 1 < ns.length {
                let next = ns.character(at: i + 1)
                if isASCIIPunctuation(next), let scalar = UnicodeScalar(next) {
                    out.unicodeScalars.append(scalar)
                    i += 2
                    continue
                }
            }
            let r = ns.rangeOfComposedCharacterSequence(at: i)
            out.append(ns.substring(with: r))
            i = r.location + r.length
        }
        return out
    }
}
