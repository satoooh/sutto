import Foundation
import SuttoCore

public enum PreviewShellHTML {
    private static func jsonStringLiteral(_ value: String, fallback: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [value]),
           let arr = String(data: data, encoding: .utf8),
           arr.count >= 2
        {
            return String(arr.dropFirst().dropLast())
        }
        return fallback
    }

    public static func makeShell(
        nonce: String,
        isDark: Bool,
        zoomScale: Double,
        accentHex: String = "#007aff",
        headerInsetPx: Int = 64,
        languageCode: String = "ja",
        copyCodeLabel: String = "Copy code",
        copyHeadingLabel: String = "Copy heading link",
        allowRemoteMediaLabel: String = "Load remote media",
        emptyTaskLabel: String = "Task item",
        footnoteBackrefLabel: String = "Back to reference",
        frontmatterTitleLabel: String = "Frontmatter",
        frontmatterOnePropLabel: String = "1 property",
        frontmatterManyPropsTemplate: String = "%d properties",
        markmapFitLabel: String = "Fit to view",
        markmapZoomInLabel: String = "Zoom in",
        markmapZoomOutLabel: String = "Zoom out",
        markmapExpandAllLabel: String = "Expand all",
        markmapCollapseAllLabel: String = "Collapse all",
        markmapToggleLayoutLabel: String = "Switch layout",
        allowLocalMedia: Bool = true,
        allowRemoteMedia: Bool = false
    ) -> String {
        let csp = PreviewSecurityPolicy.contentSecurityPolicy(
            nonce: nonce,
            allowLocalMedia: allowLocalMedia,
            allowRemoteMedia: allowRemoteMedia
        )
        let theme = isDark ? "dark" : "light"
        let safeAccent = accentHex.range(of: #"^#[0-9a-fA-F]{6}$"#, options: .regularExpression) != nil
            ? accentHex
            : (isDark ? "#0a84ff" : "#007aff")
        let safeHeaderInset = max(40, headerInsetPx)
        let safeLang = languageCode.lowercased().hasPrefix("ja") ? "ja" : "en"
        let encodedCopyLabel = jsonStringLiteral(copyCodeLabel, fallback: "\"Copy code\"")
        let encodedCopyHeadingLabel = jsonStringLiteral(copyHeadingLabel, fallback: "\"Copy heading link\"")
        let encodedAllowRemoteLabel = jsonStringLiteral(allowRemoteMediaLabel, fallback: "\"Load remote media\"")
        let encodedEmptyTaskLabel = jsonStringLiteral(emptyTaskLabel, fallback: "\"Task item\"")
        let encodedFootnoteBackrefLabel = jsonStringLiteral(footnoteBackrefLabel, fallback: "\"Back to reference\"")
        let encodedFrontmatterTitle = jsonStringLiteral(frontmatterTitleLabel, fallback: "\"Frontmatter\"")
        let encodedFrontmatterOneProp = jsonStringLiteral(frontmatterOnePropLabel, fallback: "\"1 property\"")
        let encodedFrontmatterManyProps = jsonStringLiteral(frontmatterManyPropsTemplate, fallback: "\"%d properties\"")
        let encodedMarkmapFit = jsonStringLiteral(markmapFitLabel, fallback: "\"Fit to view\"")
        let encodedMarkmapZoomIn = jsonStringLiteral(markmapZoomInLabel, fallback: "\"Zoom in\"")
        let encodedMarkmapZoomOut = jsonStringLiteral(markmapZoomOutLabel, fallback: "\"Zoom out\"")
        let encodedMarkmapExpandAll = jsonStringLiteral(markmapExpandAllLabel, fallback: "\"Expand all\"")
        let encodedMarkmapCollapseAll = jsonStringLiteral(markmapCollapseAllLabel, fallback: "\"Collapse all\"")
        let encodedMarkmapToggleLayout = jsonStringLiteral(markmapToggleLayoutLabel, fallback: "\"Switch layout\"")
        return """
        <!DOCTYPE html>
        <html lang="\(safeLang)" data-theme="\(theme)">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(csp)">
        <meta name="referrer" content="no-referrer">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>Sutto Preview</title>
        <style>
        :root {
            --bg: #ffffff;
            --surface: #f5f5f7;
            --surface-hover: #ebebf0;
            --fg: #1d1d1f;
            --muted: #6e6e73;
            --border: rgba(0, 0, 0, 0.09);
            --border-strong: rgba(0, 0, 0, 0.16);
            --code-bg: #f5f5f7;
            --quote-border: rgba(0, 0, 0, 0.18);
            --accent: \(safeAccent);
            --link: #0066cc;
            --link-hover-bg: color-mix(in srgb, var(--accent) 10%, transparent);
            --checkbox-tick: #ffffff;
            --alert-note: #0066cc;
            --alert-tip: #167532;
            --alert-important: #8944ab;
            --alert-warning: #a24e00;
            --alert-caution: #cd0014;
            --tok-kw: #9b2393;
            --tok-str: #b02a2a;
            --tok-num: #1c44b8;
            --tok-com: #6e6e73;
            --tok-type: #0f6880;
            --tok-fn: #326d74;
            --tok-attr: #78492a;
            --tok-diff-add: #167532;
            --tok-diff-del: #cd0014;
            --mm-branch-0: #0a66d6;
            --mm-branch-1: #1d8f4e;
            --mm-branch-2: #8a4baf;
            --mm-branch-3: #d05816;
            --mm-branch-4: #0e8296;
            --mm-branch-5: #c9345a;
            --mm-branch-6: #6355c7;
            --mm-branch-7: #966a08;
            --mm-root-bg: #f5f5f7;
            --mm-root-border: rgba(0, 0, 0, 0.16);
            --mm-code-bg: #f0f0f3;
            --mm-hud-bg: rgba(255, 255, 255, 0.84);
            --mm-hud-border: rgba(0, 0, 0, 0.11);
            --header-inset: \(safeHeaderInset)px;
            --ease-out: cubic-bezier(0.23, 1, 0.32, 1);
            --ease-in-out: cubic-bezier(0.77, 0, 0.175, 1);
            --font-scale: \(String(format: "%.3f", zoomScale));
        }
        :root[data-theme="dark"] {
            --bg: #1e1e1e;
            --surface: #28282a;
            --surface-hover: #323236;
            --fg: #f5f5f7;
            --muted: #98989d;
            --border: rgba(255, 255, 255, 0.10);
            --border-strong: rgba(255, 255, 255, 0.18);
            --code-bg: #262628;
            --quote-border: rgba(255, 255, 255, 0.22);
            --link: #409cff;
            --link-hover-bg: color-mix(in srgb, var(--accent) 16%, transparent);
            --checkbox-tick: #ffffff;
            --alert-note: #409cff;
            --alert-tip: #30d158;
            --alert-important: #ce73ff;
            --alert-warning: #ff9f0a;
            --alert-caution: #ff6158;
            --tok-kw: #fc5fa3;
            --tok-str: #fc6a5d;
            --tok-num: #d0bf69;
            --tok-com: #8e8e93;
            --tok-type: #5dd8ff;
            --tok-fn: #67b7a4;
            --tok-attr: #fd8f3f;
            --tok-diff-add: #30d158;
            --tok-diff-del: #ff6158;
            --mm-branch-0: #409cff;
            --mm-branch-1: #32d74b;
            --mm-branch-2: #bf5af2;
            --mm-branch-3: #ff9f0a;
            --mm-branch-4: #64d2ff;
            --mm-branch-5: #ff375f;
            --mm-branch-6: #7d7aff;
            --mm-branch-7: #ffd60a;
            --mm-root-bg: #2a2a2d;
            --mm-root-border: rgba(255, 255, 255, 0.18);
            --mm-code-bg: #2e2e32;
            --mm-hud-bg: rgba(40, 40, 44, 0.82);
            --mm-hud-border: rgba(255, 255, 255, 0.14);
        }
        @media (prefers-contrast: more) {
            :root {
                --muted: #424247;
                --border: rgba(0, 0, 0, 0.26);
                --border-strong: rgba(0, 0, 0, 0.38);
                --quote-border: rgba(0, 0, 0, 0.42);
            }
            :root[data-theme="dark"] {
                --muted: #c7c7cc;
                --border: rgba(255, 255, 255, 0.28);
                --border-strong: rgba(255, 255, 255, 0.42);
                --quote-border: rgba(255, 255, 255, 0.46);
            }
        }
        * { box-sizing: border-box; }
        html, body {
            margin: 0;
            padding: 0;
            background: var(--bg);
            color: var(--fg);
            font-family: -apple-system, BlinkMacSystemFont, "Hiragino Sans", "Hiragino Kaku Gothic ProN", "Yu Gothic", sans-serif;
            font-size: calc(15px * var(--font-scale));
            line-height: 1.733;
            -webkit-font-smoothing: antialiased;
            text-rendering: optimizeLegibility;
            user-select: text;
            -webkit-user-select: text;
        }
        #sutto-root {
            max-width: calc(var(--column-max-width, 680px) * var(--font-scale, 1));
            margin: 0 auto;
            padding: var(--header-inset) 32px 96px 32px;
            text-align: left;
            overflow-wrap: break-word;
            word-break: normal;
        }
        /* YAML Frontmatter disclosure card */
        .sutto-frontmatter {
            margin: 0 0 20px 0;
            border: 1px solid var(--border);
            border-radius: 8px;
            background: var(--surface);
            font-size: 0.867em;
            line-height: 1.5;
        }
        .sutto-frontmatter-summary {
            display: flex;
            align-items: center;
            justify-content: space-between;
            gap: 12px;
            padding: 8px 12px;
            cursor: pointer;
            color: var(--fg);
            font-weight: 500;
            list-style: none;
            user-select: none;
            -webkit-user-select: none;
        }
        .sutto-frontmatter-summary::-webkit-details-marker { display: none; }
        .sutto-frontmatter-summary::before {
            content: "▸";
            font-size: 0.9em;
            color: var(--muted);
            margin-right: 4px;
            transition: transform 140ms var(--ease-out);
        }
        .sutto-frontmatter[open] > .sutto-frontmatter-summary::before {
            transform: rotate(90deg);
        }
        .sutto-frontmatter-title {
            flex: 1;
            min-width: 0;
            overflow: hidden;
            text-overflow: ellipsis;
            white-space: nowrap;
        }
        .sutto-frontmatter-count {
            font-size: 0.9em;
            color: var(--muted);
            font-variant-numeric: tabular-nums;
        }
        .sutto-frontmatter-grid {
            display: grid;
            grid-template-columns: minmax(90px, auto) 1fr;
            gap: 4px 16px;
            margin: 0;
            padding: 8px 12px 10px 12px;
            border-top: 1px solid var(--border);
        }
        .sutto-frontmatter-grid dt {
            color: var(--muted);
            font-weight: 500;
            font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
            font-size: 0.92em;
        }
        .sutto-frontmatter-grid dd {
            margin: 0;
            color: var(--fg);
            overflow-wrap: anywhere;
        }
        /* GFM Footnotes */
        .sutto-footnote-ref {
            font-size: 0.78em;
            line-height: 1;
            vertical-align: super;
            scroll-margin-top: var(--header-inset);
            transition: background-color 700ms var(--ease-out);
            border-radius: 3px;
        }
        .sutto-footnote-ref a {
            padding: 0 2px;
            text-decoration: none;
            font-variant-numeric: tabular-nums;
        }
        .sutto-footnotes {
            margin-top: 32px;
            font-size: 0.867em;
            color: var(--muted);
        }
        .sutto-footnotes > hr {
            margin: 0 0 16px 0;
        }
        .sutto-footnotes > ol {
            padding-left: 20px;
            margin: 0;
        }
        .sutto-footnote-item {
            margin: 6px 0;
            scroll-margin-top: var(--header-inset);
            border-radius: 4px;
            transition: background-color 700ms var(--ease-out);
        }
        .sutto-footnote-item p {
            display: inline;
            margin: 0;
        }
        .sutto-footnote-backref {
            text-decoration: none;
            margin-left: 4px;
            font-size: 0.95em;
            color: var(--muted);
        }
        .sutto-footnote-backref:hover {
            color: var(--link);
        }
        .sutto-block > :first-child { margin-top: 0; }
        .sutto-block > :last-child { margin-bottom: 0; }
        .sutto-block {
            margin: 0 0 16px 0;
        }
        h1, h2, h3, h4, h5, h6 {
            position: relative;
            font-weight: 600;
            font-feature-settings: "palt" 1;
            margin: 24px 0 8px 0;
            scroll-margin-top: var(--header-inset);
            transition: background-color 700ms var(--ease-out);
        }
        h3, h4, h5, h6 { border-radius: 6px; }
        .sutto-block:first-child h1,
        .sutto-block:first-child h2 { margin-top: 0; }
        /* Apple macOS HIG Typography Ramp (26 / 22 / 17 / 15 / 13 / 12 pt at 1x scale) */
        h1 { font-size: 1.733em; font-weight: 700; line-height: 1.24; letter-spacing: -0.022em; margin: 28px 0 12px 0; padding-bottom: 8px; border-bottom: 1px solid var(--border); }
        h2 { font-size: 1.467em; font-weight: 600; line-height: 1.28; letter-spacing: -0.016em; margin: 24px 0 8px 0; padding-bottom: 6px; border-bottom: 1px solid var(--border); }
        h3 { font-size: 1.133em; font-weight: 600; line-height: 1.32; letter-spacing: -0.012em; }
        h4 { font-size: 1.000em; font-weight: 600; line-height: 1.36; letter-spacing: -0.008em; }
        h5 { font-size: 0.867em; font-weight: 600; line-height: 1.40; }
        h6 { font-size: 0.800em; font-weight: 600; line-height: 1.40; color: var(--muted); }
        .sutto-anchor-flash {
            background-color: var(--link-hover-bg);
        }
        .sutto-heading-anchor {
            position: absolute;
            left: -28px;
            top: 0.12em;
            display: inline-flex;
            align-items: center;
            justify-content: center;
            width: 24px;
            height: 24px;
            padding: 0;
            border: none;
            border-radius: 6px;
            background: transparent;
            color: var(--muted);
            cursor: pointer;
            opacity: 0;
            transform: scale(0.95);
            transition: opacity 150ms var(--ease-out), transform 150ms var(--ease-out), background-color 140ms ease, color 140ms ease;
            user-select: none;
            -webkit-user-select: none;
        }
        a:focus-visible,
        .sutto-copy-btn:focus-visible,
        .sutto-heading-anchor:focus-visible {
            outline: 2px solid var(--accent);
            outline-offset: 2px;
        }
        @media (hover: hover) and (pointer: fine) {
            :is(h1, h2, h3, h4, h5, h6):hover > .sutto-heading-anchor {
                opacity: 0.85;
                transform: scale(1);
            }
            :is(h1, h2, h3, h4, h5, h6):hover > .sutto-heading-anchor:hover,
            .sutto-heading-anchor:hover {
                opacity: 1;
                background: var(--surface-hover);
                color: var(--fg);
            }
        }
        :is(h1, h2, h3, h4, h5, h6):hover > .sutto-heading-anchor:focus-visible,
        .sutto-heading-anchor:focus-visible {
            opacity: 1;
            transform: scale(1);
            color: var(--fg);
        }
        :is(h1, h2, h3, h4, h5, h6):hover > .sutto-heading-anchor:active,
        .sutto-heading-anchor:active {
            transform: scale(0.94);
            transition: transform 110ms var(--ease-out);
        }
        :is(h1, h2, h3, h4, h5, h6) > .sutto-heading-anchor[data-copied="true"],
        .sutto-heading-anchor[data-copied="true"] {
            opacity: 1;
            transform: scale(1);
            color: var(--alert-tip);
        }
        p { margin: 0; }
        a {
            color: var(--link);
            text-decoration: underline;
            text-decoration-color: color-mix(in srgb, currentColor 38%, transparent);
            text-underline-offset: 2.5px;
            text-decoration-thickness: 1px;
            border-radius: 3px;
            transition: color 140ms ease, text-decoration-color 140ms var(--ease-out), opacity 120ms ease;
        }
        .sutto-ext-icon {
            display: inline-block;
            width: 0.72em;
            height: 0.72em;
            margin-left: 0.16em;
            vertical-align: 0.04em;
            opacity: 0.52;
            transition: transform 150ms var(--ease-out), opacity 150ms ease;
        }
        @media (hover: hover) and (pointer: fine) {
            a:hover {
                text-decoration-color: currentColor;
            }
            a:hover .sutto-ext-icon {
                opacity: 0.95;
                transform: translate(1.2px, -1.2px);
            }
        }
        a:active {
            opacity: 0.72;
        }
        .sutto-disabled-link { color: var(--muted); text-decoration: underline dotted; }
        code {
            font-family: ui-monospace, SFMono-Regular, "SF Mono", Menlo, Monaco, monospace;
            font-size: 0.867em;
            background: var(--code-bg);
            border: 1px solid var(--border);
            padding: 2px 6px;
            border-radius: 4px;
        }
        .sutto-code-wrap {
            position: relative;
        }
        .sutto-code-wrap.has-lang pre {
            padding-top: 32px;
        }
        pre {
            position: relative;
            background: var(--code-bg);
            border: 1px solid var(--border);
            padding: 16px 44px 16px 16px;
            border-radius: 8px;
            overflow-x: auto;
            line-height: 1.54;
            margin: 0;
        }
        pre code {
            background: transparent;
            border: none;
            padding: 0;
            font-size: 0.867em;
        }
        .tok-kw { color: var(--tok-kw); font-weight: 500; }
        .tok-str { color: var(--tok-str); }
        .tok-num { color: var(--tok-num); }
        .tok-com { color: var(--tok-com); font-style: italic; }
        .tok-type { color: var(--tok-type); }
        .tok-fn { color: var(--tok-fn); }
        .tok-attr { color: var(--tok-attr); }
        .tok-diff-add { color: var(--tok-diff-add); }
        .tok-diff-del { color: var(--tok-diff-del); }
        .sutto-code-wrap[data-lang]::before {
            content: attr(data-lang);
            position: absolute;
            top: 8px;
            right: 12px;
            z-index: 1;
            max-width: 140px;
            overflow: hidden;
            text-overflow: ellipsis;
            white-space: nowrap;
            font-family: ui-monospace, SFMono-Regular, "SF Mono", Menlo, Monaco, monospace;
            font-size: 10px;
            font-weight: 600;
            letter-spacing: 0.06em;
            text-transform: uppercase;
            color: var(--muted);
            opacity: 1;
            pointer-events: none;
            user-select: none;
            -webkit-user-select: none;
            transition: opacity 150ms var(--ease-out), filter 150ms var(--ease-out);
        }
        .sutto-code-wrap[data-copied="true"]::before,
        .sutto-code-wrap:focus-within::before {
            opacity: 0;
            filter: blur(1.5px);
        }
        .sutto-copy-btn {
            position: absolute;
            top: 8px;
            right: 8px;
            z-index: 2;
            width: 28px;
            height: 28px;
            display: inline-flex;
            align-items: center;
            justify-content: center;
            padding: 0;
            border: 1px solid var(--border-strong);
            border-radius: 6px;
            background: var(--bg);
            color: var(--muted);
            cursor: pointer;
            opacity: 0;
            transform: scale(0.95);
            filter: blur(1.5px);
            transition: opacity 150ms var(--ease-out), transform 150ms var(--ease-out), filter 150ms var(--ease-out), background-color 140ms ease, color 140ms ease, border-color 140ms ease;
            user-select: none;
            -webkit-user-select: none;
        }
        .sutto-copy-btn:focus-visible,
        .sutto-copy-btn[data-copied="true"] {
            opacity: 1;
            transform: scale(1);
            filter: blur(0px);
        }
        @media (hover: hover) and (pointer: fine) {
            .sutto-code-wrap:hover::before {
                opacity: 0;
                filter: blur(1.5px);
            }
            .sutto-code-wrap:hover .sutto-copy-btn {
                opacity: 1;
                transform: scale(1);
                filter: blur(0px);
            }
            .sutto-copy-btn:hover {
                background: var(--surface-hover);
                color: var(--fg);
            }
        }
        .sutto-code-wrap:hover .sutto-copy-btn:active,
        .sutto-copy-btn:active {
            transform: scale(0.95);
            transition: transform 110ms var(--ease-out);
        }
        .sutto-copy-btn[data-copied="true"] {
            color: var(--alert-tip);
            border-color: color-mix(in srgb, var(--alert-tip) 38%, var(--border-strong));
        }
        .sutto-copy-icon {
            position: absolute;
            width: 14px;
            height: 14px;
            display: flex;
            align-items: center;
            justify-content: center;
            transition: opacity 180ms var(--ease-out), transform 180ms var(--ease-out), filter 180ms var(--ease-out);
        }
        .sutto-copy-icon--check {
            opacity: 0;
            transform: scale(0.90);
            filter: blur(2px);
        }
        .sutto-copy-btn[data-copied="true"] .sutto-copy-icon--copy,
        .sutto-heading-anchor[data-copied="true"] .sutto-copy-icon--copy {
            opacity: 0;
            transform: scale(0.90);
            filter: blur(2px);
        }
        .sutto-copy-btn[data-copied="true"] .sutto-copy-icon--check,
        .sutto-heading-anchor[data-copied="true"] .sutto-copy-icon--check {
            opacity: 1;
            transform: scale(1);
            filter: blur(0px);
        }
        blockquote {
            margin: 0;
            padding: 4px 0 4px 16px;
            border-left: 3px solid var(--quote-border);
            color: var(--muted);
        }
        blockquote > p + p { margin-top: 8px; }
        ul, ol { margin: 0; padding-left: 24px; }
        li + li { margin-top: 4px; }
        li.task-list-item { list-style: none; margin-left: -24px; }
        li.task-list-item input[type="checkbox"] {
            -webkit-appearance: none;
            appearance: none;
            position: relative;
            display: inline-block;
            width: 1em;
            height: 1em;
            margin: 0 5px 0 0;
            vertical-align: -0.10em;
            border: 1.5px solid var(--muted);
            border-radius: 4px;
            background: var(--bg);
            opacity: 1;
            cursor: pointer;
            transition: background-color 140ms var(--ease-out), border-color 140ms var(--ease-out), transform 110ms var(--ease-out);
        }
        li.task-list-item input[type="checkbox"]:active {
            transform: scale(0.92);
        }
        li.task-list-item input[type="checkbox"]:checked {
            background: var(--accent);
            border-color: var(--accent);
        }
        li.task-list-item input[type="checkbox"]:checked::after {
            content: "";
            position: absolute;
            left: 50%;
            top: 50%;
            width: 0.26em;
            height: 0.48em;
            border: solid var(--checkbox-tick);
            border-width: 0 1.8px 1.8px 0;
            border-bottom-right-radius: 1px;
            transform: translate(-50%, -62%) rotate(45deg);
        }
        hr { border: none; border-top: 1px solid var(--border); margin: 24px 0; }
        .sutto-table-wrap {
            overflow-x: auto;
            border: 1px solid var(--border);
            border-radius: 8px;
            background: var(--bg);
        }
        table {
            border-collapse: collapse;
            width: 100%;
            font-size: 0.933em;
            font-variant-numeric: tabular-nums;
        }
        th, td {
            border-bottom: 1px solid var(--border);
            border-right: 1px solid var(--border);
            padding: 8px 12px;
        }
        th:last-child, td:last-child { border-right: none; }
        tbody tr:last-child td { border-bottom: none; }
        th {
            background: var(--surface);
            font-weight: 600;
            color: var(--fg);
        }
        @media (hover: hover) and (pointer: fine) {
            tbody tr {
                transition: background-color 140ms ease;
            }
            tbody tr:hover {
                background: color-mix(in srgb, var(--surface) 72%, transparent);
            }
        }
        .sutto-image-placeholder {
            display: inline-flex;
            align-items: center;
            flex-wrap: wrap;
            gap: 6px;
            padding: 4px 8px;
            border: 1px dashed var(--border-strong);
            border-radius: 6px;
            background: var(--surface);
            font-size: 0.867em;
            color: var(--muted);
            max-width: 100%;
        }
        .sutto-remote-allow-btn {
            appearance: none;
            -webkit-appearance: none;
            border: 1px solid var(--border-strong);
            border-radius: 5px;
            background: var(--bg);
            color: var(--fg);
            font: inherit;
            font-size: 0.9em;
            font-weight: 500;
            padding: 2px 8px;
            cursor: pointer;
            margin-left: 4px;
            transition: background-color 120ms ease, border-color 120ms ease;
        }
        .sutto-remote-allow-btn:hover {
            border-color: var(--accent);
            color: var(--accent);
        }
        .sutto-relative-md-link {
            color: var(--link);
            text-decoration: none;
            cursor: pointer;
        }
        .sutto-relative-md-link:hover {
            text-decoration: underline;
            text-underline-offset: 2px;
        }
        .sutto-image-badge {
            display: inline-flex;
            align-items: center;
            color: var(--muted);
            flex-shrink: 0;
        }
        .sutto-image-icon {
            width: 14px;
            height: 14px;
            vertical-align: -2px;
        }
        .sutto-image-alt { color: var(--fg); }
        .sutto-image-src {
            font-family: ui-monospace, SFMono-Regular, "SF Mono", Menlo, Monaco, monospace;
            font-size: 0.84em;
            word-break: break-all;
        }
        .sutto-media-figure {
            margin: 12px 0;
            display: block;
            max-width: 100%;
        }
        .sutto-media-inline {
            display: inline-block;
            max-width: 100%;
            vertical-align: middle;
        }
        .sutto-media-img {
            display: block;
            max-width: 100%;
            max-height: 70vh;
            width: auto;
            height: auto;
            border-radius: 8px;
            border: 1px solid var(--border);
            background: var(--surface);
        }
        .sutto-media-video {
            display: block;
            width: 100%;
            max-width: 100%;
            max-height: 70vh;
            border-radius: 8px;
            border: 1px solid var(--border);
            background: #000000;
        }
        .sutto-media-caption {
            margin-top: 6px;
            font-size: 0.800em;
            color: var(--muted);
        }
        .sutto-alert {
            --alert-accent: var(--alert-note);
            position: relative;
            overflow: hidden;
            padding: 12px 16px 12px 18px;
            border: 1px solid color-mix(in srgb, var(--alert-accent) 20%, var(--border));
            background: color-mix(in srgb, var(--alert-accent) 5.5%, var(--surface));
            border-radius: 8px;
        }
        .sutto-alert::before {
            content: "";
            position: absolute;
            top: 0;
            bottom: 0;
            left: 0;
            width: 3px;
            background: var(--alert-accent);
        }
        .sutto-alert-title {
            display: flex;
            align-items: center;
            gap: 6px;
            font-weight: 600;
            font-size: 0.867em;
            margin-bottom: 4px;
            color: var(--alert-accent);
        }
        .sutto-alert-icon {
            width: 14px;
            height: 14px;
            flex-shrink: 0;
        }
        .sutto-alert-tip { --alert-accent: var(--alert-tip); }
        .sutto-alert-important { --alert-accent: var(--alert-important); }
        .sutto-alert-warning { --alert-accent: var(--alert-warning); }
        .sutto-alert-caution { --alert-accent: var(--alert-caution); }
        .sutto-math-block { overflow-x: auto; padding: 0.45em 0; text-align: center; }
        .sutto-math-source { text-align: left; }
        .sutto-math-inline:not([data-rendered-math-key]) {
            font-family: ui-monospace, SFMono-Regular, "SF Mono", Menlo, Monaco, monospace;
            font-size: 0.87em;
            background: var(--code-bg);
            padding: 0.1em 0.32em;
            border-radius: 4px;
        }
        .sutto-math-inline:not([data-rendered-math-key])::before { content: "$"; color: var(--muted); }
        .sutto-math-inline:not([data-rendered-math-key])::after { content: "$"; color: var(--muted); }
        .sutto-math-display:not([data-rendered-math-key]) {
            display: block;
            font-family: ui-monospace, SFMono-Regular, "SF Mono", Menlo, Monaco, monospace;
            font-size: 0.87em;
            background: var(--code-bg);
            border: 1px solid var(--border);
            padding: 0.55em 0.85em;
            border-radius: 8px;
            white-space: pre-wrap;
        }
        .sutto-mermaid-block {
            overflow-x: auto;
            text-align: center;
            background: var(--surface);
            border: 1px solid var(--border);
            border-radius: 8px;
            padding: 16px;
        }
        .sutto-mermaid-block:has(.sutto-mermaid-source) {
            background: transparent;
            border: none;
            padding: 0;
            text-align: left;
        }
        .sutto-mermaid-block svg { max-width: 100%; height: auto; display: inline-block; vertical-align: middle; }
        .sutto-markmap-block {
            position: relative;
            background: var(--bg);
            border: 1px solid var(--border);
            border-radius: 10px;
            overflow: hidden;
        }
        .sutto-markmap-block:has(.sutto-markmap-source) {
            background: transparent;
            border: none;
            border-radius: 0;
            overflow: visible;
        }
        .sutto-markmap-stage {
            position: relative;
            width: 100%;
            min-height: 220px;
            cursor: grab;
            user-select: none;
            -webkit-user-select: none;
            outline: none;
        }
        .sutto-markmap-stage.is-whole-doc {
            height: 100%;
        }
        .sutto-markmap-stage.is-panning {
            cursor: grabbing;
        }
        .sutto-markmap-svg {
            display: block;
            width: 100%;
            height: 100%;
        }
        .sutto-markmap-stage .mm-toggle {
            cursor: pointer;
        }
        .sutto-markmap-stage .mm-link {
            cursor: pointer;
        }
        .sutto-markmap-hud {
            position: absolute;
            right: 12px;
            bottom: 12px;
            z-index: 4;
            display: flex;
            align-items: center;
            gap: 2px;
            padding: 3px;
            border-radius: 10px;
            background: var(--mm-hud-bg);
            border: 1px solid var(--mm-hud-border);
            -webkit-backdrop-filter: blur(12px);
            backdrop-filter: blur(12px);
            box-shadow: 0 2px 10px rgba(0, 0, 0, 0.08);
            opacity: 0.35;
            transition: opacity 160ms var(--ease-out);
        }
        .sutto-markmap-stage.is-whole-doc .sutto-markmap-hud {
            opacity: 0.92;
        }
        .sutto-markmap-stage:hover .sutto-markmap-hud,
        .sutto-markmap-stage:focus-within .sutto-markmap-hud {
            opacity: 1;
        }
        .sutto-markmap-hud-btn {
            appearance: none;
            -webkit-appearance: none;
            width: 28px;
            height: 26px;
            padding: 0;
            border: none;
            border-radius: 7px;
            background: transparent;
            color: var(--muted);
            display: inline-flex;
            align-items: center;
            justify-content: center;
            cursor: pointer;
            transition: background-color 120ms ease, color 120ms ease, transform 110ms var(--ease-out);
        }
        .sutto-markmap-hud-btn:hover {
            background: var(--surface-hover);
            color: var(--fg);
        }
        .sutto-markmap-hud-btn:active {
            transform: scale(0.95);
        }
        .sutto-markmap-hud-btn:focus-visible {
            outline: 2px solid var(--accent);
            outline-offset: 1px;
        }
        #sutto-mindmap-root {
            display: none;
        }
        body.sutto-mindmap-active {
            overflow: hidden;
        }
        body.sutto-mindmap-active #sutto-root {
            display: none !important;
        }
        body.sutto-mindmap-active #sutto-mindmap-root {
            display: block;
            position: fixed;
            inset: 0;
            width: 100vw;
            height: 100vh;
            overflow: hidden;
            background: var(--bg);
        }
        @media (prefers-reduced-motion: reduce) {
            .sutto-copy-btn,
            .sutto-copy-icon,
            .sutto-code-wrap[data-lang]::before,
            .sutto-heading-anchor,
            .sutto-ext-icon,
            h1, h2, h3, h4, h5, h6 {
                transition-property: opacity, color, background-color, border-color;
            }
            .sutto-copy-btn,
            .sutto-copy-btn:active,
            .sutto-copy-icon,
            .sutto-code-wrap[data-lang]::before,
            .sutto-heading-anchor,
            .sutto-heading-anchor:active,
            .sutto-ext-icon,
            .sutto-markmap-hud-btn:active {
                transform: none !important;
                filter: none !important;
            }
            .sutto-markmap-hud,
            .sutto-markmap-hud-btn {
                transition: none !important;
            }
        }
        ::highlight(sutto-find) {
            background-color: rgba(255, 204, 0, 0.36);
            color: inherit;
        }
        ::highlight(sutto-find-current) {
            background-color: rgba(255, 149, 0, 0.72);
            color: #1d1d1f;
        }
        @media print {
            :root, :root[data-theme="dark"] {
                --bg: #ffffff !important;
                --surface: #f5f5f7 !important;
                --surface-hover: #f5f5f7 !important;
                --fg: #1d1d1f !important;
                --muted: #555558 !important;
                --border: rgba(0, 0, 0, 0.14) !important;
                --border-strong: rgba(0, 0, 0, 0.24) !important;
                --code-bg: #f5f5f7 !important;
                --quote-border: rgba(0, 0, 0, 0.24) !important;
                --link: #0055aa !important;
                --mm-branch-0: #0a66d6 !important;
                --mm-branch-1: #1d8f4e !important;
                --mm-branch-2: #8a4baf !important;
                --mm-branch-3: #d05816 !important;
                --mm-branch-4: #0e8296 !important;
                --mm-branch-5: #c9345a !important;
                --mm-branch-6: #6355c7 !important;
                --mm-branch-7: #966a08 !important;
                --mm-root-bg: #f5f5f7 !important;
                --mm-root-border: rgba(0, 0, 0, 0.18) !important;
                --mm-code-bg: #f0f0f3 !important;
            }
            html, body { background: #ffffff !important; color: #1d1d1f !important; }
            #sutto-root { max-width: none; padding: 0; }
            .sutto-copy-btn, .sutto-heading-anchor, .sutto-markmap-hud { display: none !important; }
            .sutto-markmap-block { border-color: rgba(0, 0, 0, 0.14); height: auto !important; overflow: visible !important; }
            .sutto-markmap-stage { height: auto !important; min-height: 0 !important; overflow: visible !important; }
            body.sutto-mindmap-active { overflow: visible !important; }
            body.sutto-mindmap-active #sutto-mindmap-root {
                position: static !important;
                inset: auto !important;
                width: 100% !important;
                height: auto !important;
                overflow: visible !important;
            }
            h1, h2, h3, h4, h5, h6 { break-after: avoid; page-break-after: avoid; }
            pre, blockquote, table, .sutto-alert, .sutto-mermaid-block, .sutto-markmap-block, .sutto-media-figure, figure {
                break-inside: avoid;
                page-break-inside: avoid;
            }
        }
        </style>
        </head>
        <body>
        <main id="sutto-root"></main>
        <div id="sutto-mindmap-root"></div>
        <script nonce="\(nonce)">
        (function() {
            const root = document.getElementById('sutto-root');
            const mindmapRoot = document.getElementById('sutto-mindmap-root');
            let isProgrammaticScroll = false;
            let currentGeneration = 0;
            const metrics = {
                patchCount: 0,
                loadedExtensions: [],
                codeHighlightLoaded: false,
                mathRenders: 0,
                mermaidRenders: 0,
                markmapRenders: 0
            };

            const COPY_LABEL = \(encodedCopyLabel);
            const COPY_HEADING_LABEL = \(encodedCopyHeadingLabel);
            const ALLOW_REMOTE_LABEL = \(encodedAllowRemoteLabel);
            const EMPTY_TASK_LABEL = \(encodedEmptyTaskLabel);
            const FOOTNOTE_BACKREF_LABEL = \(encodedFootnoteBackrefLabel);
            const FRONTMATTER_TITLE_LABEL = \(encodedFrontmatterTitle);
            const FRONTMATTER_ONE_PROP_LABEL = \(encodedFrontmatterOneProp);
            const FRONTMATTER_MANY_PROPS_TEMPLATE = \(encodedFrontmatterManyProps);
            const MARKMAP_LABELS = {
                fit: \(encodedMarkmapFit),
                zoomIn: \(encodedMarkmapZoomIn),
                zoomOut: \(encodedMarkmapZoomOut),
                expandAll: \(encodedMarkmapExpandAll),
                collapseAll: \(encodedMarkmapCollapseAll),
                toggleLayout: \(encodedMarkmapToggleLayout)
            };
            let isDocumentReadOnly = false;
            const printAutoOpenedDetails = [];
            function prepareShellForPrint() {
                if (printAutoOpenedDetails.length === 0) {
                    root.querySelectorAll('details.sutto-frontmatter:not([open])').forEach(d => {
                        d.open = true;
                        printAutoOpenedDetails.push(d);
                    });
                }
                if (window.SuttoMarkmap && typeof window.SuttoMarkmap.prepareAllForPrint === 'function') {
                    window.SuttoMarkmap.prepareAllForPrint();
                }
            }
            function restoreShellAfterPrint() {
                while (printAutoOpenedDetails.length > 0) {
                    const d = printAutoOpenedDetails.pop();
                    if (d && d.isConnected) d.open = false;
                }
                if (window.SuttoMarkmap && typeof window.SuttoMarkmap.restoreAfterPrint === 'function') {
                    window.SuttoMarkmap.restoreAfterPrint();
                }
            }
            window.addEventListener('beforeprint', prepareShellForPrint);
            window.addEventListener('afterprint', restoreShellAfterPrint);
            const COPY_SVG = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><rect x="5.5" y="5.5" width="8" height="8" rx="1.5"/><path d="M3.5 10.5H3a1.5 1.5 0 0 1-1.5-1.5V3A1.5 1.5 0 0 1 3 1.5h6A1.5 1.5 0 0 1 10.5 3v.5"/></svg>';
            const CHECK_SVG = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3.25 8.5 6.5 11.75 12.75 4.5"/></svg>';
            const LINK_SVG = '<svg width="13" height="13" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M6.75 9.25 9.25 6.75"/><path d="M9 10.75 7.5 12.25a2.5 2.5 0 0 1-3.54-3.54L5.46 7.21"/><path d="M7 5.25 8.5 3.75a2.5 2.5 0 0 1 3.54 3.54l-1.5 1.5"/></svg>';
            const EXT_ARROW_SVG = '<svg class="sutto-ext-icon" aria-hidden="true" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"><path d="M3.5 8.5 8.5 3.5"/><path d="M4.25 3.5H8.5v4.25"/></svg>';
            const IMAGE_ICON_SVG = '<svg class="sutto-image-icon" aria-hidden="true" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="2.75" width="12" height="10.5" rx="2"/><circle cx="5.75" cy="6.25" r="1"/><path d="m2.5 11.25 3.25-3 2.5 2.25 2.25-2 3 2.75"/></svg>';
            const ALERT_ICONS = {
                'sutto-alert-note': '<svg class="sutto-alert-icon" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="8" r="6.25"/><path d="M8 7.25v3.5"/><circle cx="8" cy="5" r="0.6" fill="currentColor" stroke="none"/></svg>',
                'sutto-alert-tip': '<svg class="sutto-alert-icon" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M6 12.25h4M6.75 14h2.5M8 2.25a4 4 0 0 0-2.4 7.2c.5.38.9.95.9 1.55v.25h3V11c0-.6.4-1.17.9-1.55A4 4 0 0 0 8 2.25Z"/></svg>',
                'sutto-alert-important': '<svg class="sutto-alert-icon" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M2.5 3.5h11a1 1 0 0 1 1 1v6.25a1 1 0 0 1-1 1H6.25L3 14.25v-2.5H2.5a1 1 0 0 1-1-1V4.5a1 1 0 0 1 1-1Z"/><path d="M8 5.75v2.75"/><circle cx="8" cy="10.25" r="0.6" fill="currentColor" stroke="none"/></svg>',
                'sutto-alert-warning': '<svg class="sutto-alert-icon" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M7.14 2.75 1.86 12a1 1 0 0 0 .86 1.5h10.56a1 1 0 0 0 .86-1.5L8.86 2.75a1 1 0 0 0-1.72 0Z"/><path d="M8 6.25v3"/><circle cx="8" cy="11.25" r="0.6" fill="currentColor" stroke="none"/></svg>',
                'sutto-alert-caution': '<svg class="sutto-alert-icon" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><polygon points="5.25,1.75 10.75,1.75 14.25,5.25 14.25,10.75 10.75,14.25 5.25,14.25 1.75,10.75 1.75,5.25"/><path d="M8 5.25v3.25"/><circle cx="8" cy="10.75" r="0.6" fill="currentColor" stroke="none"/></svg>'
            };

            function post(msg) {
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.sutto) {
                    window.webkit.messageHandlers.sutto.postMessage(msg);
                }
            }

            let lastReportedVeilY = -1;
            let scrollRafPending = false;
            function scheduleScrollVeilReport() {
                if (scrollRafPending) return;
                scrollRafPending = true;
                requestAnimationFrame(() => {
                    scrollRafPending = false;
                    const y = Math.max(0, Math.min(48, Math.round(window.scrollY)));
                    if (y !== lastReportedVeilY) {
                        lastReportedVeilY = y;
                        post({ type: 'scrollOffset', scrollY: y });
                    }
                });
            }

            function notifyManualScroll(ev) {
                if (document.body.classList.contains('sutto-mindmap-active')) return;
                if (ev && ev.target && ev.target.closest && ev.target.closest('.sutto-markmap-stage')) return;
                isProgrammaticScroll = false;
                post({ type: 'userScroll', topBlockIndex: findTopVisibleBlockIndex(), scrollY: Math.max(0, window.scrollY) });
            }

            window.addEventListener('wheel', notifyManualScroll, { passive: true });
            window.addEventListener('touchstart', notifyManualScroll, { passive: true });
            window.addEventListener('pointerdown', notifyManualScroll, { passive: true });
            window.addEventListener('scroll', function() {
                scheduleScrollVeilReport();
                if (isProgrammaticScroll) {
                    isProgrammaticScroll = false;
                    return;
                }
                if (document.body.classList.contains('sutto-mindmap-active')) return;
                post({ type: 'userScroll', topBlockIndex: findTopVisibleBlockIndex(), scrollY: Math.max(0, window.scrollY) });
            }, { passive: true });

            root.addEventListener('click', function(ev) {
                if (!ev.altKey) return;
                if (ev.target && ev.target.closest('.sutto-markmap-stage')) return;
                if (ev.target && ev.target.closest('a, button, input, video')) return;
                const block = ev.target && ev.target.closest('.sutto-block');
                if (!block || block.parentNode !== root) return;
                const blockIndex = Array.prototype.indexOf.call(root.children, block);
                if (blockIndex >= 0) {
                    ev.preventDefault();
                    ev.stopPropagation();
                    post({ type: 'jumpToBlock', generation: currentGeneration, blockIndex: blockIndex });
                }
            });

            let headerInset = \(safeHeaderInset);
            function findTopVisibleBlockIndex() {
                const children = root.children;
                const scrollY = window.scrollY + headerInset + 12;
                let lo = 0, hi = children.length;
                while (lo < hi) {
                    const mid = (lo + hi) >> 1;
                    if (children[mid].offsetTop + children[mid].offsetHeight <= scrollY) {
                        lo = mid + 1;
                    } else {
                        hi = mid;
                    }
                }
                return Math.min(lo, Math.max(0, children.length - 1));
            }

            function decorateBlockUI(el) {
                el.querySelectorAll('.sutto-alert').forEach(alertEl => {
                    const titleEl = alertEl.querySelector(':scope > .sutto-alert-title');
                    if (!titleEl || titleEl.querySelector('.sutto-alert-icon')) return;
                    let iconSvg = ALERT_ICONS['sutto-alert-note'];
                    for (const cls of Object.keys(ALERT_ICONS)) {
                        if (alertEl.classList.contains(cls)) {
                            iconSvg = ALERT_ICONS[cls];
                            break;
                        }
                    }
                    titleEl.insertAdjacentHTML('afterbegin', iconSvg);
                });

                el.querySelectorAll('pre').forEach(preEl => {
                    if (preEl.classList.contains('sutto-mermaid-source') || preEl.classList.contains('sutto-math-source') || preEl.classList.contains('sutto-markmap-source')) return;
                    if (preEl.parentElement && preEl.parentElement.classList.contains('sutto-code-wrap')) return;
                    const codeEl = preEl.querySelector('code');
                    if (!codeEl) return;

                    const wrap = document.createElement('div');
                    wrap.className = 'sutto-code-wrap';
                    preEl.parentNode.insertBefore(wrap, preEl);
                    wrap.appendChild(preEl);

                    const langMatch = (codeEl.className || '').match(/\\blanguage-([A-Za-z0-9_+.-]+)/);
                    if (langMatch && langMatch[1]) {
                        wrap.classList.add('has-lang');
                        wrap.dataset.lang = langMatch[1];
                    }

                    const btn = document.createElement('button');
                    btn.type = 'button';
                    btn.className = 'sutto-copy-btn';
                    btn.setAttribute('aria-label', COPY_LABEL);
                    btn.innerHTML = '<span class="sutto-copy-icon sutto-copy-icon--copy">' + COPY_SVG + '</span><span class="sutto-copy-icon sutto-copy-icon--check">' + CHECK_SVG + '</span>';
                    let resetTimer = null;
                    btn.addEventListener('click', function(ev) {
                        ev.preventDefault();
                        ev.stopPropagation();
                        post({ type: 'copyText', text: codeEl.textContent || '' });
                        btn.dataset.copied = 'true';
                        wrap.dataset.copied = 'true';
                        if (resetTimer) clearTimeout(resetTimer);
                        resetTimer = setTimeout(() => {
                            delete btn.dataset.copied;
                            delete wrap.dataset.copied;
                            resetTimer = null;
                        }, 1400);
                    });
                    wrap.appendChild(btn);
                });

                el.querySelectorAll('h1[id], h2[id], h3[id], h4[id], h5[id], h6[id]').forEach(hEl => {
                    if (hEl.querySelector('.sutto-heading-anchor')) return;
                    const slugId = hEl.getAttribute('id');
                    if (!slugId) return;
                    const btn = document.createElement('button');
                    btn.type = 'button';
                    btn.className = 'sutto-heading-anchor';
                    btn.setAttribute('aria-label', COPY_HEADING_LABEL);
                    btn.innerHTML = '<span class="sutto-copy-icon sutto-copy-icon--copy" aria-hidden="true">' + LINK_SVG + '</span><span class="sutto-copy-icon sutto-copy-icon--check" aria-hidden="true">' + CHECK_SVG + '</span>';
                    let resetTimer = null;
                    btn.addEventListener('click', function(ev) {
                        ev.preventDefault();
                        ev.stopPropagation();
                        post({ type: 'copyText', text: '#' + slugId });
                        btn.dataset.copied = 'true';
                        if (resetTimer) clearTimeout(resetTimer);
                        resetTimer = setTimeout(() => {
                            delete btn.dataset.copied;
                            resetTimer = null;
                        }, 1300);
                    });
                    hEl.appendChild(btn);
                });

                el.querySelectorAll('a[href^="http://" i], a[href^="https://" i]').forEach(linkEl => {
                    if (linkEl.querySelector('.sutto-ext-icon')) return;
                    linkEl.insertAdjacentHTML('beforeend', EXT_ARROW_SVG);
                });

                el.querySelectorAll('.sutto-image-badge').forEach(badgeEl => {
                    if (badgeEl.querySelector('.sutto-image-icon')) return;
                    badgeEl.innerHTML = IMAGE_ICON_SVG;
                });

                const taskBoxes = el.querySelectorAll('li.task-list-item > input[type="checkbox"]');
                taskBoxes.forEach((cb) => {
                    if (cb.dataset.suttoTaskBound === 'true') {
                        cb.disabled = isDocumentReadOnly;
                        return;
                    }
                    cb.dataset.suttoTaskBound = 'true';
                    const li = cb.parentElement;
                    let resolvedLabel = '';
                    if (li) {
                        const clone = li.cloneNode(true);
                        clone.querySelectorAll('ul, ol, input').forEach(n => n.remove());
                        resolvedLabel = (clone.textContent || '').replace(/\\s+/g, ' ').trim().slice(0, 120);
                    }
                    cb.setAttribute('aria-label', resolvedLabel || EMPTY_TASK_LABEL);
                    const relUTF16 = parseInt(cb.dataset.taskRelUtf16 || '-1', 10);
                    if (Number.isNaN(relUTF16) || relUTF16 < 0) return;
                    cb.disabled = isDocumentReadOnly;
                    cb.addEventListener('change', function(ev) {
                        ev.stopPropagation();
                        if (isDocumentReadOnly) {
                            cb.checked = !cb.checked;
                            return;
                        }
                        const blockEl = cb.closest('.sutto-block');
                        if (!blockEl || blockEl.parentNode !== root) return;
                        const blockIndex = Array.prototype.indexOf.call(root.children, blockEl);
                        if (blockIndex < 0) return;
                        post({
                            type: 'toggleTask',
                            generation: currentGeneration,
                            blockIndex: blockIndex,
                            blockHash: blockEl.dataset.hash || '',
                            relUTF16: relUTF16,
                            checked: !!cb.checked
                        });
                    });
                });

                el.querySelectorAll('a.sutto-footnote-backref').forEach(a => {
                    const fnId = a.dataset.fnId || '';
                    const fnOcc = a.dataset.fnOcc || '';
                    if (fnId) {
                        const suffix = fnOcc ? (' ' + fnId + ' (' + fnOcc + ')') : (' ' + fnId);
                        a.setAttribute('aria-label', FOOTNOTE_BACKREF_LABEL + suffix);
                    }
                });

                el.querySelectorAll('details.sutto-frontmatter').forEach(d => {
                    const hasTitle = d.dataset.fmHasTitle === 'true';
                    const count = parseInt(d.dataset.fmCount || '0', 10);
                    if (!hasTitle) {
                        const titleEl = d.querySelector('.sutto-frontmatter-title');
                        if (titleEl) titleEl.textContent = FRONTMATTER_TITLE_LABEL;
                    }
                    const countEl = d.querySelector('.sutto-frontmatter-count');
                    if (countEl && count > 0) {
                        countEl.textContent = count === 1
                            ? FRONTMATTER_ONE_PROP_LABEL
                            : FRONTMATTER_MANY_PROPS_TEMPLATE.replace('%d', String(count));
                    }
                });
            }

            let highlightScriptPromise = null;
            function loadHighlighterOnce() {
                if (highlightScriptPromise) return highlightScriptPromise;
                highlightScriptPromise = new Promise((resolve, reject) => {
                    const s = document.createElement('script');
                    s.src = 'sutto-asset:///highlight/sutto-highlight.js';
                    s.onload = () => {
                        metrics.codeHighlightLoaded = true;
                        resolve();
                    };
                    s.onerror = () => reject(new Error('Failed to load code highlighter'));
                    document.head.appendChild(s);
                });
                return highlightScriptPromise;
            }

            function enhanceCodeBlocks(nodes) {
                const targets = [];
                for (const block of nodes) {
                    if (!block.isConnected) continue;
                    block.querySelectorAll('.sutto-code-wrap[data-lang] > pre > code').forEach(codeEl => {
                        if (codeEl.dataset.highlighted !== 'true') {
                            const wrap = codeEl.closest('.sutto-code-wrap');
                            const lang = wrap ? (wrap.dataset.lang || '') : '';
                            if (lang) targets.push({ codeEl, lang });
                        }
                    });
                }
                if (targets.length === 0) return;
                loadHighlighterOnce().then(async () => {
                    if (typeof window.__suttoHighlightCode !== 'function') return;
                    targets.sort((a, b) => (isNearViewport(b.codeEl) ? 1 : 0) - (isNearViewport(a.codeEl) ? 1 : 0));
                    let sliceStart = performance.now();
                    for (const t of targets) {
                        if (!t.codeEl.isConnected) continue;
                        window.__suttoHighlightCode(t.codeEl, t.lang);
                        if (performance.now() - sliceStart >= 8) {
                            await new Promise(r => setTimeout(r, 0));
                            sliceStart = performance.now();
                        }
                    }
                }).catch(() => {});
            }

            function isSoleMeaningfulChild(node, parent) {
                if (!parent || parent.tagName !== 'P') return false;
                for (const child of parent.childNodes) {
                    if (child === node) continue;
                    if (child.nodeType === Node.TEXT_NODE && !(child.textContent || '').trim()) continue;
                    return false;
                }
                return true;
            }

            function upgradeMediaInContainer(container, mediaMap) {
                if (!mediaMap || Object.keys(mediaMap).length === 0) return;

                container.querySelectorAll('.sutto-image-placeholder[data-media-src]').forEach(ph => {
                    const rawSrc = ph.dataset.mediaSrc;
                    const entry = rawSrc && mediaMap[rawSrc];
                    if (!entry) return;
                    if (entry.kind === 'blocked-remote') {
                        if (!ph.querySelector('.sutto-remote-allow-btn')) {
                            const btn = document.createElement('button');
                            btn.type = 'button';
                            btn.className = 'sutto-remote-allow-btn';
                            btn.textContent = ALLOW_REMOTE_LABEL;
                            btn.addEventListener('click', function(ev) {
                                ev.preventDefault();
                                ev.stopPropagation();
                                post({ type: 'allowRemoteMediaOnce' });
                            });
                            ph.appendChild(btn);
                        }
                        return;
                    }
                    if (!entry.url) return;

                    const altEl = ph.querySelector('.sutto-image-alt');
                    const altText = altEl ? (altEl.textContent || '') : '';
                    const fallbackClone = ph.cloneNode(true);
                    const soleInParagraph = isSoleMeaningfulChild(ph, ph.parentElement);

                    if (entry.kind === 'video') {
                        const fig = document.createElement('figure');
                        fig.className = 'sutto-media-figure';
                        const vid = document.createElement('video');
                        vid.className = 'sutto-media-video';
                        vid.controls = true;
                        vid.playsInline = true;
                        vid.preload = 'metadata';
                        vid.src = entry.url;
                        vid.onerror = function() {
                            if (fig.parentNode) fig.parentNode.replaceChild(fallbackClone, fig);
                        };
                        fig.appendChild(vid);
                        if (altText) {
                            const cap = document.createElement('figcaption');
                            cap.className = 'sutto-media-caption';
                            cap.textContent = altText;
                            fig.appendChild(cap);
                        }
                        if (soleInParagraph && ph.parentElement && ph.parentElement.parentNode) {
                            ph.parentElement.parentNode.replaceChild(fig, ph.parentElement);
                        } else if (ph.parentNode) {
                            ph.parentNode.replaceChild(fig, ph);
                        }
                    } else {
                        const img = document.createElement('img');
                        img.className = 'sutto-media-img';
                        img.loading = 'lazy';
                        img.decoding = 'async';
                        img.referrerPolicy = 'no-referrer';
                        img.alt = altText;
                        img.src = entry.url;

                        if (soleInParagraph && ph.parentElement && ph.parentElement.parentNode) {
                            const fig = document.createElement('figure');
                            fig.className = 'sutto-media-figure';
                            img.onerror = function() {
                                if (fig.parentNode) {
                                    const p = document.createElement('p');
                                    p.appendChild(fallbackClone);
                                    fig.parentNode.replaceChild(p, fig);
                                }
                            };
                            fig.appendChild(img);
                            if (altText) {
                                const cap = document.createElement('figcaption');
                                cap.className = 'sutto-media-caption';
                                cap.textContent = altText;
                                fig.appendChild(cap);
                            }
                            ph.parentElement.parentNode.replaceChild(fig, ph.parentElement);
                        } else if (ph.parentNode) {
                            const wrap = document.createElement('span');
                            wrap.className = 'sutto-media-inline';
                            img.onerror = function() {
                                if (wrap.parentNode) wrap.parentNode.replaceChild(fallbackClone, wrap);
                            };
                            wrap.appendChild(img);
                            ph.parentNode.replaceChild(wrap, ph);
                        }
                    }
                });

                container.querySelectorAll('.sutto-disabled-link[data-local-href]').forEach(span => {
                    const rawHref = span.dataset.localHref;
                    const entry = rawHref && mediaMap[rawHref];
                    if (!entry || !entry.url) return;

                    if (entry.kind === 'markdown') {
                        const a = document.createElement('a');
                        a.className = 'sutto-relative-md-link';
                        a.href = '#';
                        a.dataset.relativeMd = rawHref;
                        while (span.firstChild) {
                            a.appendChild(span.firstChild);
                        }
                        a.addEventListener('click', function(ev) {
                            ev.preventDefault();
                            post({ type: 'openRelativeMarkdown', href: rawHref });
                        });
                        if (span.parentNode) {
                            span.parentNode.replaceChild(a, span);
                        }
                        return;
                    }

                    if (entry.kind !== 'video') return;

                    const labelText = span.textContent || rawHref;
                    const fallbackClone = span.cloneNode(true);
                    const soleInParagraph = isSoleMeaningfulChild(span, span.parentElement);

                    const fig = document.createElement('figure');
                    fig.className = 'sutto-media-figure';
                    const vid = document.createElement('video');
                    vid.className = 'sutto-media-video';
                    vid.controls = true;
                    vid.playsInline = true;
                    vid.preload = 'metadata';
                    vid.src = entry.url;
                    vid.onerror = function() {
                        if (fig.parentNode) fig.parentNode.replaceChild(fallbackClone, fig);
                    };
                    fig.appendChild(vid);
                    if (labelText) {
                        const cap = document.createElement('figcaption');
                        cap.className = 'sutto-media-caption';
                        cap.textContent = labelText;
                        fig.appendChild(cap);
                    }
                    if (soleInParagraph && span.parentElement && span.parentElement.parentNode) {
                        span.parentElement.parentNode.replaceChild(fig, span.parentElement);
                    } else if (span.parentNode) {
                        span.parentNode.replaceChild(fig, span);
                    }
                });
            }

            function createBlockElement(item) {
                const el = document.createElement('div');
                el.className = 'sutto-block';
                el.dataset.hash = item.contentHash;
                el.innerHTML = item.html;
                const h = item.html;
                if (h.indexOf('sutto-alert') !== -1
                    || h.indexOf('<pre') !== -1
                    || h.indexOf(' id="') !== -1
                    || h.toLowerCase().indexOf('href="http') !== -1
                    || h.indexOf('sutto-image-badge') !== -1
                    || h.indexOf('task-list-item') !== -1)
                {
                    decorateBlockUI(el);
                }
                return el;
            }

            const assetPromises = {};
            function loadScriptOnce(name, url) {
                if (assetPromises[name]) return assetPromises[name];
                assetPromises[name] = new Promise((resolve, reject) => {
                    const s = document.createElement('script');
                    s.src = url;
                    s.onload = () => {
                        if (!metrics.loadedExtensions.includes(name)) metrics.loadedExtensions.push(name);
                        resolve();
                    };
                    s.onerror = () => reject(new Error('Failed to load ' + name));
                    document.head.appendChild(s);
                });
                return assetPromises[name];
            }

            function loadStylesheetOnce(name, url) {
                if (assetPromises[name]) return assetPromises[name];
                assetPromises[name] = new Promise((resolve, reject) => {
                    const link = document.createElement('link');
                    link.rel = 'stylesheet';
                    link.href = url;
                    link.onload = () => resolve();
                    link.onerror = () => reject(new Error('Failed to load ' + name));
                    document.head.appendChild(link);
                });
                return assetPromises[name];
            }

            const mermaidCache = new Map();
            const mathCache = new Map();
            let blockedMermaidHashes = new Set();
            let mermaidInitializedTheme = null;
            let mermaidRenderSeq = 0;
            let enhanceChain = Promise.resolve();
            let enhancePending = 0;
            let taggedSvgNode = null;

            function mermaidConfigForTheme(currentTheme) {
                const isDark = currentTheme === 'dark';
                return {
                    startOnLoad: false,
                    securityLevel: 'strict',
                    htmlLabels: false,
                    flowchart: { htmlLabels: false, curve: 'basis', nodeSpacing: 34, rankSpacing: 40 },
                    theme: 'base',
                    themeVariables: isDark ? {
                        background: '#28282a',
                        primaryColor: '#323236',
                        primaryTextColor: '#f5f5f7',
                        primaryBorderColor: '#48484c',
                        lineColor: '#98989d',
                        secondaryColor: '#28282a',
                        tertiaryColor: '#1e1e1e',
                        edgeLabelBackground: '#28282a',
                        fontFamily: '-apple-system, BlinkMacSystemFont, "Hiragino Sans", sans-serif',
                        fontSize: '13px'
                    } : {
                        background: '#f5f5f7',
                        primaryColor: '#ffffff',
                        primaryTextColor: '#1d1d1f',
                        primaryBorderColor: '#d2d2d7',
                        lineColor: '#6e6e73',
                        secondaryColor: '#ebebf0',
                        tertiaryColor: '#f5f5f7',
                        edgeLabelBackground: '#f5f5f7',
                        fontFamily: '-apple-system, BlinkMacSystemFont, "Hiragino Sans", sans-serif',
                        fontSize: '13px'
                    },
                    maxTextSize: 65536
                };
            }

            function isNearViewport(el) {
                const rect = el.getBoundingClientRect();
                return rect.bottom >= -200 && rect.top <= window.innerHeight + 400;
            }

            function namespaceSvgIds(svgText, suffix) {
                const parser = new DOMParser();
                const doc = parser.parseFromString(svgText, 'image/svg+xml');
                const svgEl = doc.documentElement;
                if (!svgEl || svgEl.nodeName.toLowerCase() !== 'svg' || doc.querySelector('parsererror')) {
                    return svgText;
                }
                const idMap = new Map();
                const allEls = [svgEl, ...Array.from(svgEl.querySelectorAll('*'))];
                for (const el of allEls) {
                    const oldId = el.getAttribute('id');
                    if (oldId && !idMap.has(oldId)) {
                        idMap.set(oldId, oldId + '-' + suffix);
                    }
                }
                if (idMap.size === 0) return svgText;

                const escapeRegExp = s => s.replace(/[.*+?^${}()|[\\]\\\\]/g, '\\\\$&');
                const rewriteUrlRefs = val => val.replace(/url\\(#([^)]+)\\)/g, (m, ref) => {
                    const mapped = idMap.get(ref);
                    return mapped ? 'url(#' + mapped + ')' : m;
                });
                const urlAttrs = ['clip-path', 'mask', 'filter', 'fill', 'stroke', 'marker-start', 'marker-mid', 'marker-end', 'style'];
                const ariaListAttrs = ['aria-labelledby', 'aria-describedby'];

                for (const el of allEls) {
                    const oldId = el.getAttribute('id');
                    if (oldId && idMap.has(oldId)) {
                        el.setAttribute('id', idMap.get(oldId));
                    }
                    for (const attr of urlAttrs) {
                        const v = el.getAttribute(attr);
                        if (v && v.indexOf('url(#') !== -1) {
                            el.setAttribute(attr, rewriteUrlRefs(v));
                        }
                    }
                    for (const hrefAttr of ['href', 'xlink:href']) {
                        const hv = el.getAttribute(hrefAttr);
                        if (hv && hv.startsWith('#')) {
                            const mapped = idMap.get(hv.slice(1));
                            if (mapped) el.setAttribute(hrefAttr, '#' + mapped);
                        }
                    }
                    for (const ariaAttr of ariaListAttrs) {
                        const av = el.getAttribute(ariaAttr);
                        if (av) {
                            const rewritten = av.split(/\\s+/).map(tok => idMap.get(tok) || tok).join(' ');
                            el.setAttribute(ariaAttr, rewritten);
                        }
                    }
                }

                const styleEls = svgEl.querySelectorAll('style');
                if (styleEls.length > 0) {
                    const sortedOldIds = Array.from(idMap.keys()).sort((a, b) => b.length - a.length);
                    const idUnion = sortedOldIds.map(escapeRegExp).join('|');
                    const selectorRe = new RegExp('#(' + idUnion + ')(?![A-Za-z0-9_-])', 'g');
                    for (const st of styleEls) {
                        let css = st.textContent || '';
                        css = rewriteUrlRefs(css);
                        css = css.replace(selectorRe, (m, oldId) => {
                            const mapped = idMap.get(oldId);
                            return mapped ? '#' + mapped : m;
                        });
                        st.textContent = css;
                    }
                }
                return new XMLSerializer().serializeToString(svgEl);
            }

            function enqueueEnhancement(nodes, opts) {
                enhancePending += 1;
                enhanceChain = enhanceChain
                    .then(() => enhanceExtensions(nodes, opts))
                    .catch(() => {})
                    .finally(() => {
                        enhancePending = Math.max(0, enhancePending - 1);
                    });
                return enhanceChain;
            }

            async function enhanceExtensions(nodes, opts) {
                const mathNodes = [];
                const mermaidNodes = [];
                const markmapNodes = [];
                for (const block of nodes) {
                    if (!block.isConnected) continue;
                    if (opts.texMathEnabled) {
                        block.querySelectorAll('.sutto-math-inline, .sutto-math-display, .sutto-math-block').forEach(n => mathNodes.push(n));
                    }
                    if (opts.mermaidEnabled) {
                        block.querySelectorAll('.sutto-mermaid-block').forEach(n => mermaidNodes.push(n));
                    }
                    if (opts.markmapEnabled) {
                        block.querySelectorAll('.sutto-markmap-block[data-markmap-tree]').forEach(n => markmapNodes.push(n));
                    }
                }

                if (mathNodes.length > 0 && opts.texMathEnabled) {
                    try {
                        await Promise.all([
                            loadStylesheetOnce('katex-css', 'sutto-asset:///katex/katex.min.css'),
                            loadScriptOnce('katex', 'sutto-asset:///katex/katex.min.js')
                        ]);
                        if (window.katex) {
                            mathNodes.sort((a, b) => (isNearViewport(b) ? 1 : 0) - (isNearViewport(a) ? 1 : 0));
                            let sliceStart = performance.now();
                            for (const node of mathNodes) {
                                if (!node.isConnected) continue;
                                const displayMode = node.dataset.mathDisplay === 'true';
                                const sourceEl = node.querySelector('.sutto-math-source code');
                                const rawSource = node.dataset.rawMath || (sourceEl ? sourceEl.textContent : node.textContent) || '';
                                node.dataset.rawMath = rawSource;
                                if (!rawSource || rawSource.length > 10000) continue;
                                const cacheKey = (displayMode ? 'D:' : 'I:') + rawSource;
                                if (node.dataset.renderedMathKey === cacheKey) continue;
                                try {
                                    let rendered = mathCache.get(cacheKey);
                                    if (!rendered) {
                                        rendered = window.katex.renderToString(rawSource, {
                                            displayMode: displayMode,
                                            trust: false,
                                            throwOnError: true,
                                            strict: 'warn',
                                            maxSize: 500,
                                            maxExpand: 1000
                                        });
                                        if (mathCache.size > 512) mathCache.clear();
                                        mathCache.set(cacheKey, rendered);
                                    }
                                    if (!node.isConnected) continue;
                                    node.innerHTML = rendered;
                                    node.dataset.renderedMathKey = cacheKey;
                                    metrics.mathRenders += 1;
                                } catch (_) {
                                    // Keep raw source visible on TeX error without modal
                                }
                                if (performance.now() - sliceStart >= 8) {
                                    await new Promise(r => setTimeout(r, 0));
                                    sliceStart = performance.now();
                                }
                            }
                        }
                    } catch (_) {}
                }

                if (mermaidNodes.length > 0 && opts.mermaidEnabled) {
                    try {
                        await loadScriptOnce('mermaid', 'sutto-asset:///mermaid/mermaid.min.js');
                        if (window.mermaid) {
                            mermaidNodes.sort((a, b) => (isNearViewport(b) ? 1 : 0) - (isNearViewport(a) ? 1 : 0));
                            for (const node of mermaidNodes) {
                                if (!node.isConnected) continue;
                                const currentTheme = document.documentElement.getAttribute('data-theme') || 'light';
                                if (mermaidInitializedTheme !== currentTheme) {
                                    window.mermaid.initialize(mermaidConfigForTheme(currentTheme));
                                    mermaidInitializedTheme = currentTheme;
                                }
                                const blockEl = node.closest('.sutto-block');
                                const blockHash = (blockEl && blockEl.dataset && blockEl.dataset.hash) || '';
                                if (blockHash && blockedMermaidHashes.has(blockHash)) continue;
                                const codeEl = node.querySelector('.sutto-mermaid-source code');
                                const rawSource = node.dataset.rawMermaid || (codeEl ? codeEl.textContent : '') || '';
                                node.dataset.rawMermaid = rawSource;
                                if (!rawSource || rawSource.length > 65536) continue;
                                const cacheKey = currentTheme + ':' + rawSource;
                                if (node.dataset.renderedMermaidKey === cacheKey) continue;
                                const cachedSvg = mermaidCache.get(cacheKey);
                                if (cachedSvg) {
                                    if ((document.documentElement.getAttribute('data-theme') || 'light') !== currentTheme) continue;
                                    const uniqueSuffix = 'c' + (++mermaidRenderSeq);
                                    node.innerHTML = namespaceSvgIds(cachedSvg, uniqueSuffix);
                                    node.dataset.renderedMermaidKey = cacheKey;
                                    continue;
                                }
                                const id = 'SuttoMmd-' + (++mermaidRenderSeq);
                                post({ type: 'mermaidStart', hash: blockHash });
                                await new Promise(r => setTimeout(r, 0));
                                try {
                                    const renderPromise = window.mermaid.render(id, rawSource);
                                    const timeoutPromise = new Promise((_, reject) => setTimeout(() => reject(new Error('timeout')), 3000));
                                    const out = await Promise.race([renderPromise, timeoutPromise]);
                                    if (out && out.svg) {
                                        if (mermaidCache.size > 128) mermaidCache.clear();
                                        mermaidCache.set(cacheKey, out.svg);
                                        const liveTheme = document.documentElement.getAttribute('data-theme') || 'light';
                                        if (!node.isConnected || liveTheme !== currentTheme) continue;
                                        node.innerHTML = out.svg;
                                        node.dataset.renderedMermaidKey = cacheKey;
                                        metrics.mermaidRenders += 1;
                                    }
                                } catch (_) {
                                    const orphan = document.getElementById('d' + id);
                                    if (orphan && !root.contains(orphan)) orphan.remove();
                                } finally {
                                    post({ type: 'mermaidDone', hash: blockHash });
                                }
                            }
                        }
                    } catch (_) {}
                }

                if (markmapNodes.length > 0 && opts.markmapEnabled) {
                    try {
                        await loadScriptOnce('markmap', 'sutto-asset:///markmap/sutto-markmap.js');
                        if (window.SuttoMarkmap) {
                            const allEmbedded = Array.from(root.querySelectorAll('.sutto-markmap-block'));
                            markmapNodes.sort((a, b) => (isNearViewport(b) ? 1 : 0) - (isNearViewport(a) ? 1 : 0));
                            let sliceStart = performance.now();
                            for (const node of markmapNodes) {
                                if (!node.isConnected) continue;
                                const rawTree = node.dataset.markmapTree || '';
                                if (!rawTree) continue;
                                if (node.dataset.renderedMarkmapKey === rawTree && !node.querySelector('.sutto-markmap-source')) continue;
                                try {
                                    const parsedTree = JSON.parse(rawTree);
                                    const ord = Math.max(0, allEmbedded.indexOf(node));
                                    window.SuttoMarkmap.render(node, parsedTree, {
                                        mode: 'embedded',
                                        mapKey: 'embedded:' + ord,
                                        labels: MARKMAP_LABELS,
                                        onJumpToSource: function(lineStart, utf16Start) {
                                            post({ type: 'jumpToLine', lineStart: lineStart, utf16Start: utf16Start });
                                        },
                                        onOpenRelativeLink: function(href) {
                                            post({ type: 'openRelativeMarkdown', href: href });
                                        }
                                    });
                                    node.dataset.renderedMarkmapKey = rawTree;
                                    metrics.markmapRenders += 1;
                                } catch (_) {}
                                if (performance.now() - sliceStart >= 8) {
                                    await new Promise(r => setTimeout(r, 0));
                                    sliceStart = performance.now();
                                }
                            }
                        }
                    } catch (_) {}
                }
            }

            let activeFindQuery = '';
            let findRanges = [];
            let activeFindIndex = -1;
            let ownedFallbackRange = null;

            function escapeFindRegExp(s) {
                return s.replace(/[.*+?^${}()|[\\]\\\\]/g, '\\\\$&');
            }

            function clearFindHighlights() {
                if (typeof CSS !== 'undefined' && CSS.highlights) {
                    CSS.highlights.delete('sutto-find');
                    CSS.highlights.delete('sutto-find-current');
                }
                if (ownedFallbackRange) {
                    const sel = window.getSelection();
                    if (sel && sel.rangeCount === 1) {
                        const cur = sel.getRangeAt(0);
                        if (cur.startContainer === ownedFallbackRange.startContainer
                            && cur.startOffset === ownedFallbackRange.startOffset
                            && cur.endContainer === ownedFallbackRange.endContainer
                            && cur.endOffset === ownedFallbackRange.endOffset)
                        {
                            sel.removeAllRanges();
                        }
                    }
                    ownedFallbackRange = null;
                }
                findRanges = [];
                activeFindIndex = -1;
            }

            function paintFindHighlights(scrollToCurrent) {
                const total = findRanges.length;
                if (total === 0) {
                    clearFindHighlights();
                    return { current: 0, total: 0 };
                }
                if (activeFindIndex < 0 || activeFindIndex >= total) {
                    activeFindIndex = 0;
                }
                const currentRange = findRanges[activeFindIndex];
                if (typeof CSS !== 'undefined' && CSS.highlights && typeof Highlight !== 'undefined') {
                    const others = new Highlight();
                    for (let i = 0; i < total; i++) {
                        if (i !== activeFindIndex) others.add(findRanges[i]);
                    }
                    const active = new Highlight(currentRange);
                    CSS.highlights.set('sutto-find', others);
                    CSS.highlights.set('sutto-find-current', active);
                } else {
                    const sel = window.getSelection();
                    if (sel) {
                        sel.removeAllRanges();
                        sel.addRange(currentRange);
                        ownedFallbackRange = currentRange;
                    }
                }
                if (scrollToCurrent) {
                    const containerEl = currentRange.startContainer.nodeType === Node.ELEMENT_NODE
                        ? currentRange.startContainer
                        : currentRange.startContainer.parentElement;
                    const closedDetails = containerEl && containerEl.closest ? containerEl.closest('details.sutto-frontmatter:not([open])') : null;
                    if (closedDetails) {
                        closedDetails.open = true;
                    }
                    const rect = currentRange.getBoundingClientRect();
                    if (rect && (rect.top < headerInset + 16 || rect.bottom > window.innerHeight - 24)) {
                        const targetY = Math.max(0, window.scrollY + rect.top - Math.max(headerInset + 40, window.innerHeight * 0.35));
                        if (Math.abs(window.scrollY - targetY) >= 1) {
                            isProgrammaticScroll = true;
                            window.scrollTo({ top: targetY, behavior: 'instant' });
                        }
                    }
                }
                return { current: activeFindIndex + 1, total: total, capped: activeFindCapped };
            }

            let activeFindCapped = false;

            function locateTextOffset(segments, offset) {
                let lo = 0, hi = segments.length - 1;
                while (lo <= hi) {
                    const mid = (lo + hi) >> 1;
                    const seg = segments[mid];
                    if (offset < seg.start) {
                        hi = mid - 1;
                    } else if (offset > seg.end) {
                        lo = mid + 1;
                    } else {
                        return { node: seg.node, offset: offset - seg.start };
                    }
                }
                return null;
            }

            function recomputeFind(query, scrollToCurrent) {
                activeFindQuery = String(query || '');
                activeFindCapped = false;
                clearFindHighlights();
                if (!activeFindQuery) {
                    return { current: 0, total: 0, capped: false };
                }
                let regex;
                try {
                    regex = new RegExp(escapeFindRegExp(activeFindQuery), 'giu');
                } catch (_) {
                    return { current: 0, total: 0, capped: false };
                }
                const MAX_MATCHES = 5000;
                const blocks = root.children;
                for (let b = 0; b < blocks.length && !activeFindCapped; b++) {
                    const block = blocks[b];
                    const walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT, {
                        acceptNode: function(node) {
                            if (!node.nodeValue || !node.parentElement) return NodeFilter.FILTER_REJECT;
                            if (node.parentElement.closest('button, script, style, annotation, .katex-mathml')) return NodeFilter.FILTER_REJECT;
                            return NodeFilter.FILTER_ACCEPT;
                        }
                    });
                    const segments = [];
                    let concat = '';
                    let node;
                    while ((node = walker.nextNode())) {
                        const val = node.nodeValue;
                        const start = concat.length;
                        concat += val;
                        segments.push({ node: node, start: start, end: concat.length });
                    }
                    if (!concat) continue;
                    regex.lastIndex = 0;
                    let m;
                    while ((m = regex.exec(concat)) !== null) {
                        if (m[0].length === 0) {
                            regex.lastIndex += 1;
                            continue;
                        }
                        if (findRanges.length >= MAX_MATCHES) {
                            activeFindCapped = true;
                            break;
                        }
                        const startLoc = locateTextOffset(segments, m.index);
                        const endLoc = locateTextOffset(segments, m.index + m[0].length);
                        if (startLoc && endLoc) {
                            try {
                                const r = document.createRange();
                                r.setStart(startLoc.node, startLoc.offset);
                                r.setEnd(endLoc.node, endLoc.offset);
                                findRanges.push(r);
                            } catch (_) {}
                        }
                    }
                }
                activeFindIndex = findRanges.length > 0 ? 0 : -1;
                return paintFindHighlights(scrollToCurrent);
            }

            window.__sutto = {
                applyPatch: function(payload) {
                    const t0 = performance.now();
                    if (!payload.isFullRefresh && payload.generation < currentGeneration) {
                        return { skipped: true };
                    }
                    if (Array.isArray(payload.blockedMermaidHashes)) {
                        blockedMermaidHashes = new Set(payload.blockedMermaidHashes);
                    }
                    currentGeneration = payload.generation;
                    const patch = payload.patch;

                    const insertedNodes = [];
                    const hunks = patch.hunks || [];
                    const mediaMap = payload.mediaMap || null;
                    if (payload.isFullRefresh && hunks.length === 1 && hunks[0].inserted && hunks[0].inserted.length > 0) {
                        const items = hunks[0].inserted;
                        const parts = new Array(items.length);
                        for (let i = 0; i < items.length; i++) {
                            parts[i] = '<div class="sutto-block" data-hash="' + items[i].contentHash + '">' + items[i].html + '</div>';
                        }
                        root.innerHTML = parts.join('');
                        decorateBlockUI(root);
                        if (mediaMap) upgradeMediaInContainer(root, mediaMap);
                        for (let i = 0; i < root.children.length; i++) {
                            insertedNodes.push(root.children[i]);
                        }
                    } else {
                        if (payload.isFullRefresh) {
                            root.textContent = '';
                        }
                        for (let h = hunks.length - 1; h >= 0; h--) {
                            const hunk = hunks[h];
                            const children = root.children;
                            const start = Math.min(hunk.oldStart, children.length);
                            const delCount = Math.min(hunk.deleteCount, children.length - start);
                            for (let i = 0; i < delCount; i++) {
                                root.removeChild(children[start]);
                            }
                            const refNode = children[start] || null;
                            if (hunk.inserted && hunk.inserted.length > 0) {
                                const frag = document.createDocumentFragment();
                                for (const item of hunk.inserted) {
                                    const el = createBlockElement(item);
                                    if (mediaMap) upgradeMediaInContainer(el, mediaMap);
                                    insertedNodes.push(el);
                                    frag.appendChild(el);
                                }
                                root.insertBefore(frag, refNode);
                            }
                        }
                    }

                    metrics.patchCount += 1;
                    const domMs = performance.now() - t0;

                    if (insertedNodes.length > 0) {
                        enhanceCodeBlocks(insertedNodes);
                    }
                    if ((payload.texMathEnabled || payload.mermaidEnabled || payload.markmapEnabled) && insertedNodes.length > 0) {
                        enqueueEnhancement(insertedNodes, {
                            texMathEnabled: !!payload.texMathEnabled,
                            mermaidEnabled: !!payload.mermaidEnabled,
                            markmapEnabled: !!payload.markmapEnabled
                        });
                    }
                    if (activeFindQuery) {
                        try {
                            const prevIdx = activeFindIndex;
                            let counts = recomputeFind(activeFindQuery, false);
                            if (findRanges.length > 0 && prevIdx >= 0) {
                                activeFindIndex = Math.min(prevIdx, findRanges.length - 1);
                                counts = paintFindHighlights(false);
                            }
                            post({ type: 'findCountUpdated', current: counts.current, total: counts.total, capped: !!counts.capped });
                        } catch (_) {}
                    }

                    return {
                        skipped: false,
                        domMs: domMs,
                        blockCount: root.children.length
                    };
                },
                scrollToTarget: function(blockIndex, fraction) {
                    const el = root.children[blockIndex];
                    if (!el) return;
                    const targetY = (blockIndex === 0 && fraction <= 0.001)
                        ? 0
                        : Math.max(0, el.offsetTop + el.offsetHeight * fraction - headerInset);
                    if (Math.abs(window.scrollY - targetY) < 1) return;
                    isProgrammaticScroll = true;
                    window.scrollTo({ top: targetY, behavior: 'instant' });
                },
                scrollToFragment: function(fragmentId) {
                    if (!fragmentId || fragmentId === 'sutto-root') return false;
                    const isAllowedAnchor = el => el && root.contains(el) && (
                        /^H[1-6]$/.test(el.tagName)
                        || el.classList.contains('sutto-footnote-item')
                        || el.classList.contains('sutto-footnote-ref')
                    );
                    let el = document.getElementById(fragmentId);
                    if (!isAllowedAnchor(el)) {
                        el = document.getElementById(String(fragmentId).toLowerCase());
                    }
                    if (!isAllowedAnchor(el)) return false;
                    const reduceMotion = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
                    el.scrollIntoView({ behavior: reduceMotion ? 'instant' : 'smooth', block: 'start' });
                    el.classList.add('sutto-anchor-flash');
                    setTimeout(() => el.classList.remove('sutto-anchor-flash'), 750);
                    return true;
                },
                setTheme: function(theme, opts) {
                    const prev = document.documentElement.getAttribute('data-theme');
                    document.documentElement.setAttribute('data-theme', theme);
                    if (opts && opts.accentColor && /^#[0-9a-fA-F]{6}$/.test(opts.accentColor)) {
                        document.documentElement.style.setProperty('--accent', opts.accentColor);
                    }
                    if (prev !== theme && opts && opts.mermaidEnabled) {
                        const allBlocks = Array.from(root.children);
                        enqueueEnhancement(allBlocks, { texMathEnabled: false, mermaidEnabled: true });
                    }
                },
                setZoom: function(scale) {
                    document.documentElement.style.setProperty('--font-scale', String(scale));
                },
                setHeaderInset: function(px) {
                    const clamped = Math.max(40, Math.round(Number(px) || 64));
                    headerInset = clamped;
                    document.documentElement.style.setProperty('--header-inset', clamped + 'px');
                    if (mindmapRoot && mindmapRoot._suttoMarkmap) {
                        mindmapRoot._suttoMarkmap.config.topInsetPx = clamped;
                        if (!mindmapRoot._suttoMarkmap.hasUserPannedOrZoomed) {
                            mindmapRoot._suttoMarkmap.fitToView();
                        }
                    }
                },
                setMindMapMode: function(active, treePayload) {
                    if (!active) {
                        document.body.classList.remove('sutto-mindmap-active');
                        if (mindmapRoot && mindmapRoot._suttoMarkmap) {
                            mindmapRoot._suttoMarkmap.destroy();
                            delete mindmapRoot._suttoMarkmap;
                        }
                        if (mindmapRoot) mindmapRoot.textContent = '';
                        return Promise.resolve({ active: false });
                    }
                    document.body.classList.add('sutto-mindmap-active');
                    if (!treePayload || !mindmapRoot) {
                        return Promise.resolve({ active: true, rendered: false });
                    }
                    enhancePending += 1;
                    enhanceChain = enhanceChain
                        .then(async () => {
                            await loadScriptOnce('markmap', 'sutto-asset:///markmap/sutto-markmap.js');
                            if (!document.body.classList.contains('sutto-mindmap-active') || !window.SuttoMarkmap) {
                                return;
                            }
                            const treeData = typeof treePayload === 'string' ? JSON.parse(treePayload) : treePayload;
                            window.SuttoMarkmap.render(mindmapRoot, treeData, {
                                mode: 'wholeDoc',
                                mapKey: '__whole_doc__',
                                topInsetPx: headerInset,
                                labels: MARKMAP_LABELS,
                                onJumpToSource: function(lineStart, utf16Start) {
                                    post({ type: 'jumpToLine', lineStart: lineStart, utf16Start: utf16Start });
                                },
                                onOpenRelativeLink: function(href) {
                                    post({ type: 'openRelativeMarkdown', href: href });
                                }
                            });
                            metrics.markmapRenders += 1;
                        })
                        .catch(() => {})
                        .finally(() => {
                            enhancePending = Math.max(0, enhancePending - 1);
                        });
                    return enhanceChain.then(() => ({ active: true, rendered: true }));
                },
                prepareForPrint: function() {
                    prepareShellForPrint();
                },
                restoreAfterPrint: function() {
                    restoreShellAfterPrint();
                },
                getMindMapBounds: function() {
                    if (window.SuttoMarkmap && typeof window.SuttoMarkmap.getWholeDocAspectRatio === 'function') {
                        return window.SuttoMarkmap.getWholeDocAspectRatio();
                    }
                    return null;
                },
                setColumnWidth: function(px) {
                    const clamped = Math.max(480, Math.min(1100, Math.round(Number(px) || 680)));
                    document.documentElement.style.setProperty('--column-max-width', clamped + 'px');
                },
                setReadOnly: function(flag) {
                    isDocumentReadOnly = !!flag;
                    root.querySelectorAll('li.task-list-item > input[type="checkbox"]').forEach(cb => {
                        cb.disabled = isDocumentReadOnly;
                    });
                },
                isExtensionsIdle: function() {
                    return {
                        idle: enhancePending === 0,
                        pending: enhancePending,
                        generation: currentGeneration
                    };
                },
                syncCheckbox: function(blockIndex, relUTF16, checked) {
                    const blockEl = root.children[blockIndex];
                    if (!blockEl) return;
                    const cb = blockEl.querySelector('input[type="checkbox"][data-task-rel-utf16="' + relUTF16 + '"]');
                    if (cb) {
                        cb.checked = !!checked;
                    }
                },
                find: function(query) {
                    return recomputeFind(query, true);
                },
                findStep: function(delta) {
                    if (!activeFindQuery || findRanges.length === 0) {
                        return { current: 0, total: 0, capped: false };
                    }
                    activeFindIndex = (activeFindIndex + delta + findRanges.length) % findRanges.length;
                    return paintFindHighlights(true);
                },
                clearFind: function() {
                    activeFindQuery = '';
                    activeFindCapped = false;
                    clearFindHighlights();
                    return { current: 0, total: 0, capped: false };
                },
                getTopVisibleBlockIndex: function() {
                    return findTopVisibleBlockIndex();
                },
                tagFirstMermaidSvg: function() {
                    taggedSvgNode = root.querySelector('.sutto-mermaid-block svg');
                    return !!taggedSvgNode;
                },
                getMetrics: function() {
                    const firstText = root.children.length > 0 ? (root.children[0].textContent || '').slice(0, 80) : '';
                    const secondText = root.children.length > 1 ? (root.children[1].textContent || '').slice(0, 80) : '';
                    const currentFirstSvg = root.querySelector('.sutto-mermaid-block svg');
                    return Object.assign({}, metrics, {
                        blockCount: root.children.length,
                        firstText: firstText,
                        secondText: secondText,
                        alertCount: root.querySelectorAll('.sutto-alert').length,
                        katexCount: root.querySelectorAll('.katex').length,
                        mermaidSvgCount: root.querySelectorAll('.sutto-mermaid-block svg').length,
                        mermaidFallbackCount: root.querySelectorAll('.sutto-mermaid-block .sutto-mermaid-source').length,
                        markmapSvgCount: root.querySelectorAll('.sutto-markmap-block svg').length + (document.body.classList.contains('sutto-mindmap-active') ? document.querySelectorAll('#sutto-mindmap-root svg').length : 0),
                        markmapFallbackCount: root.querySelectorAll('.sutto-markmap-block .sutto-markmap-source').length,
                        mindMapActive: document.body.classList.contains('sutto-mindmap-active'),
                        mathFallbackCount: root.querySelectorAll('.sutto-math-inline:not([data-rendered-math-key]), .sutto-math-display:not([data-rendered-math-key]), .sutto-math-block:not([data-rendered-math-key])').length,
                        hasJavascriptHref: root.querySelectorAll('a[href^="javascript:"]').length,
                        imgTagCount: root.querySelectorAll('img').length,
                        videoTagCount: root.querySelectorAll('video').length,
                        highlightedCodeCount: root.querySelectorAll('code[data-highlighted="true"]').length,
                        taggedSvgUnchanged: taggedSvgNode !== null && taggedSvgNode === currentFirstSvg && taggedSvgNode.isConnected
                    });
                }
            };

            post({ type: 'ready' });
        })();
        </script>
        </body>
        </html>
        """
    }
}
