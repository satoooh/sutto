import Foundation

public struct FrontmatterField: Sendable, Equatable {
    public let key: String
    public let value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

public struct FrontmatterExtraction: Sendable, Equatable {
    public let fields: [FrontmatterField]
    public let rawYAML: String
    public let bodyStartByte: Int
    public let bodyStartUTF16: Int
    public let bodyStartLine: Int
    public let bodyMarkdown: String

    public init(
        fields: [FrontmatterField],
        rawYAML: String,
        bodyStartByte: Int,
        bodyStartUTF16: Int,
        bodyStartLine: Int,
        bodyMarkdown: String
    ) {
        self.fields = fields
        self.rawYAML = rawYAML
        self.bodyStartByte = bodyStartByte
        self.bodyStartUTF16 = bodyStartUTF16
        self.bodyStartLine = bodyStartLine
        self.bodyMarkdown = bodyMarkdown
    }
}

/// Strictly parses YAML frontmatter anchored at byte 0 (`---` ... `---` / `...`).
/// Requires at least one valid top-level YAML `key:` entry so horizontal rules and Setext headings
/// are never misclassified as frontmatter. Bounded to 64 KiB and 500 lines.
public enum FrontmatterParser {
    private static let maxFrontmatterBytes = 64 * 1024
    private static let maxFrontmatterLines = 500

    public static func extract(from markdown: String) -> FrontmatterExtraction? {
        let utf8 = markdown.utf8
        guard utf8.count >= 7 else { return nil }

        // Enforce maxFrontmatterBytes strictly across opening, content, and closing delimiter lines.
        let scanLimit = utf8.count <= maxFrontmatterBytes
            ? utf8.endIndex
            : utf8.index(utf8.startIndex, offsetBy: maxFrontmatterBytes)

        // Must begin strictly at byte 0 with `---` followed by optional spaces/tabs and newline
        var idx = utf8.startIndex
        guard utf8[idx] == 0x2D else { return nil }
        let i1 = utf8.index(after: idx)
        let i2 = utf8.index(after: i1)
        guard utf8[i1] == 0x2D && utf8[i2] == 0x2D else { return nil }
        idx = utf8.index(after: i2)
        while idx < scanLimit && (utf8[idx] == 0x20 || utf8[idx] == 0x09) {
            idx = utf8.index(after: idx)
        }
        if idx < scanLimit && utf8[idx] == 0x0D {
            idx = utf8.index(after: idx)
        }
        guard idx < scanLimit && utf8[idx] == 0x0A else { return nil }
        let contentStart = utf8.index(after: idx)

        // Scan line-by-line for closing `---` or `...` delimiter within strict bounds
        var cursor = contentStart
        var lineNumber = 1
        var closingLineStart: String.UTF8View.Index?
        var bodyStart: String.UTF8View.Index?

        while cursor < scanLimit {
            if lineNumber > maxFrontmatterLines {
                return nil
            }
            var lineEnd = cursor
            while lineEnd < scanLimit && utf8[lineEnd] != 0x0A {
                lineEnd = utf8.index(after: lineEnd)
            }
            let hitScanLimitMidLine = (lineEnd == scanLimit && scanLimit < utf8.endIndex)
            if hitScanLimitMidLine {
                return nil
            }
            var trimmedEnd = lineEnd
            if trimmedEnd > cursor {
                let prev = utf8.index(before: trimmedEnd)
                if utf8[prev] == 0x0D {
                    trimmedEnd = prev
                }
            }
            while trimmedEnd > cursor {
                let prev = utf8.index(before: trimmedEnd)
                if utf8[prev] == 0x20 || utf8[prev] == 0x09 {
                    trimmedEnd = prev
                } else {
                    break
                }
            }

            let lineLen = utf8.distance(from: cursor, to: trimmedEnd)
            if lineLen == 3 {
                let c0 = utf8[cursor]
                let c1 = utf8[utf8.index(after: cursor)]
                let c2 = utf8[utf8.index(cursor, offsetBy: 2)]
                if (c0 == 0x2D && c1 == 0x2D && c2 == 0x2D) || (c0 == 0x2E && c1 == 0x2E && c2 == 0x2E) {
                    let afterLine = (lineEnd < utf8.endIndex) ? utf8.index(after: lineEnd) : utf8.endIndex
                    if utf8.distance(from: utf8.startIndex, to: afterLine) > maxFrontmatterBytes {
                        return nil
                    }
                    closingLineStart = cursor
                    bodyStart = afterLine
                    lineNumber += 1
                    break
                }
            }

            if lineEnd == utf8.endIndex {
                break
            }
            cursor = utf8.index(after: lineEnd)
            lineNumber += 1
        }

        guard let closeStart = closingLineStart, let bodyIdx = bodyStart else {
            return nil
        }

        let rawYAML = String(markdown[contentStart..<closeStart])
        let fields = parseFields(from: rawYAML)
        guard !fields.isEmpty else {
            return nil
        }

        let prefix = String(markdown[..<bodyIdx])
        let body = String(markdown[bodyIdx...])
        return FrontmatterExtraction(
            fields: fields,
            rawYAML: rawYAML,
            bodyStartByte: prefix.utf8.count,
            bodyStartUTF16: prefix.utf16.count,
            bodyStartLine: lineNumber,
            bodyMarkdown: body
        )
    }

    private enum ActiveBlockMode {
        case none
        case listOrMap(key: String)
        case blockScalar(key: String)
    }

    private static func isBlockScalarIndicator(_ raw: String) -> Bool {
        guard let first = raw.first, first == "|" || first == ">" else { return false }
        let rest = raw.dropFirst()
        if rest.isEmpty { return true }
        for ch in rest {
            if ch != "-" && ch != "+" && !(ch >= "1" && ch <= "9") {
                return false
            }
        }
        return true
    }

    private static func parseFields(from yaml: String) -> [FrontmatterField] {
        let lines = yaml.components(separatedBy: "\n")
        var fields: [FrontmatterField] = []
        var mode: ActiveBlockMode = .none
        var activeValues: [String] = []
        var lastScalarFieldIndex: Int? = nil

        func flushActive() {
            switch mode {
            case .none:
                break
            case .listOrMap(let key):
                fields.append(FrontmatterField(key: key, value: activeValues.joined(separator: ", ")))
            case .blockScalar(let key):
                fields.append(FrontmatterField(key: key, value: activeValues.joined(separator: " ")))
            }
            mode = .none
            activeValues.removeAll()
        }

        for rawLine in lines {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let isIndented = line.hasPrefix(" ") || line.hasPrefix("\t")

            if trimmed.isEmpty {
                continue
            }
            if trimmed.hasPrefix("#") {
                if case .blockScalar = mode, isIndented {
                    activeValues.append(trimmed)
                }
                continue
            }

            switch mode {
            case .blockScalar:
                if isIndented {
                    activeValues.append(trimmed)
                    continue
                }
                flushActive()
            case .listOrMap:
                // Accept both indented (`  - tag`) and Hugo/Jekyll column-0 (`- tag`) sequence items
                if isIndented || trimmed.hasPrefix("- ") || trimmed == "-" {
                    if trimmed.hasPrefix("- ") {
                        let item = unquote(String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                        if !item.isEmpty {
                            activeValues.append(item)
                        }
                        continue
                    } else if trimmed == "-" {
                        continue
                    } else if isIndented {
                        activeValues.append(trimmed)
                        continue
                    }
                }
                flushActive()
            case .none:
                if isIndented, let scalarIdx = lastScalarFieldIndex {
                    let prev = fields[scalarIdx]
                    let joined = prev.value.isEmpty ? trimmed : "\(prev.value) \(trimmed)"
                    fields[scalarIdx] = FrontmatterField(key: prev.key, value: joined)
                    continue
                }
            }

            // Top-level YAML key must start at column 0, not begin a sequence (`- `), and contain `:`
            guard !isIndented,
                  !line.hasPrefix("- "),
                  line != "-",
                  let colonIdx = line.firstIndex(of: ":")
            else {
                // Non-YAML line at top level disqualifies document from frontmatter (protects Setext headings / prose!)
                return []
            }

            let rawKeySegment = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            let rawKey = unquote(rawKeySegment)
            guard isValidYAMLKey(rawKey) else {
                return []
            }

            let afterColon = line.index(after: colonIdx)
            if afterColon < line.endIndex && line[afterColon] != " " && line[afterColon] != "\t" {
                // `http://...` or `foo:bar` without space after colon is not a YAML mapping
                return []
            }

            let rawVal = String(line[afterColon...]).trimmingCharacters(in: .whitespaces)
            lastScalarFieldIndex = nil
            if rawVal.isEmpty {
                mode = .listOrMap(key: rawKey)
                activeValues = []
            } else if isBlockScalarIndicator(rawVal) {
                mode = .blockScalar(key: rawKey)
                activeValues = []
            } else {
                let formatted = formatValue(rawVal)
                fields.append(FrontmatterField(key: rawKey, value: formatted))
                lastScalarFieldIndex = fields.count - 1
            }
        }

        flushActive()
        return fields
    }

    private static func isValidYAMLKey(_ key: String) -> Bool {
        guard !key.isEmpty, key.count <= 64, !key.hasPrefix("- ") else { return false }
        for scalar in key.unicodeScalars {
            let v = scalar.value
            let ok = (v >= 0x41 && v <= 0x5A)
                || (v >= 0x61 && v <= 0x7A)
                || (v >= 0x30 && v <= 0x39)
                || v == 0x5F || v == 0x2D || v == 0x2E || v == 0x20 || v >= 0x80
            if !ok { return false }
        }
        return true
    }

    private static func formatValue(_ raw: String) -> String {
        if raw.hasPrefix("[") && raw.hasSuffix("]") {
            let inner = String(raw.dropFirst().dropLast())
            let parts = inner.split(separator: ",").map {
                unquote(String($0).trimmingCharacters(in: .whitespaces))
            }.filter { !$0.isEmpty }
            return parts.joined(separator: ", ")
        }
        return unquote(raw)
    }

    private static func unquote(_ s: String) -> String {
        if s.count >= 2 && ((s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'"))) {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    /// Renders a subtle, collapsible, HTML-escaped metadata disclosure block for Preview, Export, and Quick Look.
    public static func renderHTML(for extraction: FrontmatterExtraction) -> String {
        let titleField = extraction.fields.first { $0.key.lowercased() == "title" }
        let hasTitle = (titleField != nil && !(titleField?.value.isEmpty ?? true))
        let countLabel = extraction.fields.count == 1 ? "1 property" : "\(extraction.fields.count) properties"
        var html = "<details class=\"sutto-frontmatter\" data-fm-count=\"\(extraction.fields.count)\" data-fm-has-title=\"\(hasTitle ? "true" : "false")\"><summary class=\"sutto-frontmatter-summary\">"
        if let title = titleField, !title.value.isEmpty {
            html += "<span class=\"sutto-frontmatter-title\">\(escapeHTML(title.value))</span>"
            html += "<span class=\"sutto-frontmatter-count\">\(countLabel)</span>"
        } else {
            html += "<span class=\"sutto-frontmatter-title\">Frontmatter</span>"
            html += "<span class=\"sutto-frontmatter-count\">\(countLabel)</span>"
        }
        html += "</summary><dl class=\"sutto-frontmatter-grid\">"
        for field in extraction.fields {
            html += "<dt>\(escapeHTML(field.key))</dt><dd>\(escapeHTML(field.value))</dd>"
        }
        html += "</dl></details>"
        return html
    }

    private static func escapeHTML(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            switch ch {
            case "&": out.append("&amp;")
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            case "\"": out.append("&quot;")
            case "'": out.append("&#39;")
            default: out.append(ch)
            }
        }
        return out
    }
}
