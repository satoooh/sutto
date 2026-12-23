import Foundation

/// Pure HTML generator for Sutto exports:
/// - Clean semantic HTML fragments for Copy as HTML (`⇧⌥⌘C`)
/// - Styled rich-text HTML documents for Copy as Rich Text (`⌥⌘C`) -> Slack / Google Docs / Mail / Notes
/// - Self-contained offline HTML documents for Quick Look (`SuttoQuickLook.appex`) and standalone Print / PDF export.
public enum MarkdownExportHTML {
    private static let taskRelRegex = try! NSRegularExpression(pattern: #" data-task-rel-utf16="\d+""#)
    private static let placeholderRegex = try! NSRegularExpression(
        pattern: #"<span class="sutto-image-placeholder" data-media-src="([^"]*)"><span class="sutto-image-badge">[^<]*</span><span class="sutto-image-alt">([^<]*)</span>(?:<span class="sutto-image-src">[^<]*</span>)?</span>"#
    )

    /// Produces clean semantic HTML suitable for Copy as HTML (`⇧⌥⌘C`):
    /// strips internal Sutto attributes (`data-task-rel-utf16`, table scroll wrappers) and
    /// restores semantic `<img src="..." alt="...">` tags for safe `http://`, `https://`, or relative paths.
    public static func buildCleanSemanticHTML(from rendered: RenderedDocument) -> String {
        rendered.blocks
            .map { cleanBlockHTML($0.html, restoreImageTags: true) }
            .joined(separator: "\n")
    }

    /// Builds an inline-styled HTML document suitable for `NSPasteboard.PasteboardType.html`
    /// and `NSAttributedString(html:)` conversion. Intentionally keeps images as non-fetching placeholders
    /// so AppKit's HTML importer never initiates synchronous network requests on the main thread.
    public static func buildRichTextHTML(from rendered: RenderedDocument) -> String {
        let body = rendered.blocks
            .map { cleanBlockHTML($0.html, restoreImageTags: false) }
            .joined(separator: "\n")
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
        body {
            font-family: -apple-system, BlinkMacSystemFont, "Hiragino Sans", "Yu Gothic", sans-serif;
            font-size: 14px;
            line-height: 1.65;
            color: #1d1d1f;
        }
        h1 { font-size: 24px; font-weight: 700; margin: 18px 0 8px 0; }
        h2 { font-size: 20px; font-weight: 600; margin: 16px 0 6px 0; }
        h3 { font-size: 16px; font-weight: 600; margin: 14px 0 6px 0; }
        h4, h5, h6 { font-size: 14px; font-weight: 600; margin: 12px 0 4px 0; }
        p { margin: 0 0 10px 0; }
        a { color: #0066cc; text-decoration: underline; }
        code {
            font-family: ui-monospace, SFMono-Regular, "SF Mono", Menlo, monospace;
            font-size: 12.5px;
            background: #f5f5f7;
            padding: 1px 4px;
            border-radius: 3px;
        }
        pre {
            background: #f5f5f7;
            border: 1px solid #e5e5ea;
            padding: 10px 12px;
            border-radius: 6px;
            overflow-x: auto;
        }
        pre code { background: transparent; padding: 0; }
        blockquote {
            margin: 8px 0;
            padding: 2px 0 2px 12px;
            border-left: 3px solid #c7c7cc;
            color: #555558;
        }
        table { border-collapse: collapse; width: 100%; margin: 10px 0; }
        th, td { border: 1px solid #d2d2d7; padding: 6px 10px; text-align: left; }
        th { background: #f5f5f7; font-weight: 600; }
        hr { border: none; border-top: 1px solid #d2d2d7; margin: 16px 0; }
        .sutto-alert {
            margin: 10px 0;
            padding: 10px 14px;
            border-left: 3px solid #0066cc;
            background: #f5f5f7;
            border-radius: 6px;
        }
        .sutto-alert-title { font-weight: 600; margin-bottom: 4px; }
        </style>
        </head>
        <body>
        \(body)
        </body>
        </html>
        """
    }

    /// Builds a self-contained offline HTML document with strict CSP, Apple macOS HIG Light/Dark styling,
    /// and `@media print` rules for Quick Look previews and standalone Print / PDF export.
    /// Optional `localImageDataURIs` maps raw `data-media-src` values to verified `data:image/...;base64,...` URIs.
    public static func buildStandaloneDocument(
        title: String,
        rendered: RenderedDocument,
        forceLightPaper: Bool = false,
        localImageDataURIs: [String: String] = [:]
    ) -> String {
        let escapedTitle = escapeHTML(title)
        let body = rendered.blocks.map { block -> String in
            var h = block.html
            if !localImageDataURIs.isEmpty && block.hasMedia {
                h = inlineAuthorizedImages(in: h, dataURIs: localImageDataURIs)
            }
            if forceLightPaper && block.kind == .frontmatter {
                h = h.replacingOccurrences(of: "<details class=\"sutto-frontmatter\"", with: "<details open class=\"sutto-frontmatter\"")
            }
            return "<div class=\"sutto-block\">\(h)</div>"
        }.joined(separator: "\n")

        let darkMediaCSS = forceLightPaper ? "" : """
        @media (prefers-color-scheme: dark) {
            :root {
                --bg: #1e1e1e;
                --surface: #28282a;
                --fg: #f5f5f7;
                --muted: #98989d;
                --border: rgba(255, 255, 255, 0.12);
                --code-bg: #262628;
                --quote-border: rgba(255, 255, 255, 0.24);
                --link: #409cff;
                --alert-note: #409cff;
                --alert-tip: #30d158;
                --alert-important: #ce73ff;
                --alert-warning: #ff9f0a;
                --alert-caution: #ff6158;
            }
        }
        """
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src 'none'; script-src 'none'; connect-src 'none'; form-action 'none'; base-uri 'none';">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>\(escapedTitle)</title>
        <style>
        :root {
            --bg: #ffffff;
            --surface: #f5f5f7;
            --fg: #1d1d1f;
            --muted: #6e6e73;
            --border: rgba(0, 0, 0, 0.10);
            --code-bg: #f5f5f7;
            --quote-border: rgba(0, 0, 0, 0.20);
            --link: #0066cc;
            --alert-note: #0066cc;
            --alert-tip: #167532;
            --alert-important: #8944ab;
            --alert-warning: #a24e00;
            --alert-caution: #cd0014;
        }
        \(darkMediaCSS)
        * { box-sizing: border-box; }
        html, body {
            margin: 0;
            padding: 0;
            background: var(--bg);
            color: var(--fg);
            font-family: -apple-system, BlinkMacSystemFont, "Hiragino Sans", "Hiragino Kaku Gothic ProN", "Yu Gothic", sans-serif;
            font-size: 15px;
            line-height: 1.733;
            -webkit-font-smoothing: antialiased;
        }
        main {
            max-width: 40em;
            margin: 0 auto;
            padding: 32px 32px 56px 32px;
            overflow-wrap: break-word;
        }
        .sutto-block { margin: 0 0 16px 0; }
        .sutto-block > :first-child { margin-top: 0; }
        .sutto-block > :last-child { margin-bottom: 0; }
        h1 { font-size: 1.733em; font-weight: 700; line-height: 1.24; letter-spacing: -0.022em; margin: 28px 0 12px 0; padding-bottom: 8px; border-bottom: 1px solid var(--border); }
        h2 { font-size: 1.467em; font-weight: 600; line-height: 1.28; letter-spacing: -0.016em; margin: 24px 0 8px 0; padding-bottom: 6px; border-bottom: 1px solid var(--border); }
        h3 { font-size: 1.133em; font-weight: 600; line-height: 1.32; }
        h4 { font-size: 1.000em; font-weight: 600; line-height: 1.36; }
        h5 { font-size: 0.867em; font-weight: 600; line-height: 1.40; }
        h6 { font-size: 0.800em; font-weight: 600; line-height: 1.40; color: var(--muted); }
        p { margin: 0; }
        a { color: var(--link); }
        code {
            font-family: ui-monospace, SFMono-Regular, "SF Mono", Menlo, monospace;
            font-size: 0.867em;
            background: var(--code-bg);
            border: 1px solid var(--border);
            padding: 2px 6px;
            border-radius: 4px;
        }
        pre {
            background: var(--code-bg);
            border: 1px solid var(--border);
            padding: 14px 16px;
            border-radius: 8px;
            overflow-x: auto;
            line-height: 1.54;
            margin: 0;
        }
        pre code { background: transparent; border: none; padding: 0; }
        blockquote {
            margin: 0;
            padding: 4px 0 4px 16px;
            border-left: 3px solid var(--quote-border);
            color: var(--muted);
        }
        ul, ol { margin: 0; padding-left: 24px; }
        li + li { margin-top: 4px; }
        li.task-list-item { list-style: none; margin-left: -24px; }
        .sutto-table-wrap { overflow-x: auto; border: 1px solid var(--border); border-radius: 8px; }
        table { border-collapse: collapse; width: 100%; font-size: 0.933em; font-variant-numeric: tabular-nums; }
        th, td { border-bottom: 1px solid var(--border); border-right: 1px solid var(--border); padding: 8px 12px; }
        th:last-child, td:last-child { border-right: none; }
        tbody tr:last-child td { border-bottom: none; }
        th { background: var(--surface); font-weight: 600; }
        hr { border: none; border-top: 1px solid var(--border); margin: 24px 0; }
        .sutto-export-img {
            display: block;
            max-width: 100%;
            height: auto;
            border-radius: 6px;
            border: 1px solid var(--border);
        }
        .sutto-image-placeholder {
            display: inline-flex;
            align-items: baseline;
            gap: 6px;
            padding: 4px 8px;
            border: 1px dashed var(--border);
            border-radius: 6px;
            background: var(--surface);
            font-size: 0.867em;
            color: var(--muted);
        }
        .sutto-alert {
            --alert-accent: var(--alert-note);
            padding: 12px 16px;
            border: 1px solid var(--border);
            border-left: 3px solid var(--alert-accent);
            background: var(--surface);
            border-radius: 8px;
        }
        .sutto-alert-title { font-weight: 600; font-size: 0.867em; margin-bottom: 4px; color: var(--alert-accent); }
        .sutto-alert-tip { --alert-accent: var(--alert-tip); }
        .sutto-alert-important { --alert-accent: var(--alert-important); }
        .sutto-alert-warning { --alert-accent: var(--alert-warning); }
        .sutto-alert-caution { --alert-accent: var(--alert-caution); }
        .sutto-frontmatter {
            margin: 0 0 18px 0;
            border: 1px solid var(--border);
            border-radius: 8px;
            background: var(--surface);
            font-size: 0.867em;
            line-height: 1.5;
        }
        .sutto-frontmatter-summary {
            display: flex;
            justify-content: space-between;
            padding: 8px 12px;
            font-weight: 500;
            list-style: none;
        }
        .sutto-frontmatter-count { color: var(--muted); }
        .sutto-frontmatter-grid {
            display: grid;
            grid-template-columns: minmax(90px, auto) 1fr;
            gap: 4px 16px;
            margin: 0;
            padding: 8px 12px 10px 12px;
            border-top: 1px solid var(--border);
        }
        .sutto-frontmatter-grid dt { color: var(--muted); font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
        .sutto-frontmatter-grid dd { margin: 0; }
        .sutto-footnote-ref { font-size: 0.78em; vertical-align: super; }
        .sutto-footnote-ref a { text-decoration: none; }
        .sutto-footnotes { margin-top: 28px; font-size: 0.867em; color: var(--muted); }
        .sutto-footnotes > ol { padding-left: 20px; }
        .sutto-footnote-item p { display: inline; margin: 0; }
        .sutto-footnote-backref { text-decoration: none; margin-left: 4px; color: var(--muted); }
        @media print {
            :root {
                --bg: #ffffff;
                --surface: #f5f5f7;
                --fg: #1d1d1f;
                --muted: #555558;
                --border: rgba(0, 0, 0, 0.14);
                --code-bg: #f5f5f7;
                --quote-border: rgba(0, 0, 0, 0.24);
                --link: #0055aa;
            }
            html, body { background: #ffffff !important; color: #1d1d1f !important; }
            main { max-width: none; padding: 0; }
            h1, h2, h3, h4, h5, h6 { break-after: avoid; page-break-after: avoid; }
            pre, blockquote, table, .sutto-alert, figure, .sutto-export-img { break-inside: avoid; page-break-inside: avoid; }
        }
        </style>
        </head>
        <body>
        <main>
        \(body)
        </main>
        </body>
        </html>
        """
    }

    private static func cleanBlockHTML(_ html: String, restoreImageTags: Bool) -> String {
        var out = html
        if out.contains("data-task-rel-utf16=") {
            out = taskRelRegex.stringByReplacingMatches(
                in: out,
                range: NSRange(location: 0, length: (out as NSString).length),
                withTemplate: ""
            )
        }
        if out.hasPrefix("<div class=\"sutto-table-wrap\">") && out.hasSuffix("</div>") {
            out = String(out.dropFirst("<div class=\"sutto-table-wrap\">".count).dropLast("</div>".count))
        }
        if restoreImageTags {
            out = replacingImagePlaceholders(in: out) { srcAttr, altAttr in
                let decodedSrc = unescapeHTML(srcAttr).trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = decodedSrc.lowercased()
                let isSafeSrc = lower.hasPrefix("https://")
                    || lower.hasPrefix("http://")
                    || (!lower.contains(":") && !decodedSrc.isEmpty)
                return isSafeSrc ? "<img src=\"\(srcAttr)\" alt=\"\(altAttr)\">" : nil
            }
        }
        return out
    }

    private static func inlineAuthorizedImages(in html: String, dataURIs: [String: String]) -> String {
        replacingImagePlaceholders(in: html) { srcAttr, altAttr in
            guard let dataURI = dataURIs[unescapeHTML(srcAttr)] else { return nil }
            return "<img class=\"sutto-export-img\" src=\"\(dataURI)\" alt=\"\(altAttr)\">"
        }
    }

    private static func replacingImagePlaceholders(
        in html: String,
        transform: (_ srcAttr: String, _ altAttr: String) -> String?
    ) -> String {
        guard html.contains("sutto-image-placeholder") else { return html }
        let ns = html as NSString
        let matches = placeholderRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return html }
        var result = html
        for m in matches.reversed() {
            let srcAttr = ns.substring(with: m.range(at: 1))
            let altAttr = ns.substring(with: m.range(at: 2))
            if let replacement = transform(srcAttr, altAttr), let swiftRange = Range(m.range, in: result) {
                result.replaceSubrange(swiftRange, with: replacement)
            }
        }
        return result
    }

    public static func unescapeHTML(_ value: String) -> String {
        guard value.contains("&") else { return value }
        return value
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    public static func escapeHTML(_ raw: String) -> String {
        let bytes = raw.utf8
        var escaped: [UInt8] = []
        escaped.reserveCapacity(bytes.count)
        for index in bytes.indices {
            let byte = bytes[index]
            let entity: String
            switch byte {
            case 0x26: entity = "&amp;"
            case 0x3C: entity = "&lt;"
            case 0x3E: entity = "&gt;"
            case 0x22: entity = "&quot;"
            case 0x27: entity = "&#39;"
            default:
                escaped.append(byte)
                continue
            }
            // Preserve the original Character-based treatment of punctuation
            // joined to a combining mark, prepend character or variation selector.
            if index.samePosition(in: raw) != nil && bytes.index(after: index).samePosition(in: raw) != nil {
                escaped.append(contentsOf: entity.utf8)
            } else {
                escaped.append(byte)
            }
        }
        return String(decoding: escaped, as: UTF8.self)
    }
}
