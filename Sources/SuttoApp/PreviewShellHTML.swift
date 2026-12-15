import Foundation
import SuttoCore

public enum PreviewShellHTML {
    public static func makeShell(nonce: String, isDark: Bool, zoomScale: Double) -> String {
        let csp = PreviewSecurityPolicy.contentSecurityPolicy(nonce: nonce)
        let theme = isDark ? "dark" : "light"
        return """
        <!DOCTYPE html>
        <html lang="ja" data-theme="\(theme)">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(csp)">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>Sutto Preview</title>
        <style>
        :root {
            --bg: #ffffff;
            --fg: #1d1f23;
            --muted: #5c6370;
            --border: #e2e5ea;
            --code-bg: #f4f6f8;
            --quote-border: #c9d1dc;
            --link: #0969da;
            --alert-note: #0969da;
            --alert-tip: #1a7f37;
            --alert-important: #8250df;
            --alert-warning: #9a6700;
            --alert-caution: #cf222e;
            --font-scale: \(String(format: "%.3f", zoomScale));
        }
        :root[data-theme="dark"] {
            --bg: #1e1f22;
            --fg: #e6e8ec;
            --muted: #9aa2b1;
            --border: #343842;
            --code-bg: #272930;
            --quote-border: #4b5262;
            --link: #58a6ff;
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
            font-size: calc(16px * var(--font-scale));
            line-height: 1.78;
            -webkit-font-smoothing: antialiased;
            text-rendering: optimizeLegibility;
            user-select: text;
            -webkit-user-select: text;
        }
        #sutto-root {
            max-width: 40em;
            margin: 0 auto;
            padding: 32px 28px 96px 28px;
            text-align: left;
            overflow-wrap: break-word;
            word-break: normal;
        }
        .sutto-block > :first-child { margin-top: 0; }
        .sutto-block > :last-child { margin-bottom: 0; }
        .sutto-block { margin: 0 0 1.05em 0; }
        h1, h2, h3, h4, h5, h6 {
            line-height: 1.35;
            font-weight: 650;
            margin: 1.4em 0 0.5em 0;
        }
        .sutto-block:first-child h1,
        .sutto-block:first-child h2 { margin-top: 0; }
        h1 { font-size: 1.85em; padding-bottom: 0.28em; border-bottom: 1px solid var(--border); }
        h2 { font-size: 1.45em; padding-bottom: 0.22em; border-bottom: 1px solid var(--border); }
        h3 { font-size: 1.2em; }
        h4 { font-size: 1.05em; }
        p { margin: 0; }
        a { color: var(--link); text-decoration: none; }
        a:hover { text-decoration: underline; }
        .sutto-disabled-link { color: var(--muted); text-decoration: underline dotted; }
        code {
            font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, monospace;
            font-size: 0.88em;
            background: var(--code-bg);
            padding: 0.14em 0.36em;
            border-radius: 4px;
        }
        pre {
            background: var(--code-bg);
            padding: 14px 16px;
            border-radius: 8px;
            overflow-x: auto;
            line-height: 1.52;
            margin: 0;
        }
        pre code {
            background: transparent;
            padding: 0;
            font-size: 0.86em;
        }
        blockquote {
            margin: 0;
            padding: 0.1em 0 0.1em 1em;
            border-left: 3px solid var(--quote-border);
            color: var(--muted);
        }
        blockquote > p + p { margin-top: 0.7em; }
        ul, ol { margin: 0; padding-left: 1.6em; }
        li + li { margin-top: 0.25em; }
        li.task-list-item { list-style: none; margin-left: -1.35em; }
        li.task-list-item input[type="checkbox"] { margin-right: 0.45em; vertical-align: middle; }
        hr { border: none; border-top: 1px solid var(--border); margin: 1.6em 0; }
        .sutto-table-wrap { overflow-x: auto; }
        table { border-collapse: collapse; width: 100%; font-size: 0.94em; }
        th, td { border: 1px solid var(--border); padding: 7px 11px; }
        th { background: var(--code-bg); font-weight: 600; }
        .sutto-image-placeholder {
            display: inline-flex;
            align-items: baseline;
            gap: 0.45em;
            padding: 0.2em 0.55em;
            border: 1px dashed var(--border);
            border-radius: 6px;
            background: var(--code-bg);
            font-size: 0.88em;
            color: var(--muted);
            max-width: 100%;
        }
        .sutto-image-badge {
            font-size: 0.78em;
            font-weight: 600;
            text-transform: uppercase;
            letter-spacing: 0.04em;
            color: var(--fg);
        }
        .sutto-image-alt { color: var(--fg); }
        .sutto-image-src {
            font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
            font-size: 0.85em;
            word-break: break-all;
        }
        .sutto-alert {
            padding: 0.75em 1em;
            border-left: 4px solid var(--alert-note);
            background: var(--code-bg);
            border-radius: 0 6px 6px 0;
        }
        .sutto-alert-title { font-weight: 650; margin-bottom: 0.35em; color: var(--alert-note); }
        .sutto-alert-tip { border-left-color: var(--alert-tip); }
        .sutto-alert-tip .sutto-alert-title { color: var(--alert-tip); }
        .sutto-alert-important { border-left-color: var(--alert-important); }
        .sutto-alert-important .sutto-alert-title { color: var(--alert-important); }
        .sutto-alert-warning { border-left-color: var(--alert-warning); }
        .sutto-alert-warning .sutto-alert-title { color: var(--alert-warning); }
        .sutto-alert-caution { border-left-color: var(--alert-caution); }
        .sutto-alert-caution .sutto-alert-title { color: var(--alert-caution); }
        .sutto-math-block { overflow-x: auto; padding: 0.4em 0; text-align: center; }
        .sutto-math-source { text-align: left; }
        .sutto-math-inline:not([data-rendered-math-key]) {
            font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, monospace;
            font-size: 0.88em;
            background: var(--code-bg);
            padding: 0.1em 0.3em;
            border-radius: 4px;
        }
        .sutto-math-inline:not([data-rendered-math-key])::before { content: "$"; color: var(--muted); }
        .sutto-math-inline:not([data-rendered-math-key])::after { content: "$"; color: var(--muted); }
        .sutto-math-display:not([data-rendered-math-key]) {
            display: block;
            font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, monospace;
            font-size: 0.88em;
            background: var(--code-bg);
            padding: 0.5em 0.8em;
            border-radius: 6px;
            white-space: pre-wrap;
        }
        .sutto-mermaid-block { overflow-x: auto; text-align: center; }
        .sutto-mermaid-block svg { max-width: 100%; height: auto; }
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

            function createBlockElement(item) {
                const el = document.createElement('div');
                el.className = 'sutto-block';
                el.dataset.hash = item.contentHash;
                el.innerHTML = item.html;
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
            let mermaidInitializedTheme = null;
            let mermaidRenderSeq = 0;
            let enhanceChain = Promise.resolve();
            let taggedSvgNode = null;

            function isNearViewport(el) {
                const rect = el.getBoundingClientRect();
                return rect.bottom >= -200 && rect.top <= window.innerHeight + 400;
            }

            function namespaceSvgIds(svgText, suffix) {
                const idMap = new Map();
                const idPattern = /\\bid="([^"]+)"/g;
                let m;
                while ((m = idPattern.exec(svgText)) !== null) {
                    const oldId = m[1];
                    if (!idMap.has(oldId)) {
                        idMap.set(oldId, oldId + '-' + suffix);
                    }
                }
                if (idMap.size === 0) return svgText;
                let out = svgText;
                for (const [oldId, newId] of idMap.entries()) {
                    const esc = oldId.replace(/[.*+?^${}()|[\\]\\\\]/g, '\\\\$&');
                    out = out.replace(new RegExp('id="' + esc + '"', 'g'), 'id="' + newId + '"');
                    out = out.replace(new RegExp('url\\\\(#' + esc + '\\\\)', 'g'), 'url(#' + newId + ')');
                    out = out.replace(new RegExp('href="#' + esc + '"', 'g'), 'href="#' + newId + '"');
                }
                return out;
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
                                const mermaidTheme = currentTheme === 'dark' ? 'dark' : 'default';
                                if (mermaidInitializedTheme !== mermaidTheme) {
                                    window.mermaid.initialize({
                                        startOnLoad: false,
                                        securityLevel: 'strict',
                                        htmlLabels: false,
                                        flowchart: { htmlLabels: false },
                                        theme: mermaidTheme,
                                        maxTextSize: 65536
                                    });
                                    mermaidInitializedTheme = mermaidTheme;
                                }
                                const codeEl = node.querySelector('.sutto-mermaid-source code');
                                const rawSource = node.dataset.rawMermaid || (codeEl ? codeEl.textContent : '') || '';
                                node.dataset.rawMermaid = rawSource;
                                if (!rawSource || rawSource.length > 65536) continue;
                                const cacheKey = mermaidTheme + ':' + rawSource;
                                if (node.dataset.renderedMermaidKey === cacheKey) continue;
                                const cachedSvg = mermaidCache.get(cacheKey);
                                if (cachedSvg) {
                                    if ((document.documentElement.getAttribute('data-theme') || 'light') !== currentTheme) continue;
                                    const uniqueSuffix = 'c' + (++mermaidRenderSeq);
                                    node.innerHTML = namespaceSvgIds(cachedSvg, uniqueSuffix);
                                    node.dataset.renderedMermaidKey = cacheKey;
                                    continue;
                                }
                                const id = 'sutto-mmd-' + (++mermaidRenderSeq);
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
                                    if (orphan) orphan.remove();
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
