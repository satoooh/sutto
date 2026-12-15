<div align="center">

<img alt="Sutto App Icon" src="docs/images/sutto-icon.png" width="96">

# Sutto（スッと）

**開いて、すぐ書く。ひと押しで読む。**

Open, write, and preview plain text and Markdown on Apple Silicon Macs — built natively with Swift, AppKit, TextKit 2, and MD4C.

[![Platform](https://img.shields.io/badge/macOS-14.0%2B%20Apple%20Silicon-000000?style=flat-square&logo=apple&logoColor=white)](https://github.com/satoooh/sutto/releases)
[![Swift](https://img.shields.io/badge/Swift-6%20%7C%20TextKit%202-F05138?style=flat-square&logo=swift&logoColor=white)](#architecture)
[![Bundle](https://img.shields.io/badge/Archive-3.14%20MiB%20arm64-0969DA?style=flat-square)](https://github.com/satoooh/sutto/releases)

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/sutto-split-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/sutto-split-light.png">
  <img alt="Sutto Split View" src="docs/images/sutto-split-light.png" width="920">
</picture>

</div>

---

## Views

| Split View (Dark) | Reading Preview (`⌘R`) |
| :---: | :---: |
| <img alt="Sutto Split Dark" src="docs/images/sutto-split-dark.png" width="440"> | <img alt="Sutto Reading Preview" src="docs/images/sutto-preview-light.png" width="440"> |

---

## Design & Craft

Sutto strips away sidebars, status bars, formatting toolbars, and workspace databases so a single window holds just your document title and a mode switcher:

- **Instant blank canvas** — Launches straight into a focused TextKit 2 editor without creating a `WKWebView` until you preview.
- **One keystroke to read or split** — `⌘R` switches between Edit and a centered ~40-character reading column; `⇧⌘R` opens live side-by-side Split View with incremental DOM patching and scroll sync.
- **Restrained, responsive interactions** — Keyboard shortcuts (`⌘R`, `⇧⌘R`) switch with zero transition animation (`0 ms`). Pointer clicks on the capsule switcher use an optically balanced SF Symbol triad (regular → semibold/filled on active, preserving natural aspect ratio), tactile press feedback (`scale(0.965)`), an interruptible `180 ms` `cubic-bezier(0.23, 1, 0.32, 1)` pill glide, and an origin-aware keycap tooltip (`420 ms` initial delay, `0 ms` instant handoff between adjacent segments, screen-edge clamped), with full VoiceOver radio-group accessibility. Double-clicking the split divider snaps back to 50/50. In Preview, code blocks crossfade their language label into a pinned hover Copy button with a `blur(2px)` copy-to-check transition, headings reveal an out-of-flow link icon button on hover, external links carry a subtle nudging arrow icon, and task lists use crisp high-contrast optical checkboxes. All motion honors macOS Reduce Motion.
- **Zero data loss** — Preserves UTF-8 BOM, LF / CRLF / CR / mixed line endings, trailing newline state, symlinks, POSIX permissions, and extended attributes via `NSFileCoordinator` + `F_FULLFSYNC`. Rejects invalid UTF-8 rather than silently substituting `U+FFFD`. Detects external edits before saving and never overwrites them silently.
- **Japanese IME native** — Defers `⌘R`, `⇧⌘R`, `⌘S`, and live preview updates while marked text is active, flushing cleanly on commit. Localized in Japanese and English (`ja.lproj` / `en.lproj`).

---

## Performance

Measured on Apple M5 Max (`arm64`), 120 Hz ProMotion display, Release build (`v1.2.0`; full 60 s suite verified on `v1.1.0` and re-measured on `v1.2.0` for edit/layout and archive size), local SSD:

| Metric | Target | Measured |
| --- | ---: | ---: |
| Repeated process launch to cursor (30 runs, p95) | <= 300 ms | **174.8 ms** |
| Main-thread edit + layout commit, 100 KiB Japanese doc — Editor (p95) | <= 8.33 ms (120 Hz budget) | **4.92 ms** |
| Main-thread edit + layout commit, 100 KiB Japanese doc — Split (p95) | <= 8.33 ms (120 Hz budget) | **6.17 ms** |
| Editor-only memory (10 s settled, no WebView) | <= 50 MiB | **25.3 MiB** |
| 100 KiB C Markdown render + source map (p95) | <= 5 ms | **0.87 ms** |
| First preview from switch (100 KiB doc, p95) | <= 500 ms | **226.4 ms** |
| Split live update after edit (100 KiB doc, p95) | <= 100 ms | **59.1 ms** |
| Incremental DOM patch (single block, p95) | <= 3 ms | **1.00 ms** |
| Split memory (app + 3 WebKit helpers) | <= 150 MiB | **122.2 MiB** |
| Idle CPU after split render (60 s window) | < 0.50% | **0.23%** |
| Distribution archive (`Sutto-1.2.0-arm64.zip`) | <= 20 MiB | **3.14 MiB** |

Reproduce the full acceptance suite locally:

```sh
bash scripts/build-app.sh 1.2.0
bash scripts/bench-v10.sh 60
```

---

## Install & Build

### Download from GitHub Releases

Download `Sutto-<version>-arm64.zip` from [Releases](https://github.com/satoooh/sutto/releases), unzip `Sutto.app`, and clear the quarantine attribute (builds are ad-hoc signed):

```sh
xattr -d com.apple.quarantine Sutto.app
open Sutto.app
```

### Build from Source

Requires an Apple Silicon Mac (`arm64`), macOS 14.0+, and Xcode / Swift 6.

```sh
bash scripts/verify.sh 1.2.0
open build/Sutto.app
```

---

## Optional Offline Extensions

All extensions default to **off**, persist app-wide under **View > Extensions** (**表示 > 拡張機能**), and load bundled assets lazily only when enabled and present in the document:

| Extension | Enabled behavior | Disabled / Error behavior |
| --- | --- | --- |
| **GitHub Alerts** | Styled callouts with icons for `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]` | Standard blockquote |
| **TeX Math (KaTeX)** | Inline `$…$`, standalone `$$` fences, and ```` ```math ```` rendered offline (`trust: false`) | Original source visible |
| **Mermaid Diagrams** | ```` ```mermaid ```` blocks rendered offline (`securityLevel: 'strict'`, `htmlLabels: false`) with native hang watchdog | Original code block visible |

Everything runs 100% offline with a strict CSP (`default-src 'none'; img-src 'none'; connect-src 'none'`), bundle-only `sutto-asset://` loading, heading anchor `#fragment` navigation, and HTTP(S)-only external link opening.

---

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘N` / `⌘O` | New document / Open file |
| `⌘S` / `⇧⌘S` | Save / Save As (`.md` default, `.txt` supported) |
| `⌘R` | Toggle Edit and Preview (from Split, switch to Preview) |
| `⇧⌘R` | Toggle Split View (restores previous single view) |
| `⌘F` / `⌥⌘F` | Find / Find and Replace |
| `⌘+` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Actual Size |

---

## Architecture

- **`Sources/CMD4C`** — Vendored MD4C 0.6.0 with exact source-span hooks (`md_parse_sutto`), single-dollar disambiguation, standalone `$$` fence parsing, collision-free UTF-8 heading slugs, and a single-pass C HTML renderer (`sutto_md4c.c`).
- **`Sources/SuttoCore`** — Pure Swift core: strict lossless `DocumentCodec`, coordinated `AtomicFileWriter`, `RecoveryDraftStore`, `DisplayModeStateMachine`, multi-hunk `BlockDiffer`, ordered `PreviewPipeline`, `ScrollSyncState`, `PreviewSecurityPolicy`, `WebViewEvictionPolicy`, and `MermaidWatchdogPolicy`.
- **`Sources/SuttoApp`** — Native AppKit shell: explicit TextKit 2 `SuttoTextView`, `NSDocument` `SuttoDocument`, unified `SuttoTheme`, tactile `SuttoModeControl`, native read-only `PlainTextReadView`, and lazy `WKWebView` `MarkdownPreviewController`.
- **`Resources/`** — `en.lproj` / `ja.lproj` localizations, third-party notices, and bundled KaTeX 0.19.1 + Mermaid 12.4.1 verified by `Resources/Extensions/SHA256SUMS` on every build.
