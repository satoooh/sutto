<div align="center">

<img alt="Sutto App Icon" src="docs/images/sutto-icon.png" width="96">

# Sutto

Plain-text and Markdown editor for Apple Silicon Macs.

[![Platform](https://img.shields.io/badge/macOS-14.0%2B%20Apple%20Silicon-000000?style=flat-square&logo=apple&logoColor=white)](https://github.com/satoooh/sutto/releases)
[![Swift](https://img.shields.io/badge/Swift-6%20%7C%20TextKit%202-F05138?style=flat-square&logo=swift&logoColor=white)](#architecture)
[![Bundle](https://img.shields.io/badge/Archive-4.37%20MiB%20arm64-0969DA?style=flat-square)](https://github.com/satoooh/sutto/releases)

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/sutto-split-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/sutto-split-light.png">
  <img alt="Sutto Split View" src="docs/images/sutto-split-light.png" width="920">
</picture>

</div>

---

## Views

| Split view (Dark) | Preview (`⌘R`) |
| :---: | :---: |
| <img alt="Sutto Split Dark" src="docs/images/sutto-split-dark.png" width="440"> | <img alt="Sutto Reading Preview" src="docs/images/sutto-preview-light.png" width="440"> |

---

## What it does

One window holds one file. The titlebar shows only the file name and a view mode switcher. There is no sidebar, status bar, formatting bar, or note database.

- **Opens straight into an editor.** Launch puts the cursor in a blank TextKit 2 view. Sutto does not create a `WKWebView` until you open Markdown preview.
- **Switches view with one shortcut.** Press `⌘R` to switch between Edit and Preview. Press `⇧⌘R` to open or close Split View. Preview centers text in a 40-character column and syncs scroll position with the editor.
- **Follows macOS interface conventions.** The layout uses a 4 pt / 8 pt spacing grid, the macOS type ramp (`26 / 22 / 17 / 15 / 13 / 12 pt`), and a transparent `.fullSizeContentView` titlebar that blends with the document at scroll `y = 0` and reveals a frosted titlebar backdrop when you scroll. Keyboard switches (`⌘R`, `⇧⌘R`, arrow keys) snap in `0 ms` and preserve focus. Pointer clicks on the 26 pt mode switcher animate with a spring. Hovering the 1 pt split divider shows a 4 × 32 pt grip, and double-clicking resets the split to 50/50. Zooming (`⌘+`, `⌘-`, `⌘0`) shows a 28 pt percentage badge and posts a VoiceOver announcement. Colors follow `NSColor.controlAccentColor`, Increase Contrast, Reduce Transparency, Reduce Motion, and WCAG AA contrast ratios.
- **Preserves original files.** Saves keep UTF-8 BOM, LF / CRLF / CR / mixed line endings, trailing newline state, symlinks, POSIX permissions, and extended attributes using `NSFileCoordinator` and `F_FULLFSYNC`. Invalid UTF-8 fails to open instead of replacing bytes with `U+FFFD`. External edits trigger a conflict sheet before overwriting.
- **Handles Japanese IME directly.** Marked text defers `⌘R`, `⇧⌘R`, `⌘S`, and both Markdown and plain-text live split updates until composition commits. Menus and alerts are localized in Japanese and English (`ja.lproj`, `en.lproj`).

---

## Performance

Measured on Apple M5 Max (`arm64`), 120 Hz display, local SSD, Release build (`v1.3.0`). Launch, editor memory, and 60 s idle CPU come from `v1.1.0`; rendering, fast path, split update, typing, split memory, and archive size are measured on `v1.3.0`.

| Metric | Target | Measured |
| --- | ---: | ---: |
| Repeated process launch to cursor (30 runs, p95) | <= 300 ms | **174.8 ms** |
| Edit and layout commit, 100 KiB Japanese doc, Editor (p95) | <= 8.33 ms | **4.10 ms** (p50 1.61 ms) |
| Edit and layout commit, 100 KiB Japanese doc, Split (p95) | <= 8.33 ms | **5.33 ms** (p50 2.57 ms) |
| Editor-only memory (10 s settled, no WebView) | <= 50 MiB | **25.3 MiB** |
| 100 KiB C Markdown full render and source map (p95) | <= 5 ms | **1.74 ms** (p50 0.87 ms) |
| 100 KiB incremental single-line paragraph fast path (docs without `]:`, p95) | — | **0.014 ms** (14.3 µs, 60.6× vs render, 64.5× vs render + diff) |
| First preview from switch (100 KiB doc, p95) | <= 500 ms | **217.8 ms** (p50 201.8 ms) |
| Split live update after edit (100 KiB doc, p95) | <= 100 ms | **10.99 ms** (p50 5.99 ms) |
| Incremental DOM patch (single block, p95) | <= 3 ms | **< 1.00 ms** (p95 0.00 ms) |
| Split memory (app + 3 WebKit helpers) | <= 150 MiB | **134.0 MiB** |
| Idle CPU after split render (60 s window) | < 0.50% | **0.23%** |
| Distribution archive (`Sutto-1.4.0-arm64.zip`, with Sparkle 2) | <= 20 MiB | **4.37 MiB** |

Run the full acceptance suite locally:

```sh
bash scripts/build-app.sh 1.4.0
bash scripts/bench-v10.sh 60
```

---

## Install and build

### Download from GitHub Releases

Download `Sutto-<version>-arm64.zip` from [Releases](https://github.com/satoooh/sutto/releases) and move `Sutto.app` to `/Applications`. Releases built with `SUPublicEDKey` check for updates over HTTPS using Sparkle 2 with EdDSA signature and signed-feed verification (`SUSendProfileInfo` is disabled, automatic installation is disabled, and automatic checks can be toggled under **Sutto > Automatically Check for Updates**).

If you run an unsigned ad-hoc build from source or an earlier unnotarized archive, macOS Gatekeeper will quarantine the app until cleared.

See [docs/RELEASING.md](docs/RELEASING.md) for Developer ID signing, Apple Notarization, Sparkle EdDSA keys, and Homebrew Tap setup.

### Build from source

Requires an Apple Silicon Mac (`arm64`), macOS 14.0+, and Xcode / Swift 6.

```sh
bash scripts/verify.sh 1.4.0
open build/Sutto.app
```

---

## Optional offline extensions

All extensions start **off** and persist app-wide under **View > Extensions** (**表示 > 拡張機能**). Sutto loads bundled scripts only when an extension is enabled and matching syntax appears in the document.

| Extension | Enabled | Disabled or error |
| --- | --- | --- |
| **GitHub Alerts** | Callouts for `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]` | Standard blockquote |
| **TeX Math (KaTeX)** | Inline `$…$`, standalone `$$` blocks, and ```` ```math ```` blocks (`trust: false`) | Original source text |
| **Mermaid Diagrams** | ```` ```mermaid ```` blocks (`securityLevel: 'strict'`, `htmlLabels: false`) with native hang watchdog | Original code block |

Preview runs offline under a strict CSP (`default-src 'none'; img-src 'none'; connect-src 'none'`), loads assets only from the app bundle over `sutto-asset://`, supports `#fragment` heading links, and opens external links only for HTTP(S).

---

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘N` / `⌘O` | New document / Open file |
| `⌘S` / `⇧⌘S` | Save / Save As (`.md` default, `.txt` supported) |
| `⌘R` | Toggle Edit and Preview (from Split, switch to Preview) |
| `⇧⌘R` | Toggle Split View (returns to previous single view) |
| `⌘F` / `⌥⌘F` | Find / Find and Replace |
| `⌘+` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Actual Size |

---

## Architecture

- **`Sources/CMD4C`**: Vendored MD4C 0.6.0 with exact source-span hooks (`md_parse_sutto`), single-dollar disambiguation, standalone `$$` fence parsing, UTF-8 heading slugs, and a single-pass C HTML renderer (`sutto_md4c.c`).
- **`Sources/SuttoCore`**: Pure Swift core containing `DocumentCodec`, `AtomicFileWriter`, `RecoveryDraftStore`, `DisplayModeStateMachine`, `BlockDiffer`, `PreviewPipeline`, `ScrollSyncState`, `PreviewSecurityPolicy`, `WebViewEvictionPolicy`, and `MermaidWatchdogPolicy`.
- **`Sources/SuttoApp`**: Native AppKit shell with `SuttoTextView`, `SuttoDocument`, `SuttoTheme`, `SuttoModeControl`, `SuttoMeltingHeaderView`, `SuttoZoomPillView`, `SuttoTooltipPopover`, `PlainTextReadView`, and `MarkdownPreviewController`.
- **`Resources/`**: `en.lproj` and `ja.lproj` localizations, third-party notices, and bundled KaTeX 0.19.1 + Mermaid 12.4.1 verified against `Resources/Extensions/SHA256SUMS` during build.
