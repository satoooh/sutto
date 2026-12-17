import Foundation

extension PreviewShellHTML {
    static func stylesheet(accentHex: String, headerInsetPx: Int, zoomScale: Double) -> String {
        let scaleStr = String(format: "%.3f", zoomScale)
        return """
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
            --accent: \(accentHex);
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
            --header-inset: \(headerInsetPx)px;
            --ease-out: cubic-bezier(0.23, 1, 0.32, 1);
            --ease-in-out: cubic-bezier(0.77, 0, 0.175, 1);
            --font-scale: \(scaleStr);
        }
        @media screen {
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
        }
        @media (prefers-contrast: more) {
            :root {
                --muted: #424247;
                --border: rgba(0, 0, 0, 0.26);
                --border-strong: rgba(0, 0, 0, 0.38);
                --quote-border: rgba(0, 0, 0, 0.42);
            }
        }
        @media screen and (prefers-contrast: more) {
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
            :root {
                --muted: #555558 !important;
                --border: rgba(0, 0, 0, 0.14) !important;
                --border-strong: rgba(0, 0, 0, 0.24) !important;
                --quote-border: rgba(0, 0, 0, 0.24) !important;
                --link: #0055aa !important;
                --mm-root-border: rgba(0, 0, 0, 0.18) !important;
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
        """
    }
}
