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
        languageCode: String = "ja",
        copyCodeLabel: String = "Copy code",
        copyHeadingLabel: String = "Copy heading link"
    ) -> String {
        let csp = PreviewSecurityPolicy.contentSecurityPolicy(nonce: nonce)
        let theme = isDark ? "dark" : "light"
        let safeLang = languageCode.lowercased().hasPrefix("ja") ? "ja" : "en"
        let encodedCopyLabel = jsonStringLiteral(copyCodeLabel, fallback: "\"Copy code\"")
        let encodedCopyHeadingLabel = jsonStringLiteral(copyHeadingLabel, fallback: "\"Copy heading link\"")
        return """
        <!DOCTYPE html>
        <html lang="\(safeLang)" data-theme="\(theme)">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(csp)">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>Sutto Preview</title>
        <style>
        :root {
            --bg: #ffffff;
            --surface: #f6f7f9;
            --surface-hover: #eef0f4;
            --fg: #18191c;
            --muted: #5a606b;
            --border: rgba(15, 23, 42, 0.09);
            --border-strong: rgba(15, 23, 42, 0.14);
            --code-bg: #f4f5f7;
            --quote-border: rgba(15, 23, 42, 0.18);
            --link: #0969da;
            --link-hover-bg: rgba(9, 105, 218, 0.07);
            --checkbox-tick: #ffffff;
            --alert-note: #0969da;
            --alert-tip: #1a7f37;
            --alert-important: #8250df;
            --alert-warning: #9a6700;
            --alert-caution: #cf222e;
            --ease-out: cubic-bezier(0.23, 1, 0.32, 1);
            --ease-in-out: cubic-bezier(0.77, 0, 0.175, 1);
            --font-scale: \(String(format: "%.3f", zoomScale));
        }
        :root[data-theme="dark"] {
            --bg: #1c1d20;
            --surface: #25272b;
            --surface-hover: #2d3036;
            --fg: #eceef2;
            --muted: #a1a6b2;
            --border: rgba(255, 255, 255, 0.09);
            --border-strong: rgba(255, 255, 255, 0.15);
            --code-bg: #24262b;
            --quote-border: rgba(255, 255, 255, 0.20);
            --link: #58a6ff;
            --link-hover-bg: rgba(88, 166, 255, 0.11);
            --checkbox-tick: #111317;
            --alert-note: #58a6ff;
            --alert-tip: #3fb950;
            --alert-important: #a371f7;
            --alert-warning: #d29922;
            --alert-caution: #f85149;
        }
        * { box-sizing: border-box; }
        html, body {
            margin: 0;
            padding: 0;
            background: var(--bg);
            color: var(--fg);
            font-family: -apple-system, BlinkMacSystemFont, "Hiragino Sans", "Hiragino Kaku Gothic ProN", "Yu Gothic", sans-serif;
            font-size: calc(15.5px * var(--font-scale));
            line-height: 1.78;
            -webkit-font-smoothing: antialiased;
            text-rendering: optimizeLegibility;
            user-select: text;
            -webkit-user-select: text;
        }
        #sutto-root {
            max-width: 40em;
            margin: 0 auto;
            padding: 30px 30px 96px 30px;
            text-align: left;
            overflow-wrap: break-word;
            word-break: normal;
        }
        .sutto-block > :first-child { margin-top: 0; }
        .sutto-block > :last-child { margin-bottom: 0; }
        .sutto-block { margin: 0 0 1.05em 0; }
        h1, h2, h3, h4, h5, h6 {
            position: relative;
            line-height: 1.32;
            font-weight: 650;
            font-feature-settings: "palt" 1;
            margin: 1.45em 0 0.55em 0;
            scroll-margin-top: 28px;
            transition: background-color 700ms var(--ease-out);
        }
        h3, h4, h5, h6 { border-radius: 6px; }
        .sutto-block:first-child h1,
        .sutto-block:first-child h2 { margin-top: 0; }
        h1 { font-size: 1.82em; letter-spacing: -0.022em; padding-bottom: 0.28em; border-bottom: 1px solid var(--border); }
        h2 { font-size: 1.40em; letter-spacing: -0.016em; padding-bottom: 0.22em; border-bottom: 1px solid var(--border); }
        h3 { font-size: 1.16em; letter-spacing: -0.010em; }
        h4 { font-size: 1.03em; }
        .sutto-anchor-flash {
            background-color: var(--link-hover-bg);
        }
        .sutto-heading-anchor {
            position: absolute;
            left: -26px;
            top: 0.14em;
            display: inline-flex;
            align-items: center;
            justify-content: center;
            width: 22px;
            height: 22px;
            padding: 0;
            border: none;
            border-radius: 5px;
            background: transparent;
            color: var(--muted);
            cursor: pointer;
            opacity: 0;
            transform: scale(0.95);
            transition: opacity 150ms var(--ease-out), transform 150ms var(--ease-out), background-color 140ms ease, color 140ms ease;
            user-select: none;
            -webkit-user-select: none;
        }
        @media (hover: hover) and (pointer: fine) {
            :is(h1, h2, h3, h4, h5, h6):hover > .sutto-heading-anchor,
            .sutto-heading-anchor:focus-visible {
                opacity: 0.68;
                transform: scale(1);
            }
            :is(h1, h2, h3, h4, h5, h6):hover > .sutto-heading-anchor:hover,
            .sutto-heading-anchor:hover {
                opacity: 1;
                background: var(--surface-hover);
                color: var(--fg);
            }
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
            text-decoration-color: transparent;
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
            font-size: 0.86em;
            background: var(--code-bg);
            border: 1px solid var(--border);
            padding: 0.12em 0.38em;
            border-radius: 5px;
        }
        .sutto-code-wrap {
            position: relative;
        }
        .sutto-code-wrap.has-lang pre {
            padding-top: 30px;
        }
        pre {
            position: relative;
            background: var(--code-bg);
            border: 1px solid var(--border);
            padding: 13px 44px 13px 16px;
            border-radius: 9px;
            overflow-x: auto;
            line-height: 1.56;
            margin: 0;
        }
        pre code {
            background: transparent;
            border: none;
            padding: 0;
            font-size: 0.85em;
        }
        .sutto-code-wrap[data-lang]::before {
            content: attr(data-lang);
            position: absolute;
            top: 9px;
            right: 12px;
            z-index: 1;
            max-width: 140px;
            overflow: hidden;
            text-overflow: ellipsis;
            white-space: nowrap;
            font-family: ui-monospace, SFMono-Regular, "SF Mono", Menlo, Monaco, monospace;
            font-size: 10.5px;
            font-weight: 550;
            letter-spacing: 0.05em;
            text-transform: uppercase;
            color: var(--muted);
            opacity: 0.65;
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
            padding: 0.18em 0 0.18em 1.05em;
            border-left: 3px solid var(--quote-border);
            color: var(--muted);
        }
        blockquote > p + p { margin-top: 0.65em; }
        ul, ol { margin: 0; padding-left: 1.55em; }
        li + li { margin-top: 0.28em; }
        li.task-list-item { list-style: none; margin-left: -1.45em; }
        li.task-list-item input[type="checkbox"] {
            -webkit-appearance: none;
            appearance: none;
            position: relative;
            display: inline-block;
            width: 0.96em;
            height: 0.96em;
            margin: 0 0.52em 0 0;
            vertical-align: -0.14em;
            border: 1.4px solid var(--muted);
            border-radius: 4px;
            background: var(--bg);
            opacity: 1;
        }
        li.task-list-item input[type="checkbox"]:checked {
            background: var(--link);
            border-color: var(--link);
        }
        li.task-list-item input[type="checkbox"]:checked::after {
            content: "";
            position: absolute;
            left: 0.28em;
            top: 0.10em;
            width: 0.26em;
            height: 0.50em;
            border: solid var(--checkbox-tick);
            border-width: 0 1.7px 1.7px 0;
            transform: rotate(45deg);
        }
        hr { border: none; border-top: 1px solid var(--border); margin: 1.6em 0; }
        .sutto-table-wrap {
            overflow-x: auto;
            border: 1px solid var(--border);
            border-radius: 9px;
            background: var(--bg);
        }
        table {
            border-collapse: collapse;
            width: 100%;
            font-size: 0.92em;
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
            align-items: baseline;
            gap: 0.45em;
            padding: 0.25em 0.62em;
            border: 1px dashed var(--border-strong);
            border-radius: 7px;
            background: var(--surface);
            font-size: 0.87em;
            color: var(--muted);
            max-width: 100%;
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
        .sutto-alert {
            --alert-accent: var(--alert-note);
            position: relative;
            overflow: hidden;
            padding: 0.82em 1.05em 0.82em 1.2em;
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
            width: 3.5px;
            background: var(--alert-accent);
        }
        .sutto-alert-title {
            display: flex;
            align-items: center;
            gap: 0.42em;
            font-weight: 650;
            font-size: 0.94em;
            margin-bottom: 0.35em;
            color: var(--alert-accent);
        }
        .sutto-alert-icon {
            width: 15px;
            height: 15px;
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
            border-radius: 10px;
            padding: 18px 16px;
        }
        .sutto-mermaid-block:has(.sutto-mermaid-source) {
            background: transparent;
            border: none;
            padding: 0;
            text-align: left;
        }
        .sutto-mermaid-block svg { max-width: 100%; height: auto; display: inline-block; vertical-align: middle; }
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
            .sutto-ext-icon {
                transform: none !important;
                filter: none !important;
            }
        }
        </style>
        </head>
        <body>
        <main id="sutto-root"></main>
        <script nonce="\(nonce)">
        (function() {
            const root = document.getElementById('sutto-root');
            let isProgrammaticScroll = false;
            let currentGeneration = 0;
            const metrics = {
                patchCount: 0,
                loadedExtensions: [],
                mathRenders: 0,
                mermaidRenders: 0
            };

            const COPY_LABEL = \(encodedCopyLabel);
            const COPY_HEADING_LABEL = \(encodedCopyHeadingLabel);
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

            function notifyManualScroll() {
                isProgrammaticScroll = false;
                post({ type: 'userScroll', topBlockIndex: findTopVisibleBlockIndex() });
            }

            window.addEventListener('wheel', notifyManualScroll, { passive: true });
            window.addEventListener('touchstart', notifyManualScroll, { passive: true });
            window.addEventListener('pointerdown', notifyManualScroll, { passive: true });
            window.addEventListener('scroll', function() {
                if (isProgrammaticScroll) {
                    isProgrammaticScroll = false;
                    return;
                }
                post({ type: 'userScroll', topBlockIndex: findTopVisibleBlockIndex() });
            }, { passive: true });

            function findTopVisibleBlockIndex() {
                const children = root.children;
                const scrollY = window.scrollY + 12;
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
                    if (preEl.classList.contains('sutto-mermaid-source') || preEl.classList.contains('sutto-math-source')) return;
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
                    || h.indexOf('sutto-image-badge') !== -1)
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
                        background: '#25272b',
                        primaryColor: '#2d3038',
                        primaryTextColor: '#eceef2',
                        primaryBorderColor: '#4b5263',
                        lineColor: '#8b95a7',
                        secondaryColor: '#25272b',
                        tertiaryColor: '#1c1d20',
                        edgeLabelBackground: '#25272b',
                        fontFamily: '-apple-system, BlinkMacSystemFont, "Hiragino Sans", sans-serif',
                        fontSize: '13.5px'
                    } : {
                        background: '#f6f7f9',
                        primaryColor: '#ffffff',
                        primaryTextColor: '#18191c',
                        primaryBorderColor: '#cbd5e1',
                        lineColor: '#64748b',
                        secondaryColor: '#f1f5f9',
                        tertiaryColor: '#f8fafc',
                        edgeLabelBackground: '#f6f7f9',
                        fontFamily: '-apple-system, BlinkMacSystemFont, "Hiragino Sans", sans-serif',
                        fontSize: '13.5px'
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
                enhanceChain = enhanceChain.then(() => enhanceExtensions(nodes, opts)).catch(() => {});
                return enhanceChain;
            }

            async function enhanceExtensions(nodes, opts) {
                const mathNodes = [];
                const mermaidNodes = [];
                for (const block of nodes) {
                    if (!block.isConnected) continue;
                    if (opts.texMathEnabled) {
                        block.querySelectorAll('.sutto-math-inline, .sutto-math-display, .sutto-math-block').forEach(n => mathNodes.push(n));
                    }
                    if (opts.mermaidEnabled) {
                        block.querySelectorAll('.sutto-mermaid-block').forEach(n => mermaidNodes.push(n));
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

                    if (payload.isFullRefresh) {
                        root.textContent = '';
                    }

                    const insertedNodes = [];
                    const hunks = patch.hunks || [];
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
                                insertedNodes.push(el);
                                frag.appendChild(el);
                            }
                            root.insertBefore(frag, refNode);
                        }
                    }

                    metrics.patchCount += 1;
                    const domMs = performance.now() - t0;

                    if ((payload.texMathEnabled || payload.mermaidEnabled) && insertedNodes.length > 0) {
                        enqueueEnhancement(insertedNodes, {
                            texMathEnabled: !!payload.texMathEnabled,
                            mermaidEnabled: !!payload.mermaidEnabled
                        });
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
                    const targetY = Math.max(0, el.offsetTop + el.offsetHeight * fraction - 24);
                    if (Math.abs(window.scrollY - targetY) < 1) return;
                    isProgrammaticScroll = true;
                    window.scrollTo({ top: targetY, behavior: 'instant' });
                },
                scrollToFragment: function(fragmentId) {
                    if (!fragmentId || fragmentId === 'sutto-root') return false;
                    const isHeading = el => el && root.contains(el) && /^H[1-6]$/.test(el.tagName);
                    let el = document.getElementById(fragmentId);
                    if (!isHeading(el)) {
                        el = document.getElementById(String(fragmentId).toLowerCase());
                    }
                    if (!isHeading(el)) return false;
                    const reduceMotion = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
                    el.scrollIntoView({ behavior: reduceMotion ? 'instant' : 'smooth', block: 'start' });
                    el.classList.add('sutto-anchor-flash');
                    setTimeout(() => el.classList.remove('sutto-anchor-flash'), 750);
                    return true;
                },
                setTheme: function(theme, opts) {
                    const prev = document.documentElement.getAttribute('data-theme');
                    document.documentElement.setAttribute('data-theme', theme);
                    if (prev !== theme && opts && opts.mermaidEnabled) {
                        const allBlocks = Array.from(root.children);
                        enqueueEnhancement(allBlocks, { texMathEnabled: false, mermaidEnabled: true });
                    }
                },
                setZoom: function(scale) {
                    document.documentElement.style.setProperty('--font-scale', String(scale));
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
                        mathFallbackCount: root.querySelectorAll('.sutto-math-inline:not([data-rendered-math-key]), .sutto-math-display:not([data-rendered-math-key]), .sutto-math-block:not([data-rendered-math-key])').length,
                        hasJavascriptHref: root.querySelectorAll('a[href^="javascript:"]').length,
                        imgTagCount: root.querySelectorAll('img').length,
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
