/* Sutto Offline Code Highlighter — O(n) single-pass scanner, zero external dependencies, strict DOM text safety */
(function() {
  'use strict';

  const KW = {
    swift: new Set(['import','func','let','var','struct','class','enum','protocol','extension','public','private','internal','fileprivate','open','final','static','override','init','deinit','return','if','else','guard','switch','case','default','for','while','repeat','in','break','continue','throw','throws','try','catch','do','async','await','actor','nonisolated','mutating','weak','unowned','self','Self','super','nil','true','false','where','typealias','associatedtype','some','any','defer','is','as']),
    rust: new Set(['fn','let','mut','pub','struct','enum','trait','impl','for','in','while','loop','if','else','match','return','break','continue','use','mod','crate','super','self','Self','where','type','const','static','unsafe','async','await','move','ref','true','false','as','dyn','extern']),
    js: new Set(['import','export','from','default','const','let','var','function','return','if','else','switch','case','for','while','do','break','continue','class','extends','new','this','super','try','catch','finally','throw','async','await','typeof','instanceof','in','of','null','undefined','true','false','void','delete','yield','interface','type','enum','implements','public','private','protected','readonly','as','satisfies']),
    py: new Set(['def','class','import','from','as','return','if','elif','else','for','while','in','break','continue','pass','try','except','finally','raise','with','yield','lambda','async','await','and','or','not','is','None','True','False','global','nonlocal','del','assert','match','case']),
    go: new Set(['package','import','func','var','const','type','struct','interface','map','chan','if','else','switch','case','default','for','range','return','break','continue','go','defer','select','fallthrough','goto','nil','true','false']),
    c: new Set(['auto','break','case','char','const','continue','default','do','double','else','enum','extern','float','for','goto','if','inline','int','long','register','restrict','return','short','signed','sizeof','static','struct','switch','typedef','union','unsigned','void','volatile','while','class','namespace','template','typename','public','private','protected','virtual','override','nullptr','true','false','new','delete','this','using','constexpr','noexcept','include','define','ifdef','ifndef','endif']),
    sh: new Set(['if','then','else','elif','fi','for','in','do','done','while','until','case','esac','function','return','exit','local','export','readonly','set','unset','shift','true','false','echo','printf','cd','ls','rm','cp','mv','mkdir','grep','awk','sed','cat','curl','git']),
    sql: new Set(['SELECT','FROM','WHERE','INSERT','INTO','VALUES','UPDATE','SET','DELETE','CREATE','TABLE','INDEX','DROP','ALTER','JOIN','LEFT','RIGHT','INNER','OUTER','ON','GROUP','BY','ORDER','ASC','DESC','LIMIT','OFFSET','AND','OR','NOT','NULL','AS','DISTINCT','HAVING','UNION','ALL','CASE','WHEN','THEN','ELSE','END','PRIMARY','KEY','FOREIGN','REFERENCES','TRUE','FALSE']),
    yaml: new Set(['true','false','null','yes','no'])
  };

  const LANG_ALIAS = {
    swift: 'swift',
    rs: 'rust', rust: 'rust',
    js: 'js', jsx: 'js', mjs: 'js', cjs: 'js', javascript: 'js',
    ts: 'js', tsx: 'js', typescript: 'js',
    py: 'py', python: 'py',
    go: 'go', golang: 'go',
    c: 'c', h: 'c', cpp: 'c', cc: 'c', cxx: 'c', hpp: 'c', objc: 'c', m: 'c', mm: 'c',
    sh: 'sh', bash: 'sh', zsh: 'sh', shell: 'sh',
    sql: 'sql',
    json: 'json', jsonc: 'json',
    yaml: 'yaml', yml: 'yaml', toml: 'yaml',
    css: 'css', scss: 'css',
    html: 'html', xml: 'html', svg: 'html',
    diff: 'diff', patch: 'diff'
  };

  function isIdentStart(c) {
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c === 95 || c === 36;
  }
  function isIdentChar(c) {
    return isIdentStart(c) || (c >= 48 && c <= 57);
  }
  function isDigit(c) {
    return c >= 48 && c <= 57;
  }

  const MAX_TOKENS = 6000;

  function makeState(frag) {
    return { frag: frag, tokens: 0 };
  }

  function appendTok(state, cls, text) {
    if (!text) return;
    if (!cls || state.tokens >= MAX_TOKENS) {
      state.frag.appendChild(document.createTextNode(text));
      return;
    }
    state.tokens += 1;
    const sp = document.createElement('span');
    sp.className = 'tok-' + cls;
    sp.textContent = text;
    state.frag.appendChild(sp);
  }

  function highlightDiff(src, state) {
    const n = src.length;
    let pos = 0;
    while (pos < n) {
      if (state.tokens >= MAX_TOKENS) {
        appendTok(state, null, src.slice(pos));
        return;
      }
      const nl = src.indexOf('\n', pos);
      const nextPos = nl === -1 ? n : nl + 1;
      const line = src.slice(pos, nextPos);
      if (line.startsWith('+++') || line.startsWith('---') || line.startsWith('@@')) {
        appendTok(state, 'kw', line);
      } else if (line.startsWith('+')) {
        appendTok(state, 'diff-add', line);
      } else if (line.startsWith('-')) {
        appendTok(state, 'diff-del', line);
      } else {
        appendTok(state, null, line);
      }
      pos = nextPos;
    }
  }

  function highlightHTML(src, state) {
    const n = src.length;
    let i = 0;
    while (i < n) {
      if (state.tokens >= MAX_TOKENS) {
        appendTok(state, null, src.slice(i));
        return;
      }
      if (src.startsWith('<!--', i)) {
        const end = src.indexOf('-->', i + 4);
        const stop = end === -1 ? n : end + 3;
        appendTok(state, 'com', src.slice(i, stop));
        i = stop;
      } else if (src[i] === '<') {
        const start = i;
        i++;
        if (i < n && (src[i] === '/' || src[i] === '!')) i++;
        const tagStart = i;
        while (i < n && /[A-Za-z0-9:_-]/.test(src[i])) i++;
        appendTok(state, null, src.slice(start, tagStart));
        appendTok(state, 'kw', src.slice(tagStart, i));
        while (i < n && src[i] !== '>') {
          if (state.tokens >= MAX_TOKENS) {
            appendTok(state, null, src.slice(i));
            return;
          }
          const ch = src[i];
          if (ch === '"' || ch === "'") {
            const q = ch;
            const s0 = i++;
            while (i < n && src[i] !== q) i++;
            if (i < n) i++;
            appendTok(state, 'str', src.slice(s0, i));
          } else if (/[A-Za-z0-9:_-]/.test(ch)) {
            const a0 = i;
            while (i < n && /[A-Za-z0-9:_-]/.test(src[i])) i++;
            appendTok(state, 'attr', src.slice(a0, i));
          } else {
            appendTok(state, null, ch);
            i++;
          }
        }
        if (i < n && src[i] === '>') {
          appendTok(state, null, '>');
          i++;
        }
      } else {
        const next = src.indexOf('<', i);
        const stop = next === -1 ? n : next;
        appendTok(state, null, src.slice(i, stop));
        i = stop;
      }
    }
  }

  function highlightGeneric(src, lang, state) {
    const kwSet = KW[lang] || null;
    const isHashComment = (lang === 'py' || lang === 'sh' || lang === 'yaml');
    const isSlashComment = (lang === 'swift' || lang === 'rust' || lang === 'js' || lang === 'go' || lang === 'c' || lang === 'css' || lang === 'json');
    const isDashComment = (lang === 'sql');
    const n = src.length;
    let i = 0;
    let plainStart = 0;

    function flushPlain(until) {
      if (until > plainStart) {
        appendTok(state, null, src.slice(plainStart, until));
      }
    }

    while (i < n) {
      if (state.tokens >= MAX_TOKENS) {
        flushPlain(n);
        return;
      }
      const ch = src.charCodeAt(i);
      const next = i + 1 < n ? src.charCodeAt(i + 1) : 0;

      // Comments
      if (isSlashComment && ch === 47 && next === 47) { // //
        flushPlain(i);
        const nl = src.indexOf('\n', i + 2);
        const stop = nl === -1 ? n : nl;
        appendTok(state, 'com', src.slice(i, stop));
        i = plainStart = stop;
        continue;
      }
      if (isSlashComment && ch === 47 && next === 42) { // /* ... */
        flushPlain(i);
        const end = src.indexOf('*/', i + 2);
        const stop = end === -1 ? n : end + 2;
        appendTok(state, 'com', src.slice(i, stop));
        i = plainStart = stop;
        continue;
      }
      if (isHashComment && ch === 35) { // #
        flushPlain(i);
        const nl = src.indexOf('\n', i + 1);
        const stop = nl === -1 ? n : nl;
        appendTok(state, 'com', src.slice(i, stop));
        i = plainStart = stop;
        continue;
      }
      if (isDashComment && ch === 45 && next === 45) { // --
        flushPlain(i);
        const nl = src.indexOf('\n', i + 2);
        const stop = nl === -1 ? n : nl;
        appendTok(state, 'com', src.slice(i, stop));
        i = plainStart = stop;
        continue;
      }

      // Strings ("...", '...', `...`)
      if (ch === 34 || ch === 39 || (ch === 96 && (lang === 'js' || lang === 'go' || lang === 'sh'))) {
        // Avoid Rust lifetime 'a
        if (ch === 39 && lang === 'rust' && i + 2 < n && src.charCodeAt(i + 2) !== 39 && src.charCodeAt(i + 1) !== 92) {
          i++;
          continue;
        }
        flushPlain(i);
        const q = ch;
        const s0 = i++;
        while (i < n) {
          const c = src.charCodeAt(i);
          if (c === 92 && i + 1 < n) { i += 2; continue; }
          if (c === q) { i++; break; }
          if (c === 10 && q !== 96) break;
          i++;
        }
        let tokKind = 'str';
        if (lang === 'json') {
          let look = i;
          while (look < n && (src.charCodeAt(look) === 32 || src.charCodeAt(look) === 9)) look++;
          if (look < n && src.charCodeAt(look) === 58) tokKind = 'attr';
        }
        appendTok(state, tokKind, src.slice(s0, i));
        plainStart = i;
        continue;
      }

      // Attributes / decorators / preprocessor (@MainActor, #include)
      if ((ch === 64 && (lang === 'swift' || lang === 'py' || lang === 'js' || lang === 'css')) || (ch === 35 && lang === 'c')) {
        let j = i + 1;
        while (j < n && isIdentChar(src.charCodeAt(j))) j++;
        if (j > i + 1) {
          flushPlain(i);
          appendTok(state, 'attr', src.slice(i, j));
          i = plainStart = j;
          continue;
        }
      }

      // Numbers
      if (isDigit(ch) && (i === 0 || !isIdentChar(src.charCodeAt(i - 1)))) {
        flushPlain(i);
        let j = i + 1;
        while (j < n) {
          const c = src.charCodeAt(j);
          if (isDigit(c) || c === 46 || c === 95 || c === 120 || c === 88 || (c >= 97 && c <= 102) || (c >= 65 && c <= 70)) {
            j++;
          } else {
            break;
          }
        }
        appendTok(state, 'num', src.slice(i, j));
        i = plainStart = j;
        continue;
      }

      // Identifiers & keywords
      if (isIdentStart(ch)) {
        let j = i + 1;
        while (j < n && isIdentChar(src.charCodeAt(j))) j++;
        const word = src.slice(i, j);
        let tokKind = null;
        if (lang === 'sql') {
          if (kwSet.has(word.toUpperCase())) tokKind = 'kw';
        } else if (kwSet && kwSet.has(word)) {
          tokKind = 'kw';
        } else if (lang === 'yaml' && j < n && src.charCodeAt(j) === 58) {
          tokKind = 'attr';
        } else if (lang === 'css' && j < n && src.charCodeAt(j) === 58) {
          tokKind = 'attr';
        } else if (word.length > 1 && word.charCodeAt(0) >= 65 && word.charCodeAt(0) <= 90 && lang !== 'sql' && lang !== 'sh') {
          tokKind = 'type';
        } else if (j < n && src.charCodeAt(j) === 40 && lang !== 'json' && lang !== 'yaml') {
          tokKind = 'fn';
        }
        if (tokKind) {
          flushPlain(i);
          appendTok(state, tokKind, word);
          plainStart = j;
        }
        i = j;
        continue;
      }

      i++;
    }
    flushPlain(n);
  }

  window.__suttoHighlightCode = function(codeEl, rawLang) {
    if (!codeEl || codeEl.dataset.highlighted === 'true') return;
    const lang = LANG_ALIAS[(rawLang || '').toLowerCase()];
    if (!lang) return;
    const src = codeEl.textContent || '';
    if (!src || src.length > 131072) return;

    const frag = document.createDocumentFragment();
    const state = makeState(frag);
    if (lang === 'diff') {
      highlightDiff(src, state);
    } else if (lang === 'html') {
      highlightHTML(src, state);
    } else {
      highlightGeneric(src, lang, state);
    }
    codeEl.textContent = '';
    codeEl.appendChild(frag);
    codeEl.dataset.highlighted = 'true';
  };
})();
