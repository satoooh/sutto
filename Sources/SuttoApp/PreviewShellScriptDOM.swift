import Foundation

extension PreviewShellHTML {
    static func scriptDOM(labelsJSON: String, headerInsetPx: Int) -> String {
        return """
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

            const L = \(labelsJSON);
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

            function escapeRegExp(s) {
                return s.replace(/[.*+?^${}()|[\\]\\\\]/g, '\\\\$&');
            }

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

            let headerInset = \(headerInsetPx);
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

            function makeCopyFeedbackButton(className, label, iconSvg, getText, resetMs, copiedHost) {
                const btn = document.createElement('button');
                btn.type = 'button';
                btn.className = className;
                btn.setAttribute('aria-label', label);
                btn.innerHTML = '<span class="sutto-copy-icon sutto-copy-icon--copy" aria-hidden="true">' + iconSvg + '</span><span class="sutto-copy-icon sutto-copy-icon--check" aria-hidden="true">' + CHECK_SVG + '</span>';
                let resetTimer = null;
                btn.addEventListener('click', function(ev) {
                    ev.preventDefault();
                    ev.stopPropagation();
                    post({ type: 'copyText', text: getText() });
                    btn.dataset.copied = 'true';
                    if (copiedHost) copiedHost.dataset.copied = 'true';
                    if (resetTimer) clearTimeout(resetTimer);
                    resetTimer = setTimeout(() => {
                        delete btn.dataset.copied;
                        if (copiedHost) delete copiedHost.dataset.copied;
                        resetTimer = null;
                    }, resetMs);
                });
                return btn;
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

                    wrap.appendChild(makeCopyFeedbackButton(
                        'sutto-copy-btn',
                        L.copyCode,
                        COPY_SVG,
                        () => codeEl.textContent || '',
                        1400,
                        wrap
                    ));
                });

                el.querySelectorAll('h1[id], h2[id], h3[id], h4[id], h5[id], h6[id]').forEach(hEl => {
                    if (hEl.querySelector('.sutto-heading-anchor')) return;
                    const slugId = hEl.getAttribute('id');
                    if (!slugId) return;
                    hEl.appendChild(makeCopyFeedbackButton(
                        'sutto-heading-anchor',
                        L.copyHeading,
                        LINK_SVG,
                        () => '#' + slugId,
                        1300,
                        null
                    ));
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
                    cb.setAttribute('aria-label', resolvedLabel || L.emptyTask);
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
                        a.setAttribute('aria-label', L.footnoteBackref + suffix);
                    }
                });

                el.querySelectorAll('details.sutto-frontmatter').forEach(d => {
                    const hasTitle = d.dataset.fmHasTitle === 'true';
                    const count = parseInt(d.dataset.fmCount || '0', 10);
                    if (!hasTitle) {
                        const titleEl = d.querySelector('.sutto-frontmatter-title');
                        if (titleEl) titleEl.textContent = L.frontmatterTitle;
                    }
                    const countEl = d.querySelector('.sutto-frontmatter-count');
                    if (countEl && count > 0) {
                        countEl.textContent = count === 1
                            ? L.frontmatterOneProp
                            : L.frontmatterManyProps.replace('%d', String(count));
                    }
                });
            }

            const assetPromises = {};
            function loadScriptOnce(name, url, trackExtension = true) {
                if (assetPromises[name]) return assetPromises[name];
                assetPromises[name] = new Promise((resolve, reject) => {
                    const s = document.createElement('script');
                    s.src = url;
                    s.onload = () => {
                        if (trackExtension) {
                            if (!metrics.loadedExtensions.includes(name)) metrics.loadedExtensions.push(name);
                        } else if (name === 'highlight') {
                            metrics.codeHighlightLoaded = true;
                        }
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
                loadScriptOnce('highlight', 'sutto-asset:///highlight/sutto-highlight.js', false).then(async () => {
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

            function mountVideoFigure(target, url, caption) {
                const fallbackClone = target.cloneNode(true);
                const soleInParagraph = isSoleMeaningfulChild(target, target.parentElement);
                const fig = document.createElement('figure');
                fig.className = 'sutto-media-figure';
                const vid = document.createElement('video');
                vid.className = 'sutto-media-video';
                vid.controls = true;
                vid.playsInline = true;
                vid.preload = 'metadata';
                vid.src = url;
                vid.onerror = function() {
                    if (fig.parentNode) fig.parentNode.replaceChild(fallbackClone, fig);
                };
                fig.appendChild(vid);
                if (caption) {
                    const cap = document.createElement('figcaption');
                    cap.className = 'sutto-media-caption';
                    cap.textContent = caption;
                    fig.appendChild(cap);
                }
                if (soleInParagraph && target.parentElement && target.parentElement.parentNode) {
                    target.parentElement.parentNode.replaceChild(fig, target.parentElement);
                } else if (target.parentNode) {
                    target.parentNode.replaceChild(fig, target);
                }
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
                            btn.textContent = L.allowRemoteMedia;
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
                    if (entry.kind === 'video') {
                        mountVideoFigure(ph, entry.url, altText);
                        return;
                    }

                    const fallbackClone = ph.cloneNode(true);
                    const soleInParagraph = isSoleMeaningfulChild(ph, ph.parentElement);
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

                    if (entry.kind === 'video') {
                        mountVideoFigure(span, entry.url, span.textContent || rawHref);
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
        """
    }
}
