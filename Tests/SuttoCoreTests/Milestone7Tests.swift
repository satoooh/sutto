import Darwin
import Foundation
import SuttoCore
import Testing

@Suite("v1.7.0 Export HTML, Document Stats, and Clipboard Image Policy")
struct Milestone7Tests {
    @Test("DocumentStats computes accurate counts and reading time for empty, ASCII, Japanese, trailing newline, U+2028, decimals, and half-width kana")
    func documentStatsAccuracy() {
        #expect(DocumentStats.compute(for: "") == .empty)

        // Trailing newline ends the last line instead of adding a phantom extra line
        #expect(DocumentStats.compute(for: "a\n").lines == 1)
        #expect(DocumentStats.compute(for: "\n\n\n").lines == 3)
        #expect(DocumentStats.compute(for: "line1\u{2028}line2").lines == 2)

        let english = "Hello world!\nIt's a well-tested 3.14 editor.\n"
        let enStats = DocumentStats.compute(for: english)
        #expect(enStats.lines == 2)
        #expect(enStats.words == 7) // Hello, world, It's, a, well-tested, 3.14, editor
        #expect(enStats.estimatedReadingMinutes == 1)

        // CJK middle dot `・` is excluded; half-width katakana `ﾃｽﾄ` counts each kana unit
        let japanese = "スッと開いて・すぐ書ける。\nMarkdown ﾃｽﾄ\n"
        let jaStats = DocumentStats.compute(for: japanese)
        #expect(jaStats.lines == 2)
        // 11 hiragana/katakana/kanji (ス,ッ,と,開,い,て,す,ぐ,書,け,る) + Markdown (1) + ﾃ,ｽ,ﾄ (3) = 15
        #expect(jaStats.words == 15)
        #expect(jaStats.estimatedReadingMinutes == 1)

        let longJapanese = String(repeating: "あ", count: 1050)
        #expect(DocumentStats.compute(for: longJapanese).estimatedReadingMinutes == 3)
    }

    @Test("MarkdownExportHTML produces clean semantic HTML with restored images, safe rich-text HTML, and strict-CSP print-ready standalone HTML")
    func exportHTMLSafetyAndStructure() {
        let md = """
        # Release <Notes> & "More"

        > [!TIP]
        > Fast & clean **Markdown** with [link](https://example.com), ![cat](https://example.com/a.png), and <script>alert(1)</script>.

        - [x] Done task
        """
        let settings = ExtensionSettings(githubAlertsEnabled: true, texMathEnabled: false, mermaidEnabled: false)
        let rendered = MarkdownRenderer.render(md, settings: settings)

        let semantic = MarkdownExportHTML.buildCleanSemanticHTML(from: rendered)
        #expect(semantic.contains("<h1"))
        #expect(semantic.contains("<strong>Markdown</strong>"))
        #expect(semantic.contains("sutto-alert-tip"))
        #expect(semantic.contains("<img src=\"https://example.com/a.png\" alt=\"cat\">"))
        #expect(!semantic.contains("data-task-rel-utf16"))
        #expect(!semantic.contains("<script>"))
        #expect(semantic.contains("&lt;script&gt;"))

        // Rich text HTML keeps placeholders so NSAttributedString(html:) never triggers synchronous remote HTTP fetches
        let rich = MarkdownExportHTML.buildRichTextHTML(from: rendered)
        #expect(rich.contains("<!DOCTYPE html>"))
        #expect(rich.contains("font-family:"))
        #expect(rich.contains("<strong>Markdown</strong>"))
        #expect(!rich.contains("<img "))

        let standalone = MarkdownExportHTML.buildStandaloneDocument(
            title: "Spec <v1.7> & \"Draft\"",
            rendered: rendered,
            forceLightPaper: true,
            localImageDataURIs: ["https://example.com/a.png": "data:image/png;base64,AAAA"]
        )
        #expect(standalone.contains("<title>Spec &lt;v1.7&gt; &amp; &quot;Draft&quot;</title>"))
        #expect(standalone.contains("default-src 'none'"))
        #expect(standalone.contains("form-action 'none'"))
        #expect(standalone.contains("base-uri 'none'"))
        #expect(standalone.contains("@media print"))
        #expect(standalone.contains("data:image/png;base64,AAAA"))
        #expect(!standalone.contains("prefers-color-scheme: dark"))

        let quickLook = MarkdownExportHTML.buildStandaloneDocument(
            title: "README.md",
            rendered: rendered,
            forceLightPaper: false
        )
        #expect(quickLook.contains("prefers-color-scheme: dark"))
    }

    @Test("ClipboardImagePolicy saves PNGs exclusively, blocks symlinked assets/ escapes, and migrates untitled cache images on save")
    func clipboardImageSavingAndMigration() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("sutto-clip-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let docURL = tempDir.appendingPathComponent("note.md")
        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let fixedDate = Date(timeIntervalSince1970: 1_765_843_200)

        // Saved document -> <docDir>/assets/sutto-....png with relative Markdown reference
        let first = try ClipboardImagePolicy.savePNGData(pngBytes, forDocumentURL: docURL, date: fixedDate)
        #expect(fm.fileExists(atPath: first.savedURL.path))
        #expect(first.savedURL.deletingLastPathComponent().lastPathComponent == "assets")
        #expect(first.markdownSnippet.hasPrefix("![](assets/sutto-"))
        #expect(first.markdownSnippet.hasSuffix(".png)"))

        // Second paste at exact same timestamp must NOT overwrite first file (O_EXCL suffix `-2`)
        let second = try ClipboardImagePolicy.savePNGData(pngBytes, forDocumentURL: docURL, date: fixedDate)
        #expect(second.savedURL != first.savedURL)
        #expect(second.savedURL.lastPathComponent.hasSuffix("-2.png"))
        #expect(fm.fileExists(atPath: first.savedURL.path))
        #expect(fm.fileExists(atPath: second.savedURL.path))

        // Symlinked `assets` directory MUST be rejected (blocks writing outside document directory)
        let evilDocDir = tempDir.appendingPathComponent("evil-doc", isDirectory: true)
        let outsideDir = tempDir.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: evilDocDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: evilDocDir.appendingPathComponent("assets"), withDestinationURL: outsideDir)
        let evilDocURL = evilDocDir.appendingPathComponent("doc.md")
        #expect(throws: ClipboardImageSaveError.symlinkTargetBlocked(evilDocDir.resolvingSymlinksInPath().appendingPathComponent("assets").path)) {
            try ClipboardImagePolicy.savePNGData(pngBytes, forDocumentURL: evilDocURL, date: fixedDate)
        }
        #expect((try? fm.contentsOfDirectory(atPath: outsideDir.path))?.isEmpty == true)

        // Untitled document -> private 0700 dir + 0600 file, then migrate cleanly on first save
        let untitledCache = tempDir.appendingPathComponent("untitled-cache", isDirectory: true)
        let untitled = try ClipboardImagePolicy.savePNGData(
            pngBytes,
            forDocumentURL: nil,
            untitledDirectoryOverride: untitledCache,
            date: fixedDate
        )
        var st = stat()
        #expect(Darwin.lstat(untitled.savedURL.path, &st) == 0)
        #expect((st.st_mode & 0o777) == 0o600)

        let saveDestDir = tempDir.appendingPathComponent("saved-project", isDirectory: true)
        try fm.createDirectory(at: saveDestDir, withIntermediateDirectories: true)
        let savedDocURL = saveDestDir.appendingPathComponent("draft.md")
        let draftMarkdown = "# Draft\n\n\(untitled.markdownSnippet)\n"
        let migrated = ClipboardImagePolicy.migrateUntitledPastedImages(
            in: draftMarkdown,
            toDocumentURL: savedDocURL,
            cacheDirectoryOverride: untitledCache
        )
        #expect(migrated.migratedURLs.count == 1)
        #expect(migrated.updatedText.contains("![](assets/sutto-"))
        #expect(!migrated.updatedText.contains("untitled-cache"))
        #expect(fm.fileExists(atPath: migrated.migratedURLs[0].path))
        #expect(!fm.fileExists(atPath: untitled.savedURL.path))

        // Rejects empty and oversized payloads
        #expect(throws: ClipboardImageSaveError.emptyPayload) {
            try ClipboardImagePolicy.savePNGData(Data(), forDocumentURL: docURL)
        }
        let oversized = Data(count: ClipboardImagePolicy.maxImageBytes + 1)
        #expect(throws: ClipboardImageSaveError.payloadTooLarge(oversized.count)) {
            try ClipboardImagePolicy.savePNGData(oversized, forDocumentURL: docURL)
        }
    }
}
