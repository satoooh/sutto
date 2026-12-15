# Sutto

Open, write, and preview plain text and Markdown on Apple Silicon Macs.

Sutto opens to a blank editor with cursor focus, keeps one window per file with no sidebar or status bar, switches to Markdown preview with `⌘R`, and opens live split view with `⇧⌘R`.

## Requirements

- Apple Silicon Mac (`arm64`)
- macOS 14.0 or later
- Swift 6 / Xcode toolchain to build from source

## Build and run

Run unit tests, build `build/Sutto.app`, and package `build/Sutto-<version>-arm64.zip`:

```sh
bash scripts/verify.sh 1.0.0
open build/Sutto.app
```

When downloading a prebuilt archive from GitHub Releases, remove the quarantine attribute because the build is ad-hoc signed:

```sh
xattr -d com.apple.quarantine Sutto.app
open Sutto.app
```

## Extensions

All preview extensions are off by default and persist app-wide under **View > Extensions**:

- **GitHub Alerts**: Recognizes `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, and `[!CAUTION]` blockquotes.
- **TeX Math (KaTeX)**: Renders inline `$…$`, standalone `$$` display blocks, and ```` ```math ```` blocks offline with `trust: false`. Inline code, normal code blocks, escaped `\$`, and currency expressions (such as `$5 and $10`) stay plain text. If prose mixes a bare `$` with a later trailing `$` on the same line, escape the currency sign as `\$`.
- **Mermaid Diagrams**: Renders ```` ```mermaid ```` blocks offline with `securityLevel: 'strict'`. Invalid syntax falls back to the original code block without modals.

KaTeX and Mermaid assets load lazily only when the extension is enabled and matching syntax exists in the document.

## Architecture

- `Sources/CMD4C`: Vendored MD4C 0.6.0 with local patches for exact block source spans (`md_parse_sutto`), inline `$` closer disambiguation (`ISALNUM`), and standalone `$$` fenced display blocks, paired with a single-pass C HTML renderer (`sutto_md4c.c`).
- `Sources/SuttoCore`: Pure Swift modules for strict UTF-8 decoding, lossless BOM and line-ending round-tripping (`DocumentCodec`), coordinated atomic saves (`AtomicFileWriter`), crash-recovery drafts (`RecoveryDraftStore`), mode transitions (`DisplayModeStateMachine`), multi-hunk block diffing (`BlockDiffer`), ordered incremental preview updates (`PreviewPipeline`), scroll sync, security allowlists, and `WKWebView` eviction.
- `Sources/SuttoApp`: Native AppKit shell using explicit TextKit 2 (`SuttoTextView`), `NSDocument` (`SuttoDocument`), native read-only `.txt` viewing (`PlainTextReadView`), and a lazy offline `WKWebView` (`MarkdownPreviewController`) with bundle-only `sutto-asset://` loading and strict CSP.
- `Resources/Extensions`: Bundled KaTeX 0.19.1 and Mermaid 12.4.1 verified by `Resources/Extensions/SHA256SUMS` during `scripts/build-app.sh`.

## Keyboard shortcuts

- `⌘N`: New document
- `⌘O`: Open file
- `⌘S` / `⇧⌘S`: Save / Save As
- `⌘R`: Toggle Edit and Preview (from Split, switch to Preview)
- `⇧⌘R`: Toggle Split view (restores previous single view)
- `⌘F` / `⌥⌘F`: Find / Find and Replace
- `⌘+` / `⌘-` / `⌘0`: Zoom In / Zoom Out / Actual Size

## Benchmarks

Run the full acceptance benchmark suite against the Release app bundle:

```sh
bash scripts/build-app.sh 1.0.0
bash scripts/bench-v10.sh 60
```
