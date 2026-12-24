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
        func decodeText() throws -> String {
            try container.decode(String.self, forKey: .text)
        }
        switch kind {
        case .text: self = .text(try decodeText())
        case .strong: self = .strong(try decodeText())
        case .emphasis: self = .emphasis(try decodeText())
        case .code: self = .code(try decodeText())
        case .strikethrough: self = .strikethrough(try decodeText())
        case .link:
            self = .link(
                label: try container.decode(String.self, forKey: .label),
                url: try container.decode(String.self, forKey: .url)
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let kind: Kind
        let text: String
        switch self {
        case .link(let label, let url):
            try container.encode(Kind.link, forKey: .kind)
            try container.encode(label, forKey: .label)
            try container.encode(url, forKey: .url)
            return
        case .text(let s): (kind, text) = (.text, s)
        case .strong(let s): (kind, text) = (.strong, s)
        case .emphasis(let s): (kind, text) = (.emphasis, s)
        case .code(let s): (kind, text) = (.code, s)
        case .strikethrough(let s): (kind, text) = (.strikethrough, s)
        }
        try container.encode(kind, forKey: .kind)
        try container.encode(text, forKey: .text)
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
            let bounds = MarkdownLineScanner.nextLineBounds(in: ns, from: pos, limit: total)
            let endNoNL = bounds.endNoNL
            let nextPos = bounds.nextPos
            let absLine = bodyLineOffset + lineIdx
            let absUTF16 = bodyUTF16Offset + pos

            if let fence = MarkdownSyntaxHighlighter.parseFenceLine(in: ns, start: pos, end: endNoNL) {
                if activeFenceCount > 0 {
                    if fence.char == activeFenceChar && fence.count >= activeFenceCount && fence.isClosingOnly {
                        activeFenceChar = 0
                        activeFenceCount = 0
                    }
                } else {
                    flushPendingPara()
                    activeFenceChar = fence.char
                    activeFenceCount = fence.count
                }
            } else if activeFenceCount == 0 {
                let (indentCols, firstNonWSIdx) = measureLeadingIndent(in: ns, start: pos, end: endNoNL)

                if firstNonWSIdx >= endNoNL {
                    flushPendingPara()
                } else if let para = pendingPara,
                          indentCols <= 3,
                          let setextLevel = MarkdownLineScanner.matchSetextUnderline(in: ns, start: firstNonWSIdx, end: endNoNL)
                {
                    pendingPara = nil
                    appendHeading(level: setextLevel, rawTitle: para.text, line: para.line, utf16: para.utf16)
                } else if indentCols <= 3,
                          let atx = MarkdownLineScanner.matchATXHeading(in: ns, start: firstNonWSIdx, end: endNoNL)
                {
                    flushPendingPara()
                    appendHeading(level: atx.level, rawTitle: atx.title, line: absLine, utf16: absUTF16)
                } else if indentCols <= 3, MarkdownLineScanner.isThematicBreak(in: ns, start: firstNonWSIdx, end: endNoNL) {
                    flushPendingPara()
                } else if let listItem = matchListItem(in: ns, firstNonWS: firstNonWSIdx, end: endNoNL) {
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
                } else if indentCols <= 3, ns.character(at: firstNonWSIdx) == 0x3E {
                    flushPendingPara()
                    var q = firstNonWSIdx
                    while q < endNoNL && ns.character(at: q) == 0x3E {
                        q += 1
                        while q < endNoNL && MarkdownLineScanner.isSpaceOrTab(ns.character(at: q)) {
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
                } else {
                    flushPendingPara()
                    let trimmedLine = ns.substring(with: NSRange(location: pos, length: endNoNL - pos))
                        .trimmingCharacters(in: .whitespaces)
                    if !trimmedLine.isEmpty {
                        pendingPara = (text: trimmedLine, line: absLine, utf16: absUTF16)
                    }
                }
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
        let rootNode = finalizeNode(rootBuilder, slug: normalizeTitleForID(rootBuilder.title),
                                    depth: 0, parentId: "", siblingIndex: 0, nodeCount: &totalNodes)
        return MarkmapDocument(root: rootNode, options: options, nodeCount: totalNodes)
    }

    public static func encodeJSON(_ doc: MarkmapDocument) -> String? {
        let encoder = JSONEncoder()
        // The escaped tree is part of block HTML and therefore of DOM patch identity.
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(doc) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func finalizeNode(
        _ builder: NodeBuilder,
        slug: String,
        depth: Int,
        parentId: String,
        siblingIndex: Int,
        nodeCount: inout Int
    ) -> MarkmapNode {
        nodeCount += 1
        let id = "\(parentId)/\(slug)#\(siblingIndex)"

        var seenByTitle: [String: Int] = [:]
        var finalizedChildren: [MarkmapNode] = []
        finalizedChildren.reserveCapacity(builder.children.count)
        for child in builder.children {
            let childSlug = normalizeTitleForID(child.title)
            let occ = seenByTitle[childSlug, default: 0]
            seenByTitle[childSlug] = occ + 1
            finalizedChildren.append(
                finalizeNode(child, slug: childSlug, depth: depth + 1, parentId: id, siblingIndex: occ, nodeCount: &nodeCount)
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
        out.reserveCapacity(title.utf8.count)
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

    private static func matchListItem(
        in text: NSString,
        firstNonWS: Int,
        end: Int
    ) -> (content: String, checked: Bool?)? {
        guard let marker = MarkdownLineScanner.matchListMarker(in: text, at: firstNonWS, end: end, allowTabAfterMarker: true) else {
            return nil
        }
        var afterMarker = marker.afterMarker
        while afterMarker < end && MarkdownLineScanner.isSpaceOrTab(text.character(at: afterMarker)) {
            afterMarker += 1
        }

        var checked: Bool? = nil
        if let box = MarkdownLineScanner.matchTaskCheckbox(in: text, at: afterMarker, end: end, allowTabAfterBox: true) {
            checked = box.isChecked
            afterMarker = box.boxEnd
            while afterMarker < end && MarkdownLineScanner.isSpaceOrTab(text.character(at: afterMarker)) {
                afterMarker += 1
            }
        }

        let content = text.substring(with: NSRange(location: afterMarker, length: max(0, end - afterMarker)))
            .trimmingCharacters(in: .whitespaces)
        return (content, checked)
    }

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
                guard let (rawKey, rawVal) = splitYAMLKeyValue(trimmed) else { continue }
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
                guard let (rawKey, rawVal) = splitYAMLKeyValue(trimmed), !rawVal.isEmpty else { continue }
                applyOption(key: rawKey, value: rawVal, into: &nested)
            }
        }

        return MarkmapOptions(
            initialExpandLevel: nested.initialExpandLevel ?? flat.initialExpandLevel,
            maxWidth: nested.maxWidth ?? flat.maxWidth,
            layout: nested.layout ?? flat.layout
        )
    }

    private static func splitYAMLKeyValue(_ trimmed: String) -> (key: String, value: String)? {
        guard !trimmed.hasPrefix("- "), let colonIdx = trimmed.firstIndex(of: ":") else {
            return nil
        }
        let key = MarkdownLineScanner.unquoteYAML(String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespaces))
        let val = MarkdownLineScanner.unquoteYAML(String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces))
        return (key, val)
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

    private static func parseInline(_ raw: String) -> (title: String, tokens: [MarkmapInlineToken]) {
        // Only an escape, code span, link/image or delimiter can split a label.
        guard raw.utf8.contains(where: {
            switch $0 {
            case 0x5C, 0x60, 0x5B, 0x2A, 0x5F, 0x7E: return true
            default: return false
            }
        }) else { return (raw, raw.isEmpty ? [] : [.text(raw)]) }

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

            if ch == 0x5C, i + 1 < end {
                let next = ns.character(at: i + 1)
                if isASCIIPunctuation(next), let scalar = UnicodeScalar(next) {
                    textBuf.unicodeScalars.append(scalar)
                    i += 2
                    continue
                }
            }

            if ch == 0x60 {
                var tickCount = 0
                while i + tickCount < end && ns.character(at: i + tickCount) == 0x60 {
                    tickCount += 1
                }
                if let closeIdx = MarkdownLineScanner.findClosingBacktickRun(in: ns, from: i + tickCount, end: end, count: tickCount) {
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

            func emitDelimited(closeIdx: Int, delimLen: Int, makeToken: (String) -> MarkmapInlineToken) {
                flushText()
                let inner = unescapePlain(ns.substring(with: NSRange(location: i + delimLen, length: closeIdx - (i + delimLen))))
                if !inner.isEmpty {
                    appendToken(makeToken(inner), into: &tokens)
                }
                i = closeIdx + delimLen
            }

            if (ch == 0x2A || ch == 0x5F), i + 1 < end, ns.character(at: i + 1) == ch {
                let validBoundary = (ch == 0x2A) || isBoundaryBeforeUnderscore(in: ns, index: i)
                if validBoundary,
                   let closeIdx = findClosingDelimiter(char: ch, count: 2, in: ns, from: i + 2, end: end)
                {
                    emitDelimited(closeIdx: closeIdx, delimLen: 2, makeToken: MarkmapInlineToken.strong)
                    continue
                }
            }

            if ch == 0x7E, i + 1 < end, ns.character(at: i + 1) == 0x7E,
               let closeIdx = findClosingDelimiter(char: 0x7E, count: 2, in: ns, from: i + 2, end: end)
            {
                emitDelimited(closeIdx: closeIdx, delimLen: 2, makeToken: MarkmapInlineToken.strikethrough)
                continue
            }

            if ch == 0x2A || ch == 0x5F {
                let validBoundary = (ch == 0x2A) || isBoundaryBeforeUnderscore(in: ns, index: i)
                if validBoundary,
                   i + 1 < end,
                   ns.character(at: i + 1) != ch,
                   !MarkdownLineScanner.isSpaceOrTab(ns.character(at: i + 1)),
                   let closeIdx = findClosingDelimiter(char: ch, count: 1, in: ns, from: i + 1, end: end)
                {
                    emitDelimited(closeIdx: closeIdx, delimLen: 1, makeToken: MarkmapInlineToken.emphasis)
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

    private static func findClosingDelimiter(char: unichar, count: Int, in ns: NSString, from start: Int, end: Int) -> Int? {
        var i = start
        while i + count <= end {
            let c = ns.character(at: i)
            if c == 0x5C {
                i += 2
                continue
            }
            if c == char {
                if count == 2 {
                    if ns.character(at: i + 1) == char && i > start && !MarkdownLineScanner.isSpaceOrTab(ns.character(at: i - 1)) {
                        if char == 0x5F && !isBoundaryAfterUnderscore(in: ns, indexAfter: i + 2, end: end) {
                            i += 2
                            continue
                        }
                        return i
                    }
                } else {
                    if i + 1 < end && ns.character(at: i + 1) == char {
                        i += 2
                        continue
                    }
                    if i > start && !MarkdownLineScanner.isSpaceOrTab(ns.character(at: i - 1)) {
                        if char == 0x5F && !isBoundaryAfterUnderscore(in: ns, indexAfter: i + 1, end: end) {
                            i += 1
                            continue
                        }
                        return i
                    }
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
