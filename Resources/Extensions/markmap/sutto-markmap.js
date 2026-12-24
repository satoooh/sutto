(function(global) {
  'use strict';

  var SVG_NS = 'http://www.w3.org/2000/svg';
  var BRANCH_COUNT = 8;

  var DEFAULT_LABELS = {
    fit: 'Fit to view',
    zoomIn: 'Zoom in',
    zoomOut: 'Zoom out',
    expandAll: 'Expand all',
    collapseAll: 'Collapse all',
    toggleLayout: 'Switch layout'
  };

  var ICON_FIT = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M2.5 5.5V3a.5.5 0 0 1 .5-.5h2.5M10.5 2.5H13a.5.5 0 0 1 .5.5v2.5M13.5 10.5V13a.5.5 0 0 1-.5.5h-2.5M5.5 13.5H3a.5.5 0 0 1-.5-.5v-2.5"/><rect x="5.5" y="5.5" width="5" height="5" rx="1"/></svg>';
  var ICON_ZOOM_OUT = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><path d="M3.5 8h9"/></svg>';
  var ICON_ZOOM_IN = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><path d="M8 3.5v9M3.5 8h9"/></svg>';
  var ICON_EXPAND = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3 4.5h10M3 8h6M3 11.5h10M11 6.5 13 8l-2 1.5"/></svg>';
  var ICON_COLLAPSE = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3 4.5h10M3 8h6M3 11.5h10M13 6.5 11 8l2 1.5"/></svg>';
  var ICON_LAYOUT = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><rect x="6.5" y="6.25" width="3" height="3.5" rx="0.75"/><path d="M9.5 8h4M2.5 8h4M11.5 4.25h2v7.5h-2M4.5 4.25h-2v7.5h2"/></svg>';

  var foldStates = new Map();
  var activeInstances = new Set();
  var printWired = false;
  var measureCtx = null;
  var widthCache = new Map();

  function getMeasureContext() {
    if (measureCtx !== null) return measureCtx;
    if (typeof document !== 'undefined' && typeof document.createElement === 'function') {
      try {
        var canvas = document.createElement('canvas');
        if (canvas && typeof canvas.getContext === 'function') {
          measureCtx = canvas.getContext('2d') || false;
          return measureCtx;
        }
      } catch (_) {}
    }
    measureCtx = false;
    return measureCtx;
  }

  function fontSpecFor(depth, kind) {
    if (kind === 'code') {
      var codeSize = depth === 0 ? 13 : (depth === 1 ? 12 : 11.5);
      return '400 ' + codeSize + 'px ui-monospace, SFMono-Regular, "SF Mono", Menlo, monospace';
    }
    if (kind === 'badge') {
      return '600 10.5px -apple-system, BlinkMacSystemFont, "Hiragino Sans", sans-serif';
    }
    var size = depth === 0 ? 15 : (depth === 1 ? 13.5 : 13);
    var weight = (depth === 0 || depth === 1 || kind === 'strong') ? 600 : 400;
    var style = kind === 'emphasis' ? 'italic ' : '';
    return style + weight + ' ' + size + 'px -apple-system, BlinkMacSystemFont, "Hiragino Sans", "Hiragino Kaku Gothic ProN", sans-serif';
  }

  function isWideChar(code) {
    return (code >= 0x1100 && code <= 0x11FF)
      || (code >= 0x2E80 && code <= 0x9FFF)
      || (code >= 0xAC00 && code <= 0xD7AF)
      || (code >= 0xF900 && code <= 0xFAFF)
      || (code >= 0xFE30 && code <= 0xFE6F)
      || (code >= 0xFF01 && code <= 0xFF60)
      || (code >= 0xFFE0 && code <= 0xFFE6)
      || code >= 0x20000;
  }

  function estimateTextWidth(text, fontSpec) {
    if (!text) return 0;
    var pxMatch = fontSpec.match(/(\d+(?:\.\d+)?)px/);
    var px = pxMatch ? parseFloat(pxMatch[1]) : 13;
    var isMono = fontSpec.indexOf('monospace') !== -1;
    var isBold = fontSpec.indexOf('600 ') !== -1;
    var w = 0;
    for (var i = 0; i < text.length; i++) {
      var code = text.charCodeAt(i);
      if (code >= 0xD800 && code <= 0xDBFF && i + 1 < text.length) {
        w += px * 1.05;
        i += 1;
        continue;
      }
      if (isWideChar(code)) {
        w += px * 1.0;
      } else if (isMono) {
        w += px * 0.61;
      } else if (code === 32) {
        w += px * 0.28;
      } else if ('ijlI|!.,:;\'"`'.indexOf(text[i]) !== -1) {
        w += px * 0.30;
      } else if ('mwMW@%&'.indexOf(text[i]) !== -1) {
        w += px * 0.86;
      } else {
        w += px * (isBold ? 0.59 : 0.55);
      }
    }
    return w;
  }

  function measureTextWidth(text, fontSpec) {
    if (!text) return 0;
    var key = fontSpec + '\0' + text;
    var cached = widthCache.get(key);
    if (cached !== undefined) return cached;
    var ctx = getMeasureContext();
    var w;
    if (ctx) {
      ctx.font = fontSpec;
      w = ctx.measureText(text).width;
    } else {
      w = estimateTextWidth(text, fontSpec);
    }
    if (widthCache.size > 4096) widthCache.clear();
    widthCache.set(key, w);
    return w;
  }

  function isSafeHref(raw) {
    if (typeof raw !== 'string') return false;
    var trimmed = raw.trim();
    if (!trimmed) return false;
    for (var i = 0; i < trimmed.length; i++) {
      var code = trimmed.charCodeAt(i);
      if (code < 0x20 || code === 0x7F) return false;
    }
    if (trimmed[0] === '#') return trimmed.length > 1;
    var colonIdx = -1;
    for (var j = 0; j < trimmed.length; j++) {
      var ch = trimmed[j];
      if (ch === ':') { colonIdx = j; break; }
      if (ch === '/' || ch === '?' || ch === '#') break;
    }
    if (colonIdx !== -1) {
      var lower = trimmed.slice(0, colonIdx).toLowerCase();
      return lower === 'http' || lower === 'https';
    }
    var pathOnly = trimmed.split('#')[0].split('?')[0].toLowerCase();
    return !pathOnly.startsWith('/') && (pathOnly.endsWith('.md') || pathOnly.endsWith('.markdown'));
  }

  function segmentTextForWrap(str) {
    var parts = [];
    var buf = '';
    for (var i = 0; i < str.length; i++) {
      var ch = str[i];
      var code = str.charCodeAt(i);
      if (code >= 0xD800 && code <= 0xDBFF && i + 1 < str.length) {
        if (buf) { parts.push(buf); buf = ''; }
        parts.push(str.slice(i, i + 2));
        i += 1;
        continue;
      }
      if (ch === ' ' || ch === '\t') {
        if (buf) { parts.push(buf); buf = ''; }
        parts.push(' ');
      } else if (isWideChar(code)) {
        if (buf) { parts.push(buf); buf = ''; }
        parts.push(ch);
      } else {
        buf += ch;
      }
    }
    if (buf) parts.push(buf);
    return parts;
  }

  function wrapNodeTokens(node, maxContentWidth) {
    var depth = node.depth || 0;
    var tokens = Array.isArray(node.tokens) && node.tokens.length > 0
      ? node.tokens
      : [{ kind: 'text', text: String(node.title || '') }];

    var pieces = [];
    for (var i = 0; i < tokens.length; i++) {
      var tok = tokens[i];
      var kind = tok.kind || 'text';
      if (kind === 'code') {
        var codeText = String(tok.text || '');
        var codeFont = fontSpecFor(depth, 'code');
        var codeTextW = measureTextWidth(codeText, codeFont);
        pieces.push({
          kind: 'code',
          text: codeText,
          font: codeFont,
          textW: codeTextW,
          w: codeTextW + 10,
          isSpace: false
        });
      } else if (kind === 'link') {
        var label = String(tok.label || '');
        var href = String(tok.url || '');
        var linkSafe = isSafeHref(href);
        var linkKind = linkSafe ? 'link' : 'text';
        var linkFont = fontSpecFor(depth, linkKind);
        var segs = segmentTextForWrap(label);
        for (var s = 0; s < segs.length; s++) {
          var seg = segs[s];
          pieces.push({
            kind: linkKind,
            text: seg,
            url: linkSafe ? href : null,
            font: linkFont,
            w: measureTextWidth(seg, linkFont),
            isSpace: seg === ' '
          });
        }
      } else {
        var txt = String(tok.text || '');
        var f = fontSpecFor(depth, kind);
        var segments = segmentTextForWrap(txt);
        for (var k = 0; k < segments.length; k++) {
          var sg = segments[k];
          pieces.push({
            kind: kind,
            text: sg,
            font: f,
            w: measureTextWidth(sg, f),
            isSpace: sg === ' '
          });
        }
      }
    }

    var lines = [];
    var curRuns = [];
    var curW = 0;

    function pushLine() {
      while (curRuns.length > 0 && curRuns[curRuns.length - 1].isSpace) {
        var popped = curRuns.pop();
        curW -= popped.w;
      }
      var merged = [];
      for (var r = 0; r < curRuns.length; r++) {
        var run = curRuns[r];
        var prev = merged.length > 0 ? merged[merged.length - 1] : null;
        if (prev && prev.kind === run.kind && prev.url === run.url && prev.kind !== 'code') {
          prev.text += run.text;
          prev.w += run.w;
        } else {
          merged.push({
            kind: run.kind,
            text: run.text,
            url: run.url || null,
            font: run.font,
            textW: run.textW || run.w,
            w: run.w
          });
        }
      }
      lines.push({ runs: merged, width: Math.max(0, curW) });
      curRuns = [];
      curW = 0;
    }

    for (var p = 0; p < pieces.length; p++) {
      var piece = pieces[p];
      if (piece.isSpace && curRuns.length === 0) continue;
      if (curRuns.length > 0 && curW + piece.w > maxContentWidth && !piece.isSpace) {
        pushLine();
      }
      if (piece.isSpace && curRuns.length === 0) continue;
      curRuns.push(piece);
      curW += piece.w;
    }
    if (curRuns.length > 0 || lines.length === 0) {
      pushLine();
    }

    var maxLineW = 0;
    for (var l = 0; l < lines.length; l++) {
      if (lines[l].width > maxLineW) maxLineW = lines[l].width;
    }
    return { lines: lines, contentWidth: Math.max(18, maxLineW) };
  }

  function countDescendants(node) {
    if (!node.children || node.children.length === 0) return 0;
    var total = 0;
    for (var i = 0; i < node.children.length; i++) {
      total += 1 + countDescendants(node.children[i]);
    }
    return total;
  }

  function getOrInitFoldState(mapKey, treeData) {
    var state = foldStates.get(mapKey);
    var expandLevel = (treeData.options && typeof treeData.options.initialExpandLevel === 'number')
      ? treeData.options.initialExpandLevel
      : null;

    if (!state) {
      state = {
        foldedIds: new Set(),
        seenIds: new Set(),
        lastInitialExpandLevel: expandLevel,
        layoutOverride: null
      };
      foldStates.set(mapKey, state);
    } else if (state.lastInitialExpandLevel !== expandLevel) {
      state.foldedIds.clear();
      state.seenIds.clear();
      state.lastInitialExpandLevel = expandLevel;
    }

    function syncIds(node) {
      var isNew = !state.seenIds.has(node.id);
      if (isNew) {
        state.seenIds.add(node.id);
        if (expandLevel !== null && expandLevel >= 0 && node.children && node.children.length > 0 && node.depth >= expandLevel) {
          state.foldedIds.add(node.id);
        }
      }
      if (node.children) {
        for (var i = 0; i < node.children.length; i++) {
          syncIds(node.children[i]);
        }
      }
    }
    syncIds(treeData.root);
    return state;
  }

  function measureSubtreeNode(node, foldState, maxWidth, branchIndex) {
    var depth = node.depth || 0;
    var hasCheckbox = (node.checked === true || node.checked === false);
    var checkReserve = hasCheckbox ? 20 : 0;
    var wrapped = wrapNodeTokens(node, Math.max(80, maxWidth - checkReserve));

    var lineHeight = depth === 0 ? 21 : (depth === 1 ? 19 : 18.5);
    var padX = depth === 0 ? 18 : (depth === 1 ? 13 : 8);
    var padTop = depth === 0 ? 10 : (depth === 1 ? 7 : 4);
    var padBottom = depth === 0 ? 10 : (depth === 1 ? 7 : 6);
    var minH = depth === 0 ? 40 : (depth === 1 ? 32 : 26);

    var textBlockH = wrapped.lines.length * lineHeight;
    var boxW = Math.ceil(wrapped.contentWidth + checkReserve + padX * 2);
    var boxH = Math.max(minH, Math.ceil(textBlockH + padTop + padBottom));

    var children = node.children || [];
    var isFolded = children.length > 0 && foldState.foldedIds.has(node.id);
    var hiddenCount = isFolded ? countDescendants(node) : 0;

    var childLayouts = [];
    if (!isFolded && children.length > 0) {
      for (var i = 0; i < children.length; i++) {
        var childBranch = depth === 0 ? (i % BRANCH_COUNT) : branchIndex;
        childLayouts.push(measureSubtreeNode(children[i], foldState, maxWidth, childBranch));
      }
    }

    return {
      node: node,
      depth: depth,
      branchIndex: branchIndex,
      hasCheckbox: hasCheckbox,
      checked: !!node.checked,
      lines: wrapped.lines,
      lineHeight: lineHeight,
      padX: padX,
      padTop: padTop,
      padBottom: padBottom,
      checkReserve: checkReserve,
      w: boxW,
      h: boxH,
      isFolded: isFolded,
      hiddenCount: hiddenCount,
      hasChildren: children.length > 0,
      children: childLayouts,
      x: 0,
      y: 0,
      dir: 1,
      subtreeH: boxH
    };
  }

  function computeSubtreeHeight(item, vGap) {
    if (!item.children || item.children.length === 0) {
      item.subtreeH = item.h;
      return item.subtreeH;
    }
    var sum = 0;
    for (var i = 0; i < item.children.length; i++) {
      sum += computeSubtreeHeight(item.children[i], vGap);
      if (i > 0) sum += vGap;
    }
    item.subtreeH = Math.max(item.h, sum);
    return item.subtreeH;
  }

  function assignSubtreeCoordinates(item, anchorX, topY, dir, hGap, vGap) {
    item.dir = dir;
    item.x = dir >= 0 ? anchorX : (anchorX - item.w);

    if (!item.children || item.children.length === 0) {
      item.y = topY + (item.subtreeH - item.h) * 0.5;
      return;
    }

    var childrenTotalH = 0;
    for (var i = 0; i < item.children.length; i++) {
      childrenTotalH += item.children[i].subtreeH;
      if (i > 0) childrenTotalH += vGap;
    }

    var cursorY = topY + (item.subtreeH - childrenTotalH) * 0.5;
    var childAnchorX = dir >= 0 ? (item.x + item.w + hGap) : (item.x - hGap);

    for (var j = 0; j < item.children.length; j++) {
      var child = item.children[j];
      assignSubtreeCoordinates(child, childAnchorX, cursorY, dir, hGap, vGap);
      cursorY += child.subtreeH + vGap;
    }

    var firstChild = item.children[0];
    var lastChild = item.children[item.children.length - 1];
    var midChildrenY = (firstChild.y + firstChild.h * 0.5 + lastChild.y + lastChild.h * 0.5) * 0.5;
    item.y = midChildrenY - item.h * 0.5;
  }

  function layoutTree(treeData, foldState, layoutMode) {
    var opts = treeData.options || {};
    var maxWidth = typeof opts.maxWidth === 'number' && opts.maxWidth > 0
      ? Math.max(100, Math.min(600, opts.maxWidth))
      : 260;
    var hGap = 44;
    var vGap = 11;
    var rootBranchGap = 16;

    var rootLayout = measureSubtreeNode(treeData.root, foldState, maxWidth, 0);
    var branchItems = rootLayout.children;

    if (branchItems.length === 0) {
      rootLayout.x = 0;
      rootLayout.y = 0;
      rootLayout.dir = 1;
      return computeLayoutBounds(rootLayout, 'right');
    }

    for (var i = 0; i < branchItems.length; i++) {
      computeSubtreeHeight(branchItems[i], vGap);
    }

    if (layoutMode === 'balanced' && branchItems.length >= 2) {
      var rightItems = [];
      var leftItems = [];
      var rightH = 0;
      var leftH = 0;
      for (var b = 0; b < branchItems.length; b++) {
        var child = branchItems[b];
        if (rightH <= leftH) {
          rightItems.push(child);
          rightH += child.subtreeH + (rightItems.length > 1 ? rootBranchGap : 0);
        } else {
          leftItems.push(child);
          leftH += child.subtreeH + (leftItems.length > 1 ? rootBranchGap : 0);
        }
      }

      var maxSideH = Math.max(rootLayout.h, rightH, leftH);
      rootLayout.x = 0;
      rootLayout.y = (maxSideH - rootLayout.h) * 0.5;
      rootLayout.dir = 0;

      var rY = (maxSideH - rightH) * 0.5;
      for (var r = 0; r < rightItems.length; r++) {
        assignSubtreeCoordinates(rightItems[r], rootLayout.x + rootLayout.w + hGap, rY, 1, hGap, vGap);
        rY += rightItems[r].subtreeH + rootBranchGap;
      }

      var lY = (maxSideH - leftH) * 0.5;
      for (var l = 0; l < leftItems.length; l++) {
        assignSubtreeCoordinates(leftItems[l], rootLayout.x - hGap, lY, -1, hGap, vGap);
        lY += leftItems[l].subtreeH + rootBranchGap;
      }
    } else {
      var totalRightH = 0;
      for (var k = 0; k < branchItems.length; k++) {
        totalRightH += branchItems[k].subtreeH + (k > 0 ? rootBranchGap : 0);
      }
      var maxH = Math.max(rootLayout.h, totalRightH);
      rootLayout.x = 0;
      rootLayout.y = (maxH - rootLayout.h) * 0.5;
      rootLayout.dir = 1;

      var curY = (maxH - totalRightH) * 0.5;
      for (var m = 0; m < branchItems.length; m++) {
        assignSubtreeCoordinates(branchItems[m], rootLayout.x + rootLayout.w + hGap, curY, 1, hGap, vGap);
        curY += branchItems[m].subtreeH + rootBranchGap;
      }
    }

    return computeLayoutBounds(rootLayout, layoutMode);
  }

  function computeLayoutBounds(rootLayout, layoutMode) {
    var nodes = [];
    var edges = [];
    var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;

    function anchorOut(item, childDir) {
      if (item.depth === 0) {
        return {
          x: childDir >= 0 ? (item.x + item.w) : item.x,
          y: item.y + item.h * 0.5
        };
      }
      if (item.depth === 1) {
        return {
          x: item.dir >= 0 ? (item.x + item.w) : item.x,
          y: item.y + item.h * 0.5
        };
      }
      return {
        x: item.dir >= 0 ? (item.x + item.w) : item.x,
        y: item.y + item.h - 2
      };
    }

    function anchorIn(item) {
      if (item.depth <= 1) {
        return {
          x: item.dir >= 0 ? item.x : (item.x + item.w),
          y: item.y + item.h * 0.5
        };
      }
      return {
        x: item.dir >= 0 ? item.x : (item.x + item.w),
        y: item.y + item.h - 2
      };
    }

    function visit(item, parentItem, idxInParent) {
      nodes.push(item);
      var extraBadgeW = item.isFolded ? (22 + String(item.hiddenCount).length * 7) : (item.hasChildren ? 12 : 0);
      var leftX = item.dir < 0 ? (item.x - extraBadgeW) : item.x;
      var rightX = item.dir >= 0 ? (item.x + item.w + extraBadgeW) : (item.x + item.w);
      if (leftX < minX) minX = leftX;
      if (item.y < minY) minY = item.y;
      if (rightX > maxX) maxX = rightX;
      if (item.y + item.h > maxY) maxY = item.y + item.h;

      item._parent = parentItem;
      item._indexInParent = idxInParent;

      if (parentItem) {
        var p0 = anchorOut(parentItem, item.dir);
        var p1 = anchorIn(item);
        edges.push({
          parent: parentItem,
          child: item,
          branchIndex: item.branchIndex,
          x0: p0.x,
          y0: p0.y,
          x1: p1.x,
          y1: p1.y
        });
      }

      for (var i = 0; i < item.children.length; i++) {
        visit(item.children[i], item, i);
      }
    }

    visit(rootLayout, null, 0);

    return {
      root: rootLayout,
      layoutMode: layoutMode,
      nodes: nodes,
      edges: edges,
      bounds: {
        minX: minX,
        minY: minY,
        maxX: maxX,
        maxY: maxY,
        width: Math.max(1, maxX - minX),
        height: Math.max(1, maxY - minY)
      }
    };
  }

  function svgEl(tag, attrs) {
    var el = document.createElementNS(SVG_NS, tag);
    if (attrs) {
      var keys = Object.keys(attrs);
      for (var i = 0; i < keys.length; i++) {
        var k = keys[i];
        if (attrs[k] !== null && attrs[k] !== undefined) {
          el.setAttribute(k, String(attrs[k]));
        }
      }
    }
    return el;
  }

  function createInstance(container, treeData, config) {
    config = config || {};
    var labels = Object.assign({}, DEFAULT_LABELS, config.labels || {});
    var mode = config.mode === 'wholeDoc' ? 'wholeDoc' : 'embedded';
    var mapKey = config.mapKey || (mode === 'wholeDoc' ? '__whole_doc__' : 'embedded:0');

    var instance = {
      container: container,
      treeData: treeData,
      config: config,
      mode: mode,
      mapKey: mapKey,
      labels: labels,
      stage: null,
      svg: null,
      viewportG: null,
      hud: null,
      layoutResult: null,
      focusedNodeId: null,
      transform: { tx: 0, ty: 0, scale: 1 },
      hasUserPannedOrZoomed: false,
      printSavedState: null,
      destroy: destroyInstance,
      update: updateInstance,
      fitToView: fitToView,
      prepareForPrint: prepareForPrint,
      restoreAfterPrint: restoreAfterPrint,
      getTightBounds: getTightBounds
    };

    var foldState = getOrInitFoldState(mapKey, treeData);
    var activeLayoutMode = resolveLayoutMode(treeData, foldState, mode);

    buildDOM(instance, activeLayoutMode);
    renderTree(instance, activeLayoutMode, true);
    activeInstances.add(instance);
    return instance;
  }

  function resolveLayoutMode(treeData, foldState, mode) {
    if (foldState && foldState.layoutOverride) return foldState.layoutOverride;
    if (treeData.options && (treeData.options.layout === 'right' || treeData.options.layout === 'balanced')) {
      return treeData.options.layout;
    }
    if (mode === 'wholeDoc') {
      var children = (treeData.root && treeData.root.children) || [];
      return children.length >= 3 ? 'balanced' : 'right';
    }
    return 'right';
  }

  function buildDOM(inst, activeLayoutMode) {
    var container = inst.container;
    container.textContent = '';

    var stage = document.createElement('div');
    stage.className = 'sutto-markmap-stage' + (inst.mode === 'wholeDoc' ? ' is-whole-doc' : ' is-embedded');
    stage.tabIndex = 0;
    stage.setAttribute('role', 'region');
    stage.setAttribute('aria-label', (inst.treeData.root && inst.treeData.root.title) || 'Mind Map');

    var svg = svgEl('svg', {
      'class': 'sutto-markmap-svg',
      'width': '100%',
      'height': '100%'
    });
    var viewportG = svgEl('g', { 'class': 'mm-viewport' });
    svg.appendChild(viewportG);
    stage.appendChild(svg);

    var hud = buildHUD(inst, activeLayoutMode);
    stage.appendChild(hud);
    container.appendChild(stage);

    inst.stage = stage;
    inst.svg = svg;
    inst.viewportG = viewportG;
    inst.hud = hud;

    wireInteractions(inst);
  }

  function makeHUDButton(action, iconHTML, label, onClick) {
    var btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'sutto-markmap-hud-btn';
    btn.dataset.action = action;
    btn.setAttribute('aria-label', label);
    btn.setAttribute('title', label);
    btn.innerHTML = iconHTML;
    btn.addEventListener('click', function(ev) {
      ev.preventDefault();
      ev.stopPropagation();
      onClick();
    });
    return btn;
  }

  function buildHUD(inst, activeLayoutMode) {
    var hud = document.createElement('div');
    hud.className = 'sutto-markmap-hud';
    hud.setAttribute('role', 'toolbar');

    var btnFit = makeHUDButton('fit', ICON_FIT, inst.labels.fit, function() {
      inst.hasUserPannedOrZoomed = false;
      inst.fitToView();
    });
    var btnOut = makeHUDButton('zoomOut', ICON_ZOOM_OUT, inst.labels.zoomOut, function() {
      zoomAtStageCenter(inst, 1 / 1.2);
    });
    var btnIn = makeHUDButton('zoomIn', ICON_ZOOM_IN, inst.labels.zoomIn, function() {
      zoomAtStageCenter(inst, 1.2);
    });
    var btnExpand = makeHUDButton('expandToggle', ICON_COLLAPSE, inst.labels.collapseAll, function() {
      toggleExpandAll(inst);
    });
    var btnLayout = makeHUDButton('layout', ICON_LAYOUT, inst.labels.toggleLayout, function() {
      toggleLayout(inst);
    });
    btnLayout.dataset.layout = activeLayoutMode;

    hud.appendChild(btnFit);
    hud.appendChild(btnOut);
    hud.appendChild(btnIn);
    hud.appendChild(btnExpand);
    hud.appendChild(btnLayout);

    inst._hudExpandBtn = btnExpand;
    inst._hudLayoutBtn = btnLayout;
    return hud;
  }

  function updateHUDState(inst, foldState, layoutMode) {
    if (inst._hudExpandBtn) {
      var anyFolded = foldState.foldedIds.size > 0;
      var lbl = anyFolded ? inst.labels.expandAll : inst.labels.collapseAll;
      inst._hudExpandBtn.innerHTML = anyFolded ? ICON_EXPAND : ICON_COLLAPSE;
      inst._hudExpandBtn.setAttribute('aria-label', lbl);
      inst._hudExpandBtn.setAttribute('title', lbl);
    }
    if (inst._hudLayoutBtn) {
      inst._hudLayoutBtn.dataset.layout = layoutMode;
    }
  }

  function renderTree(inst, layoutMode, shouldFit) {
    var foldState = getOrInitFoldState(inst.mapKey, inst.treeData);
    var res = layoutTree(inst.treeData, foldState, layoutMode);
    inst.layoutResult = res;

    if (inst.mode === 'embedded' && inst.stage) {
      var idealH = Math.max(220, Math.min(540, Math.ceil(res.bounds.height + 56)));
      inst.stage.style.height = idealH + 'px';
    }

    var vp = inst.viewportG;
    vp.textContent = '';

    var edgesG = svgEl('g', { 'class': 'mm-edges' });
    for (var e = 0; e < res.edges.length; e++) {
      var edge = res.edges[e];
      var mx = (edge.x0 + edge.x1) * 0.5;
      var d = 'M ' + edge.x0.toFixed(1) + ',' + edge.y0.toFixed(1)
        + ' C ' + mx.toFixed(1) + ',' + edge.y0.toFixed(1)
        + ' ' + mx.toFixed(1) + ',' + edge.y1.toFixed(1)
        + ' ' + edge.x1.toFixed(1) + ',' + edge.y1.toFixed(1);
      var path = svgEl('path', {
        'class': 'mm-edge',
        'd': d,
        'fill': 'none',
        'stroke': 'var(--mm-branch-' + (edge.branchIndex % BRANCH_COUNT) + ')',
        'stroke-width': edge.child.depth === 1 ? '2.2' : '1.75',
        'stroke-linecap': 'round'
      });
      edgesG.appendChild(path);
    }
    vp.appendChild(edgesG);

    var nodesG = svgEl('g', { 'class': 'mm-nodes' });
    for (var n = 0; n < res.nodes.length; n++) {
      nodesG.appendChild(buildNodeElement(inst, res.nodes[n]));
    }
    vp.appendChild(nodesG);

    updateHUDState(inst, foldState, layoutMode);
    if (shouldFit || !inst.hasUserPannedOrZoomed) {
      fitToView(inst);
    } else {
      applyTransform(inst);
    }
  }

  function buildNodeElement(inst, item) {
    var branchVar = 'var(--mm-branch-' + (item.branchIndex % BRANCH_COUNT) + ')';
    var isFocused = inst.focusedNodeId === item.node.id;
    var g = svgEl('g', {
      'class': 'mm-node mm-depth-' + Math.min(item.depth, 3) + (isFocused ? ' is-focused' : ''),
      'transform': 'translate(' + item.x.toFixed(1) + ',' + item.y.toFixed(1) + ')',
      'data-node-id': item.node.id
    });

    if (item.depth === 0) {
      g.appendChild(svgEl('rect', {
        'class': 'mm-node-box mm-node-root',
        'x': 0,
        'y': 0,
        'width': item.w,
        'height': item.h,
        'rx': 10,
        'ry': 10,
        'fill': 'var(--mm-root-bg)',
        'stroke': 'var(--mm-root-border)',
        'stroke-width': '1.5'
      }));
    } else if (item.depth === 1) {
      g.appendChild(svgEl('rect', {
        'class': 'mm-node-box mm-node-branch',
        'x': 0,
        'y': 0,
        'width': item.w,
        'height': item.h,
        'rx': 7,
        'ry': 7,
        'fill': 'color-mix(in srgb, ' + branchVar + ' 10%, var(--bg))',
        'stroke': 'color-mix(in srgb, ' + branchVar + ' 42%, transparent)',
        'stroke-width': '1.25'
      }));
      var accentBarX = item.dir >= 0 ? 0 : (item.w - 3.5);
      g.appendChild(svgEl('rect', {
        'x': accentBarX,
        'y': 5,
        'width': 3.5,
        'height': Math.max(8, item.h - 10),
        'rx': 1.75,
        'fill': branchVar
      }));
    } else {
      g.appendChild(svgEl('rect', {
        'x': 0,
        'y': 0,
        'width': item.w,
        'height': item.h,
        'rx': 4,
        'fill': 'transparent'
      }));
      g.appendChild(svgEl('line', {
        'x1': 0,
        'y1': item.h - 2,
        'x2': item.w,
        'y2': item.h - 2,
        'stroke': branchVar,
        'stroke-width': '1.75',
        'stroke-linecap': 'round'
      }));
    }

    if (isFocused) {
      g.appendChild(svgEl('rect', {
        'class': 'mm-focus-ring',
        'x': -3,
        'y': -3,
        'width': item.w + 6,
        'height': item.h + 6,
        'rx': item.depth === 0 ? 12 : 9,
        'fill': 'none',
        'stroke': 'var(--accent)',
        'stroke-width': '2'
      }));
    }

    var contentStartX = item.padX;
    if (item.hasCheckbox) {
      var cbY = item.padTop + (item.lineHeight - 13) * 0.5;
      g.appendChild(svgEl('rect', {
        'x': contentStartX,
        'y': cbY,
        'width': 13,
        'height': 13,
        'rx': 3.5,
        'fill': item.checked ? 'var(--accent)' : 'var(--bg)',
        'stroke': item.checked ? 'var(--accent)' : 'var(--muted)',
        'stroke-width': '1.4'
      }));
      if (item.checked) {
        g.appendChild(svgEl('path', {
          'd': 'M ' + (contentStartX + 3) + ',' + (cbY + 6.7)
            + ' L ' + (contentStartX + 5.6) + ',' + (cbY + 9.4)
            + ' L ' + (contentStartX + 10.2) + ',' + (cbY + 3.8),
          'fill': 'none',
          'stroke': 'var(--checkbox-tick)',
          'stroke-width': '1.8',
          'stroke-linecap': 'round',
          'stroke-linejoin': 'round'
        }));
      }
      contentStartX += item.checkReserve;
    }

    for (var li = 0; li < item.lines.length; li++) {
      var line = item.lines[li];
      var baselineY = item.padTop + li * item.lineHeight + item.lineHeight * 0.74;
      var cursorX = contentStartX;

      for (var ri = 0; ri < line.runs.length; ri++) {
        var run = line.runs[ri];
        if (run.kind === 'code') {
          g.appendChild(svgEl('rect', {
            'x': cursorX + 1,
            'y': item.padTop + li * item.lineHeight + 1.5,
            'width': Math.max(8, run.w - 2),
            'height': item.lineHeight - 3,
            'rx': 3.5,
            'fill': 'var(--mm-code-bg)',
            'stroke': 'var(--border)',
            'stroke-width': '0.75'
          }));
        }

        var textAttrs = {
          'x': (run.kind === 'code' ? cursorX + 5 : cursorX).toFixed(1),
          'y': baselineY.toFixed(1),
          'fill': run.kind === 'link' ? 'var(--link)' : (run.kind === 'strikethrough' ? 'var(--muted)' : 'var(--fg)'),
          'xml:space': 'preserve'
        };

        var fontSize = item.depth === 0 ? '15px' : (item.depth === 1 ? '13.5px' : '13px');
        if (run.kind === 'code') {
          textAttrs['font-family'] = 'ui-monospace, SFMono-Regular, "SF Mono", Menlo, monospace';
          textAttrs['font-size'] = item.depth === 0 ? '13px' : (item.depth === 1 ? '12px' : '11.5px');
        } else {
          textAttrs['font-family'] = '-apple-system, BlinkMacSystemFont, "Hiragino Sans", "Hiragino Kaku Gothic ProN", sans-serif';
          textAttrs['font-size'] = fontSize;
        }
        if (item.depth === 0 || item.depth === 1 || run.kind === 'strong') {
          textAttrs['font-weight'] = '600';
        }
        if (run.kind === 'emphasis') {
          textAttrs['font-style'] = 'italic';
        }
        if (run.kind === 'strikethrough') {
          textAttrs['text-decoration'] = 'line-through';
        }
        if (run.kind === 'link') {
          textAttrs['text-decoration'] = 'underline';
        }

        var textEl = svgEl('text', textAttrs);
        textEl.textContent = run.text;

        if (run.kind === 'link' && run.url) {
          var anchor = svgEl('a', {
            'class': 'mm-link',
            'href': run.url
          });
          (function(linkURL) {
            anchor.addEventListener('click', function(ev) {
              if (ev.altKey) return;
              var lower = linkURL.toLowerCase();
              var isRelativeMD = linkURL[0] !== '#'
                && !lower.startsWith('http://')
                && !lower.startsWith('https://');
              if (isRelativeMD && typeof inst.config.onOpenRelativeLink === 'function') {
                ev.preventDefault();
                ev.stopPropagation();
                inst.config.onOpenRelativeLink(linkURL);
              } else {
                ev.stopPropagation();
              }
            });
          })(run.url);
          anchor.appendChild(textEl);
          g.appendChild(anchor);
        } else {
          g.appendChild(textEl);
        }

        cursorX += run.w;
      }
    }

    if (item.hasChildren && (item.depth >= 1 || item.isFolded)) {
      var junctionX = item.dir >= 0 ? item.w : 0;
      var junctionY = item.depth <= 1 ? (item.h * 0.5) : (item.h - 2);
      var toggleG = svgEl('g', {
        'class': 'mm-toggle' + (item.isFolded ? ' is-folded' : ''),
        'data-toggle-node': item.node.id
      });

      toggleG.appendChild(svgEl('circle', {
        'cx': junctionX,
        'cy': junctionY,
        'r': 10,
        'fill': 'transparent'
      }));
      toggleG.appendChild(svgEl('circle', {
        'class': 'mm-toggle-dot',
        'cx': junctionX,
        'cy': junctionY,
        'r': 5.25,
        'fill': item.isFolded ? branchVar : 'var(--bg)',
        'stroke': branchVar,
        'stroke-width': '1.6'
      }));

      if (item.isFolded && item.hiddenCount > 0) {
        var badgeStr = '+' + item.hiddenCount;
        var badgeTextW = measureTextWidth(badgeStr, fontSpecFor(0, 'badge'));
        var badgeW = Math.ceil(badgeTextW + 10);
        var badgeH = 16;
        var badgeX = item.dir >= 0 ? (junctionX + 9) : (junctionX - 9 - badgeW);
        var badgeY = junctionY - badgeH * 0.5;

        var badgeG = svgEl('g', { 'class': 'mm-badge' });
        badgeG.appendChild(svgEl('rect', {
          'x': badgeX,
          'y': badgeY,
          'width': badgeW,
          'height': badgeH,
          'rx': 8,
          'fill': 'color-mix(in srgb, ' + branchVar + ' 14%, var(--bg))',
          'stroke': 'color-mix(in srgb, ' + branchVar + ' 45%, transparent)',
          'stroke-width': '1'
        }));
        var badgeText = svgEl('text', {
          'x': (badgeX + badgeW * 0.5).toFixed(1),
          'y': (badgeY + 11.8).toFixed(1),
          'text-anchor': 'middle',
          'font-family': '-apple-system, BlinkMacSystemFont, "Hiragino Sans", sans-serif',
          'font-size': '10.5px',
          'font-weight': '600',
          'fill': branchVar
        });
        badgeText.textContent = badgeStr;
        badgeG.appendChild(badgeText);
        toggleG.appendChild(badgeG);
      }

      toggleG.addEventListener('pointerdown', function(ev) {
        ev.stopPropagation();
      });
      toggleG.addEventListener('click', function(ev) {
        ev.preventDefault();
        ev.stopPropagation();
        if (ev.altKey) {
          jumpToNodeSource(inst, item.node);
          return;
        }
        toggleNodeFold(inst, item.node.id);
      });
      g.appendChild(toggleG);
    }

    g.addEventListener('click', function(ev) {
      if (ev.altKey) {
        ev.preventDefault();
        ev.stopPropagation();
        jumpToNodeSource(inst, item.node);
        return;
      }
      inst.focusedNodeId = item.node.id;
      updateFocusRing(inst);
      if (inst.stage && typeof inst.stage.focus === 'function') {
        try { inst.stage.focus({ preventScroll: true }); } catch (_) { inst.stage.focus(); }
      }
    });

    if (item.hasChildren) {
      g.addEventListener('dblclick', function(ev) {
        if (ev.target && ev.target.closest && ev.target.closest('a, .mm-toggle')) return;
        ev.preventDefault();
        ev.stopPropagation();
        toggleNodeFold(inst, item.node.id);
      });
    }

    return g;
  }

  function updateFocusRing(inst) {
    if (!inst.viewportG || !inst.layoutResult) return;
    var existing = inst.viewportG.querySelectorAll('.mm-focus-ring');
    for (var i = 0; i < existing.length; i++) existing[i].remove();
    var nodes = inst.viewportG.querySelectorAll('.mm-node');
    for (var j = 0; j < nodes.length; j++) {
      var n = nodes[j];
      var match = n.getAttribute('data-node-id') === inst.focusedNodeId;
      if (match) n.classList.add('is-focused');
      else n.classList.remove('is-focused');
    }
    if (!inst.focusedNodeId) return;
    var item = findLayoutNode(inst.layoutResult.nodes, inst.focusedNodeId);
    var group = inst.viewportG.querySelector('.mm-node.is-focused');
    if (item && group) {
      group.insertBefore(svgEl('rect', {
        'class': 'mm-focus-ring',
        'x': -3,
        'y': -3,
        'width': item.w + 6,
        'height': item.h + 6,
        'rx': item.depth === 0 ? 12 : 9,
        'fill': 'none',
        'stroke': 'var(--accent)',
        'stroke-width': '2'
      }), group.firstChild);
    }
  }

  function findLayoutNode(nodes, id) {
    for (var i = 0; i < nodes.length; i++) {
      if (nodes[i].node.id === id) return nodes[i];
    }
    return null;
  }

  function jumpToNodeSource(inst, node) {
    if (typeof inst.config.onJumpToSource === 'function' && typeof node.lineStart === 'number') {
      inst.config.onJumpToSource(node.lineStart, typeof node.utf16Start === 'number' ? node.utf16Start : 0);
    }
  }

  function toggleNodeFold(inst, nodeId) {
    var foldState = getOrInitFoldState(inst.mapKey, inst.treeData);
    if (foldState.foldedIds.has(nodeId)) {
      foldState.foldedIds.delete(nodeId);
    } else {
      foldState.foldedIds.add(nodeId);
    }
    var activeLayout = resolveLayoutMode(inst.treeData, foldState, inst.mode);
    renderTree(inst, activeLayout, false);
  }

  function toggleExpandAll(inst) {
    var foldState = getOrInitFoldState(inst.mapKey, inst.treeData);
    if (foldState.foldedIds.size > 0) {
      foldState.foldedIds.clear();
    } else {
      function foldDepthOnePlus(node) {
        if (node.depth >= 1 && node.children && node.children.length > 0) {
          foldState.foldedIds.add(node.id);
        }
        if (node.children) {
          for (var i = 0; i < node.children.length; i++) {
            foldDepthOnePlus(node.children[i]);
          }
        }
      }
      foldDepthOnePlus(inst.treeData.root);
    }
    var activeLayout = resolveLayoutMode(inst.treeData, foldState, inst.mode);
    renderTree(inst, activeLayout, !inst.hasUserPannedOrZoomed);
  }

  function toggleLayout(inst) {
    var foldState = getOrInitFoldState(inst.mapKey, inst.treeData);
    var cur = resolveLayoutMode(inst.treeData, foldState, inst.mode);
    var next = cur === 'right' ? 'balanced' : 'right';
    foldState.layoutOverride = next;
    inst.hasUserPannedOrZoomed = false;
    renderTree(inst, next, true);
  }

  function applyTransform(inst) {
    if (!inst.viewportG) return;
    inst.viewportG.setAttribute(
      'transform',
      'translate(' + inst.transform.tx.toFixed(2) + ',' + inst.transform.ty.toFixed(2) + ') scale(' + inst.transform.scale.toFixed(4) + ')'
    );
  }

  function fitToView(inst) {
    inst = inst || this;
    if (!inst || !inst.stage || !inst.layoutResult) return;
    var rect = inst.stage.getBoundingClientRect ? inst.stage.getBoundingClientRect() : { width: 800, height: 500 };
    var stageW = rect.width > 20 ? rect.width : (inst.stage.clientWidth || 800);
    var stageH = rect.height > 20 ? rect.height : (inst.stage.clientHeight || 400);
    var topInset = inst.mode === 'wholeDoc' ? (Number(inst.config.topInsetPx) || 44) : 16;
    var padX = 28;
    var padBottom = 28;

    var availW = Math.max(80, stageW - padX * 2);
    var availH = Math.max(80, stageH - topInset - padBottom);
    var b = inst.layoutResult.bounds;

    var maxFitScale = inst.mode === 'wholeDoc' ? 1.25 : 1.05;
    var minFitScale = inst.mode === 'wholeDoc' ? 0.15 : 0.22;
    var rawScale = Math.min(availW / b.width, availH / b.height);
    var scale = Math.max(minFitScale, Math.min(maxFitScale, rawScale));

    var scaledW = b.width * scale;
    var scaledH = b.height * scale;
    var tx = padX + (availW - scaledW) * 0.5 - b.minX * scale;
    var ty = topInset + (availH - scaledH) * 0.5 - b.minY * scale;

    inst.transform = { tx: tx, ty: ty, scale: scale };
    applyTransform(inst);
  }

  function zoomAtPoint(inst, factor, clientX, clientY) {
    var rect = inst.stage.getBoundingClientRect();
    var localX = clientX - rect.left;
    var localY = clientY - rect.top;
    var oldScale = inst.transform.scale;
    var newScale = Math.max(0.15, Math.min(4.0, oldScale * factor));
    if (Math.abs(newScale - oldScale) < 1e-5) return;
    var ratio = newScale / oldScale;
    inst.transform.tx = localX - (localX - inst.transform.tx) * ratio;
    inst.transform.ty = localY - (localY - inst.transform.ty) * ratio;
    inst.transform.scale = newScale;
    inst.hasUserPannedOrZoomed = true;
    applyTransform(inst);
  }

  function zoomAtStageCenter(inst, factor) {
    if (!inst.stage) return;
    var rect = inst.stage.getBoundingClientRect();
    zoomAtPoint(inst, factor, rect.left + rect.width * 0.5, rect.top + rect.height * 0.5);
  }

  function wireInteractions(inst) {
    var stage = inst.stage;
    var drag = null;

    stage.addEventListener('pointerdown', function(ev) {
      if (ev.button !== 0 || ev.altKey) return;
      if (ev.target && ev.target.closest && ev.target.closest('button, a, .mm-toggle')) return;
      drag = {
        pointerId: ev.pointerId,
        startX: ev.clientX,
        startY: ev.clientY,
        origTx: inst.transform.tx,
        origTy: inst.transform.ty,
        moved: false
      };
    });

    stage.addEventListener('pointermove', function(ev) {
      if (!drag || ev.pointerId !== drag.pointerId) return;
      var dx = ev.clientX - drag.startX;
      var dy = ev.clientY - drag.startY;
      if (!drag.moved && (dx * dx + dy * dy) > 9) {
        drag.moved = true;
        stage.classList.add('is-panning');
        try { stage.setPointerCapture(ev.pointerId); } catch (_) {}
      }
      if (drag.moved) {
        inst.transform.tx = drag.origTx + dx;
        inst.transform.ty = drag.origTy + dy;
        inst.hasUserPannedOrZoomed = true;
        applyTransform(inst);
      }
    });

    function endDrag(ev) {
      if (!drag || ev.pointerId !== drag.pointerId) return;
      if (drag.moved) {
        stage.classList.remove('is-panning');
        try { stage.releasePointerCapture(ev.pointerId); } catch (_) {}
      }
      drag = null;
    }
    stage.addEventListener('pointerup', endDrag);
    stage.addEventListener('pointercancel', endDrag);

    stage.addEventListener('dblclick', function(ev) {
      if (ev.target && ev.target.closest && ev.target.closest('.mm-node, button, a')) return;
      inst.hasUserPannedOrZoomed = false;
      inst.fitToView();
    });

    stage.addEventListener('wheel', function(ev) {
      if (ev.ctrlKey || ev.metaKey) {
        ev.preventDefault();
        ev.stopPropagation();
        var zoomFactor = Math.exp(-ev.deltaY * 0.01);
        zoomAtPoint(inst, zoomFactor, ev.clientX, ev.clientY);
        return;
      }
      if (inst.mode === 'wholeDoc') {
        ev.preventDefault();
        ev.stopPropagation();
        inst.transform.tx -= ev.deltaX;
        inst.transform.ty -= ev.deltaY;
        inst.hasUserPannedOrZoomed = true;
        applyTransform(inst);
      }
    }, { passive: false });

    stage.addEventListener('keydown', function(ev) {
      if (ev.metaKey || ev.ctrlKey || ev.altKey) return;
      if (!inst.layoutResult || !inst.layoutResult.nodes.length) return;
      var activeTag = document.activeElement && document.activeElement.tagName;
      if (activeTag === 'INPUT' || activeTag === 'TEXTAREA') return;

      var key = ev.key;
      if (key === '0') {
        ev.preventDefault();
        inst.hasUserPannedOrZoomed = false;
        inst.fitToView();
        return;
      }
      if (key === '+' || key === '=') {
        ev.preventDefault();
        zoomAtStageCenter(inst, 1.2);
        return;
      }
      if (key === '-') {
        ev.preventDefault();
        zoomAtStageCenter(inst, 1 / 1.2);
        return;
      }
      if (key === 'e' || key === 'E') {
        ev.preventDefault();
        var fsExpand = getOrInitFoldState(inst.mapKey, inst.treeData);
        fsExpand.foldedIds.clear();
        renderTree(inst, resolveLayoutMode(inst.treeData, fsExpand, inst.mode), false);
        return;
      }
      if (key === 'c' || key === 'C') {
        ev.preventDefault();
        var fsCollapse = getOrInitFoldState(inst.mapKey, inst.treeData);
        fsCollapse.foldedIds.clear();
        var rootKids = (inst.treeData.root && inst.treeData.root.children) || [];
        for (var c = 0; c < rootKids.length; c++) {
          if (rootKids[c].children && rootKids[c].children.length > 0) {
            fsCollapse.foldedIds.add(rootKids[c].id);
          }
        }
        renderTree(inst, resolveLayoutMode(inst.treeData, fsCollapse, inst.mode), false);
        return;
      }

      if (key !== 'ArrowRight' && key !== 'ArrowLeft' && key !== 'ArrowUp' && key !== 'ArrowDown' && key !== ' ' && key !== 'Enter') {
        return;
      }
      ev.preventDefault();

      var cur = inst.focusedNodeId ? findLayoutNode(inst.layoutResult.nodes, inst.focusedNodeId) : null;
      if (!cur) {
        inst.focusedNodeId = inst.layoutResult.root.node.id;
        updateFocusRing(inst);
        return;
      }

      if (key === ' ' || key === 'Enter') {
        if (cur.hasChildren) {
          toggleNodeFold(inst, cur.node.id);
        }
        return;
      }

      var target = null;
      if (key === 'ArrowRight') {
        if (cur.depth === 0) {
          target = cur.children.find(function(ch) { return ch.dir >= 0; }) || cur.children[0] || null;
        } else if (cur.dir >= 0) {
          target = cur.children[0] || null;
        } else {
          target = cur._parent || null;
        }
      } else if (key === 'ArrowLeft') {
        if (cur.depth === 0) {
          target = cur.children.find(function(ch) { return ch.dir < 0; }) || null;
        } else if (cur.dir < 0) {
          target = cur.children[0] || null;
        } else {
          target = cur._parent || null;
        }
      } else if (key === 'ArrowUp' || key === 'ArrowDown') {
        var siblings = cur._parent
          ? cur._parent.children.filter(function(ch) { return cur.depth !== 1 || ch.dir === cur.dir; })
          : [];
        if (siblings.length > 1) {
          var idx = siblings.indexOf(cur);
          var nextIdx = key === 'ArrowUp'
            ? (idx - 1 + siblings.length) % siblings.length
            : (idx + 1) % siblings.length;
          target = siblings[nextIdx];
        }
      }

      if (target) {
        inst.focusedNodeId = target.node.id;
        updateFocusRing(inst);
      }
    });

    if (typeof ResizeObserver === 'function') {
      var ro = new ResizeObserver(function() {
        if (!inst.hasUserPannedOrZoomed && !inst.printSavedState) {
          inst.fitToView();
        }
      });
      ro.observe(stage);
      inst._resizeObserver = ro;
    }
  }

  function updateInstance(newTreeData, newConfig) {
    if (newConfig) {
      this.config = Object.assign({}, this.config, newConfig);
    }
    this.treeData = newTreeData;
    var foldState = getOrInitFoldState(this.mapKey, newTreeData);
    var layoutMode = resolveLayoutMode(newTreeData, foldState, this.mode);
    renderTree(this, layoutMode, !this.hasUserPannedOrZoomed);
  }

  function destroyInstance() {
    if (this._resizeObserver) {
      this._resizeObserver.disconnect();
      this._resizeObserver = null;
    }
    activeInstances.delete(this);
    if (this.container) {
      this.container.textContent = '';
    }
  }

  function getTightBounds(inst) {
    inst = inst || this;
    if (!inst || !inst.layoutResult) return null;
    var b = inst.layoutResult.bounds;
    var pad = 24;
    return {
      vx: b.minX - pad,
      vy: b.minY - pad,
      width: Math.ceil(b.width + pad * 2),
      height: Math.ceil(b.height + pad * 2)
    };
  }

  function prepareForPrint(inst) {
    inst = inst || this;
    if (!inst || !inst.svg || !inst.stage || !inst.viewportG || !inst.layoutResult || inst.printSavedState) {
      return;
    }
    var tight = getTightBounds(inst);
    if (!tight) return;

    inst.printSavedState = {
      viewBox: inst.svg.getAttribute('viewBox'),
      svgWidth: inst.svg.getAttribute('width'),
      svgHeight: inst.svg.getAttribute('height'),
      svgStyleWidth: inst.svg.style.width,
      svgStyleHeight: inst.svg.style.height,
      preserveAspect: inst.svg.getAttribute('preserveAspectRatio'),
      vpTransform: inst.viewportG.getAttribute('transform'),
      stageHeight: inst.stage.style.height
    };

    inst.viewportG.setAttribute('transform', 'translate(0, 0) scale(1)');
    inst.svg.setAttribute('viewBox', tight.vx.toFixed(1) + ' ' + tight.vy.toFixed(1) + ' ' + tight.width + ' ' + tight.height);
    inst.svg.setAttribute('preserveAspectRatio', 'xMidYMid meet');
    inst.svg.setAttribute('width', String(tight.width));
    inst.svg.setAttribute('height', String(tight.height));
    inst.svg.style.width = '100%';
    inst.svg.style.height = 'auto';
    inst.stage.style.height = 'auto';
  }

  function restoreAfterPrint(inst) {
    inst = inst || this;
    if (!inst || !inst.printSavedState || !inst.svg || !inst.stage || !inst.viewportG) return;
    var s = inst.printSavedState;
    inst.printSavedState = null;
    if (s.viewBox !== null) inst.svg.setAttribute('viewBox', s.viewBox);
    else inst.svg.removeAttribute('viewBox');
    if (s.svgWidth !== null) inst.svg.setAttribute('width', s.svgWidth);
    if (s.svgHeight !== null) inst.svg.setAttribute('height', s.svgHeight);
    inst.svg.style.width = s.svgStyleWidth;
    inst.svg.style.height = s.svgStyleHeight;
    if (s.preserveAspect !== null) inst.svg.setAttribute('preserveAspectRatio', s.preserveAspect);
    else inst.svg.removeAttribute('preserveAspectRatio');
    if (s.vpTransform !== null) inst.viewportG.setAttribute('transform', s.vpTransform);
    inst.stage.style.height = s.stageHeight;
    if (!inst.hasUserPannedOrZoomed) {
      inst.fitToView();
    }
  }

  function pruneDisconnected() {
    activeInstances.forEach(function(inst) {
      if (inst.container && inst.container.isConnected === false) {
        inst.destroy();
      }
    });
  }

  function prepareAllForPrint() {
    pruneDisconnected();
    activeInstances.forEach(function(inst) {
      prepareForPrint(inst);
    });
  }

  function restoreAfterPrintAll() {
    activeInstances.forEach(function(inst) {
      restoreAfterPrint(inst);
    });
  }

  function getWholeDocAspectRatio() {
    pruneDisconnected();
    var result = null;
    activeInstances.forEach(function(inst) {
      if (inst.mode === 'wholeDoc') {
        var b = getTightBounds(inst);
        if (b) result = { width: b.width, height: b.height };
      }
    });
    return result;
  }

  function ensurePrintListeners() {
    if (printWired || typeof window === 'undefined' || typeof window.addEventListener !== 'function') return;
    printWired = true;
    window.addEventListener('beforeprint', prepareAllForPrint);
    window.addEventListener('afterprint', restoreAfterPrintAll);
  }

  // Layout and click handlers retain the original node objects. Update their
  // absolute source positions in place, including children hidden by a fold.
  function reuseEmbedded(previous, replacement, mapKey) {
    var inst = previous._suttoMarkmap;
    if (!inst || !activeInstances.has(inst) || inst.mode !== 'embedded' || inst.mapKey !== mapKey) return;
    var raw = replacement.dataset.markmapTree;
    if (!raw) return;
    var tree;
    try { tree = JSON.parse(raw); } catch (_) { return; }
    function visualValue(key, value) {
      return key === 'lineStart' || key === 'utf16Start' ? undefined : value;
    }
    if (JSON.stringify(inst.treeData, visualValue) !== JSON.stringify(tree, visualValue)) return;
    function move(node, next) {
      node.lineStart = next.lineStart;
      node.utf16Start = next.utf16Start;
      for (var i = 0; i < node.children.length; i++) move(node.children[i], next.children[i]);
    }
    move(inst.treeData.root, tree.root);
    previous.dataset.markmapTree = raw;
    previous.dataset.renderedMarkmapKey = raw;
    // A fence can move out of a list or quote into a wider container.
    var changedBlock = previous.closest('.sutto-block').dataset.hash !== replacement.closest('.sutto-block').dataset.hash;
    replacement.replaceWith(previous);
    if (changedBlock && !inst.hasUserPannedOrZoomed && !inst.printSavedState) inst.fitToView();
  }

  function render(container, treeData, config) {
    ensurePrintListeners();
    pruneDisconnected();
    if (container && container._suttoMarkmap && activeInstances.has(container._suttoMarkmap)) {
      container._suttoMarkmap.update(treeData, config);
      return container._suttoMarkmap;
    }
    var inst = createInstance(container, treeData, config);
    if (container) {
      container._suttoMarkmap = inst;
    }
    return inst;
  }

  global.SuttoMarkmap = {
    render: render,
    reuseEmbedded: reuseEmbedded,
    prepareAllForPrint: prepareAllForPrint,
    restoreAfterPrint: restoreAfterPrintAll,
    getWholeDocAspectRatio: getWholeDocAspectRatio,
    _layoutTreeForTest: layoutTree,
    _wrapNodeTokensForTest: wrapNodeTokens,
    _isSafeHrefForTest: isSafeHref
  };
})(typeof window !== 'undefined' ? window : globalThis);
