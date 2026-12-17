<div align="center">

<img alt="Sutto App Icon" src="docs/images/sutto-icon.png" width="96">

# Sutto

**Open a file. Write immediately. Press `⌘R` to read it.**

A native plain-text and Markdown editor for Apple Silicon Macs — built with Swift 6, AppKit, TextKit 2, and a single-pass C parser.

[![Platform](https://img.shields.io/badge/macOS-14.0%2B%20Apple%20Silicon-000000?style=flat-square&logo=apple&logoColor=white)](https://github.com/satoooh/sutto/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-2ea44f?style=flat-square)](LICENSE)
[![Swift](https://img.shields.io/badge/Swift-6%20%7C%20TextKit%202-F05138?style=flat-square&logo=swift&logoColor=white)](#architecture)
[![Bundle](https://img.shields.io/badge/Archive-5.20%20MiB%20arm64-0969DA?style=flat-square)](https://github.com/satoooh/sutto/releases)

```sh
brew install --cask satoooh/tap/sutto
```

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/sutto-split-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/sutto-split-light.png">
  <img alt="Sutto Split View" src="docs/images/sutto-split-light.png" width="920">
</picture>

</div>

---

## Views

| Split view (Dark) | Preview (`⌘R`) | Settings (`⌘,`) |
| :---: | :---: | :---: |
| <img alt="Sutto Split Dark" src="docs/images/sutto-split-dark.png" width="300"> | <img alt="Sutto Reading Preview" src="docs/images/sutto-preview-light.png" width="300"> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/sutto-settings-dark.png"><source media="(prefers-color-scheme: light)" srcset="docs/images/sutto-settings-light.png"><img alt="Sutto Settings" src="docs/images/sutto-settings-light.png" width="260"></picture> |

---

## What it does

One window holds one file. The titlebar shows only the file name and a compact icon-only mode switcher that fades quietly while you type. There is no sidebar, status bar, formatting bar, or note database.

- **Opens straight into an editor with viewport-only Markdown highlighting.** Launch puts the cursor in a blank TextKit 2 view. Markdown syntax highlighting renders purely via TextKit 2 color rendering attributes over the visible viewport (never mutating `NSTextStorage` or Undo, and using a fast fence index across arbitrarily long code blocks), paired with non-intrusive smart editing (list/quote Enter continuation, `Tab`/`⇧Tab` list indent, Markdown table `Tab`/`⇧Tab`/`Return` cell navigation, `⌘B`/`⌘I`/`⌘E`/`⌘K` formatting, delimiter wrapping, and guarded URL paste linkification). Toggle **View → Wrap Lines** any time while staying on TextKit 2.
- **Switches view with one shortcut.** Press `⌘R` to switch between Edit and Preview, `⇧⌘R` for Split View, `⇧⌘O` for the instant zero-animation Quick Outline, `⌘L` for Go to Line, `⇧⌘I` for a transient character/word/reading-time pill, or `⌘F` directly inside Preview to highlight matches with the CSS Custom Highlight API (with `5000+` cap indication). Standard Markdown preview includes GFM tables, task lists (clickable with accessible labels and Undo-able source updates), **GFM footnotes** (`[^1]` with smooth jump & back-references), and **YAML frontmatter** (collapsible metadata disclosure at byte 0, excluded from Outline). Click relative `.md` links (including `#heading` anchors) to open sibling docs inside the same folder, or `⌥+Click` a paragraph in Preview to jump straight to its source block. Code blocks in Preview highlight offline with a ~12 KiB (~3.5 KiB gzipped) lazy-loaded, time-sliced tokenizer.
- **Native macOS Settings (`⌘,`).** Uses a 3-tab `.preference` toolbar (`General`, `Preview`, `System`, switchable via `⌘1`–`⌘3`) with visual System / Light / Dark appearance preview cards, **Editor Font** (`SF Mono` / `SF Pro` / `Menlo`), **Line Width** (`Narrow` / `Standard` / `Wide`), **Tab Width** (`2` / `4` spaces), native `NSSwitch` rows, CLI installer status, and Sparkle 2 automatic update controls.
- **Exports cleanly with Edit / Split / Preview parity.** Press `⌘P` to print or `⇧⌘E` to export clean vector PDFs (with light-paper `@media print` pagination even when editing in Dark Mode, rendering enabled KaTeX math, Mermaid diagrams, and pure-SVG Markmap mind maps identically from Edit, Split, or Preview mode, with automatic Landscape pages for wide whole-document mind maps). Press `⌥⌘C` to copy selection or full Markdown as Rich Text (RTF + HTML for Slack, Google Docs, Mail, and Notes) or `⇧⌥⌘C` for clean semantic HTML.
- **Follows macOS interface conventions.** The layout uses a 4 pt / 8 pt spacing grid, the macOS type ramp (`26 / 22 / 17 / 15 / 13 / 12 pt`), and a transparent `.fullSizeContentView` titlebar that blends with the document at scroll `y = 0` and reveals a frosted titlebar backdrop when you scroll. Keyboard switches (`⌘R`, `⇧⌘R`, arrow keys) snap in `0 ms` and preserve focus. Pointer clicks on the compact 92 × 26 pt icon-only mode switcher animate with a spring, and typing in Edit mode gently fades the switcher out of the way until you hover or switch modes. Hovering the 1 pt split divider shows a 4 × 32 pt grip, and double-clicking resets the split to 50/50. Zooming (`⌘+`, `⌘-`, `⌘0`) shows a 28 pt percentage badge and posts a VoiceOver announcement. Colors follow `NSColor.controlAccentColor`, Increase Contrast, Reduce Transparency, Reduce Motion, and WCAG AA contrast ratios.
- **Preserves original files, autosaves, auto-reloads, and inspects non-UTF-8 safely.** Untitled windows stay unsaved until your first `⌘S` (backed by an asynchronous local crash-recovery draft whose mixed-line-ending metadata is LZFSE-compressed). Once a file exists on disk, Sutto autosaves edits after a short idle pause off the main thread without blocking typing or Japanese IME. Unmodified files changed externally (e.g. `git checkout` or external tools) reload automatically while preserving scroll position; dirty files pause autosave and trigger a conflict sheet on explicit save instead of overwriting. Saves keep UTF-8 BOM, LF / CRLF / CR / mixed line endings, trailing newline state, symlinks, POSIX permissions, and extended attributes using `NSFileCoordinator` and `F_FULLFSYNC`. Non-UTF-8 files (`Shift_JIS`, `EUC-JP`, `UTF-16 LE/BE`, `ISO-8859-1`) can be inspected explicitly in **read-only mode** and exported via **Save UTF-8 Copy…** without ever modifying the original bytes.
- **Renders local media offline and blocks remote media by default.** Drag images or videos onto the editor — or press `⌘V` with a screenshot on the clipboard — to save locally (`assets/sutto-*.png` with `O_EXCL` collision safety) and insert clean relative Markdown at the caret; drop text or code files to open them in new windows. Local images and videos inside the document folder (or dropped/pasted during the session) stream from `sutto-asset:///doc-media/` with HTTP 206 byte-range support and file-identity checks. Remote HTTPS images and videos (`![alt](https://…)`) start **off** by default for new installs (zero network traffic from opened files); click **Load remote media** inline to allow them for the current document only, or enable globally in **Settings (`⌘,`) → Preview** (with document-wide `no-referrer` policy).
- **Integrates with Finder and Terminal.** Includes a sandboxed macOS Quick Look Preview Extension (`SuttoQuickLook.appex`) for instant Spacebar Markdown previews in Finder (enable once in **System Settings → General → Login Items & Extensions → Quick Look → Sutto** on macOS 15+, or **Privacy & Security → Extensions → Quick Look** on macOS 14; see **Help → Quick Look Setup Guide…**), and the `sutto` CLI launcher (`sutto README.md`, `git diff | sutto`, `cat notes.md | sutto -`) installed automatically via Homebrew Cask or with one click in **Settings (`⌘,`)**.
- **Handles Japanese IME directly.** Marked text defers `⌘R`, `⇧⌘R`, `⌘S`, autosave, clean auto-reload, and live split updates until composition commits, and suppresses smart-editing triggers, Quick Outline, and preview task/jump actions while composing. Menus, alerts, and Settings (`⌘,`) are localized in Japanese and English (`ja.lproj`, `en.lproj`), with live System / Light / Dark appearance switching.

---

## Performance

Measured on Apple M5 Max (`arm64`), 120 Hz display, local SSD, Release build — all rows measured together on **`v1.9.2`**.

| Metric | Target | Measured |
| --- | ---: | ---: |
| Repeated process launch to cursor (30 runs, spawn-to-ready incl. `dyld`, p95) | <= 300 ms | **241.12 ms** (p50 197.23 ms) |
| Edit and layout commit, 100 KiB Japanese doc, Editor (p95) | <= 8.33 ms | **1.93 ms** (p50 1.50 ms) |
| Edit and layout commit, 100 KiB Japanese doc, Split (p95) | <= 8.33 ms | **2.64 ms** (p50 2.07 ms) |
| Editor-only memory (10 s settled, no WebView) | <= 50 MiB | **32.17 MiB** |
| 100 KiB C Markdown full render and source map (p95) | <= 5 ms | **0.96 ms** (p50 0.90 ms) |
| 100 KiB incremental single-line paragraph fast path (docs without `]:` / `[^`, p95) | — | **0.015 ms** (15.2 µs, 61.4× vs render, 65.0× vs render + diff) |
| First preview from switch (100 KiB doc, p95) | <= 500 ms | **228.76 ms** (p50 216.69 ms) |
| Split live update after edit (100 KiB doc, p95) | <= 100 ms | **30.26 ms** (p50 9.23 ms) |
| Incremental DOM patch (single block, p95) | <= 3 ms | **1.00 ms** (p50 0.00 ms) |
| Split memory (app + 3 WebKit helpers) | <= 150 MiB | **147.77 MiB** |
| Idle CPU after split render (60 s window) | < 0.50% | **0.35%** |
| Distribution archive (`Sutto-1.9.2-arm64.zip`, with Sparkle 2 + Quick Look) | <= 20 MiB | **5.20 MiB** |

Run the full acceptance suite locally:

```sh
bash scripts/build-app.sh 1.9.2
bash scripts/bench-v10.sh 60
```

---

## Install and build

### Install via Homebrew

```sh
brew install --cask satoooh/tap/sutto
```

Installs both `/Applications/Sutto.app` (with Quick Look preview extension) and the `sutto` CLI on your `PATH`.

### Download from GitHub Releases

Download `Sutto-<version>-arm64.zip` from [Releases](https://github.com/satoooh/sutto/releases) and move `Sutto.app` to `/Applications`. Signed releases check for and automatically download updates over HTTPS using Sparkle 2 with EdDSA signature, bundle ID, and signed-feed verification (`SUSendProfileInfo` is disabled). You can toggle automatic checks and automatic downloads any time under **Sutto > Settings… (`⌘,`)**.

If you run an unsigned ad-hoc build from source or an earlier unnotarized archive, macOS Gatekeeper will quarantine the app until cleared.

See [docs/RELEASING.md](docs/RELEASING.md) for Developer ID signing, Apple Notarization, Sparkle EdDSA keys, and Homebrew Tap setup.

### Build from source

Requires an Apple Silicon Mac (`arm64`), macOS 14.0+, and Xcode / Swift 6.

```sh
bash scripts/verify.sh 1.9.2
open build/Sutto.app
```

---

## Optional offline extensions

All extensions start **off** and persist app-wide under **Settings (`⌘,`) > Preview** or **View > Extensions** (**表示 > 拡張機能**). Sutto loads bundled scripts only when an extension is enabled and matching syntax appears in the document.

| Extension | Enabled | Disabled or error |
| --- | --- | --- |
| **GitHub Alerts** | Callouts for `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]` | Standard blockquote |
| **TeX Math (KaTeX)** | Inline `$…$`, standalone `$$` blocks, and ```` ```math ```` blocks (`trust: false`) | Original source text |
| **Mermaid Diagrams** | ```` ```mermaid ```` blocks (`securityLevel: 'strict'`, `htmlLabels: false`) with native hang watchdog | Original code block |
| **Markmap Mind Maps** | ```` ```markmap ```` blocks (with Markdown highlighting & smart list editing inside the fence) and whole-document Mind Map view (`⇧⌘M`, live in Split View) rendered as interactive pure SVG (folding with `+N` badges, drag-pan, pinch-zoom, Right / Balanced layout, `⌥+Click` line jump, and vector PDF export) | Original code block |

Preview runs under a strict CSP (`default-src 'none'; connect-src 'none'; script-src 'nonce-…' sutto-asset:`), loads extension scripts only from the app bundle over `sutto-asset://`, serves authorized local media over `sutto-asset:///doc-media/`, supports `#fragment` heading links and same-directory relative `.md` links, and opens external links only for HTTP(S). Remote HTTPS media is **off by default** (`img-src sutto-asset:; media-src sutto-asset:`) with a per-document **Load remote media** button or global toggle in **Settings (`⌘,`)**. Sparkle update checks are separate from document preview and can be disabled in **Settings (`⌘,`) → System**.

---

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘,` (`⌘1`–`⌘3`) | Open Settings / switch General, Preview, and System tabs |
| `⌘N` / `⌘O` | New document / Open file |
| `⌘S` / `⇧⌘S` | Save / Save As (`.md` default, `.txt` supported) |
| `⇧⌘E` / `⌘P` | Export as PDF / Print |
| `⌥⌘C` / `⇧⌥⌘C` | Copy as Rich Text / Copy as HTML |
| `⌘R` | Toggle Edit and Preview (from Split, switch to Preview) |
| `⇧⌘R` | Toggle Split View (returns to previous single view) |
| `⇧⌘M` | Toggle Mind Map View (whole-document Markmap in Preview or Split View) |
| `⇧⌘O` / `⌘L` / `⇧⌘I` | Quick Outline / Go to Line / Document Statistics |
| `⌘B` / `⌘I` / `⌘E` / `⌘K` | Bold / Italic / Inline Code / Insert Link |
| `⌥+Click` (in Preview) | Jump from Preview paragraph to Editor source line |
| `⌘F` / `⌥⌘F` | Find (Editor & Preview) / Find and Replace |
| `⌘+` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Actual Size |

---

## Architecture

- **`Sources/CMD4C`**: Vendored MD4C 0.6.0 with exact source-span hooks (`md_parse_sutto`), single-dollar disambiguation, standalone `$$` fence parsing, UTF-8 heading slugs, and a single-pass C HTML renderer (`sutto_md4c.c`).
- **`Sources/SuttoCore`**: Pure Swift core containing `DocumentCodec`, `AtomicFileWriter`, `RecoveryDraftStore`, `DisplayModeStateMachine`, `BlockDiffer`, `PreviewPipeline`, `MarkmapParser`, `ScrollSyncState`, `PreviewSecurityPolicy`, `WebViewEvictionPolicy`, and `MermaidWatchdogPolicy`.
- **`Sources/SuttoApp`**: Native AppKit shell with `SuttoTextView`, `SuttoDocument`, `SuttoTheme`, `SuttoModeControl`, `SuttoMeltingHeaderView`, `SuttoZoomPillView`, `SuttoTooltipPopover`, `SuttoSettingsWindowController`, `SuttoExportController`, `PlainTextReadView`, and `MarkdownPreviewController`.
- **`Sources/SuttoQuickLook`**: Sandboxed macOS Quick Look Preview Extension (`SuttoQuickLook.appex`) for instant Finder Spacebar Markdown previews.
- **`Resources/`**: `en.lproj` and `ja.lproj` localizations, third-party notices, and bundled KaTeX 0.19.1 + Mermaid 12.4.1 + pure-SVG Markmap renderer verified against `Resources/Extensions/SHA256SUMS` during build.
