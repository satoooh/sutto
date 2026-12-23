import Foundation

extension PreviewShellHTML {
    static func scriptBridge() -> String {
        return """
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

            function enqueueWork(fn) {
                enhancePending += 1;
                enhanceChain = enhanceChain
                    .then(fn)
                    .catch(() => {})
                    .finally(() => {
                        enhancePending = Math.max(0, enhancePending - 1);
                    });
                return enhanceChain;
            }

            function enqueueEnhancement(nodes, opts) {
                return enqueueWork(() => enhanceExtensions(nodes, opts));
            }

            function markmapRenderOptions(mode, mapKey, extra) {
                return Object.assign({
                    mode: mode,
                    mapKey: mapKey,
                    labels: L.markmap,
                    onJumpToSource: function(lineStart, utf16Start) {
                        post({ type: 'jumpToLine', lineStart: lineStart, utf16Start: utf16Start });
                    },
                    onOpenRelativeLink: function(href) {
                        post({ type: 'openRelativeMarkdown', href: href });
                    }
                }, extra || null);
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
                        block.querySelectorAll('.sutto-markmap-block[data-markmap-tree]').forEach(n => {
                            if (!n._suttoMarkmap || n.dataset.renderedMarkmapKey !== n.dataset.markmapTree) markmapNodes.push(n);
                        });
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
                                    window.SuttoMarkmap.render(node, parsedTree, markmapRenderOptions('embedded', 'embedded:' + ord));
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
            let activeFindCapped = false;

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
                    regex = new RegExp(escapeRegExp(activeFindQuery), 'giu');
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
                    const hunks = payload.patch.hunks || [];
                    // Source positions and click generations can advance without
                    // a DOM edit. Preserve active find ranges in that case.
                    if (!payload.isFullRefresh && hunks.length === 0) {
                        return { skipped: false, domMs: performance.now() - t0, blockCount: root.childElementCount };
                    }
                    const insertedNodes = [];
                    const mediaMap = payload.mediaMap || null;
                    // Keep the original ordinal: embedded fold state is keyed by document order.
                    const previousMaps = !payload.isFullRefresh && payload.markmapEnabled && window.SuttoMarkmap
                        && hunks.some(h => h.inserted && h.inserted.some(item => item.hasMarkmap))
                        ? root.querySelectorAll('.sutto-markmap-block') : null;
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

                    if (previousMaps && previousMaps.length) {
                        root.querySelectorAll('.sutto-markmap-block').forEach((node, i) => {
                            const previous = previousMaps[i];
                            if (previous && !previous.isConnected && !node._suttoMarkmap) {
                                window.SuttoMarkmap.reuseEmbedded(previous, node, 'embedded:' + i);
                            }
                        });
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
                    return enqueueWork(async () => {
                        await loadScriptOnce('markmap', 'sutto-asset:///markmap/sutto-markmap.js');
                        if (!document.body.classList.contains('sutto-mindmap-active') || !window.SuttoMarkmap) {
                            return;
                        }
                        const treeData = typeof treePayload === 'string' ? JSON.parse(treePayload) : treePayload;
                        window.SuttoMarkmap.render(
                            mindmapRoot,
                            treeData,
                            markmapRenderOptions('wholeDoc', '__whole_doc__', { topInsetPx: headerInset })
                        );
                        metrics.markmapRenders += 1;
                    }).then(() => ({ active: true, rendered: true }));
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
        """
    }
}
