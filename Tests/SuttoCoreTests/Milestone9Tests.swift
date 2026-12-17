import Foundation
import Testing
@testable import SuttoCore

@Suite("Milestone 9 — Footnotes, Frontmatter, Fallback Encodings, Table Ergonomics, Editor Prefs")
struct Milestone9Tests {
    @Test("GFM Footnotes render references, ordered section, backrefs, and monotonic source spans")
    func gfmFootnotesRenderingAndMonotonicSpans() {
        let md = """
        [^early]: Defined before reference.

        First paragraph with footnote[^early] and second[^2] and repeat[^early].

        [^2]: Second **formatted** note.
        """
        let doc = MarkdownRenderer.render(md)
        #expect(!doc.didFail)
        #expect(doc.blocks.count >= 2)

        let combined = doc.blocks.map(\.html).joined(separator: "\n")
        #expect(combined.contains("id=\"sutto-fnref-1-1\""))
        #expect(combined.contains("href=\"#sutto-fn-1\""))
        #expect(combined.contains("id=\"sutto-fnref-1-2\""))
        #expect(combined.contains("id=\"sutto-fn-1\""))
        #expect(combined.contains("id=\"sutto-fn-2\""))
        #expect(combined.contains("href=\"#sutto-fnref-1-1\""))
        #expect(combined.contains("href=\"#sutto-fnref-1-2\""))
        #expect(combined.contains("<strong>formatted</strong>"))
        #expect(doc.blocks.last?.kind == .footnoteSection)

        // Block source spans MUST remain strictly non-decreasing for ScrollSyncState binary search
        for i in 1..<doc.blocks.count {
            #expect(doc.blocks[i].srcByteStart >= doc.blocks[i - 1].srcByteStart)
            #expect(doc.blocks[i].lineStart >= doc.blocks[i - 1].lineStart)
        }
    }

    @Test("YAML Frontmatter extracts byte-0 metadata, shifts body spans, escapes HTML, excludes from Outline, and protects hr/Setext")
    func yamlFrontmatterParsingAndEdgeCases() {
        let md = """
        ---
        title: "Hello <script>alert(1)</script>"
        date: 2026-12-16
        # comment heading inside yaml
        tags: [swift, macos]
        authors:
          - Alice
          - Bob
        ---

        # Real Heading

        Paragraph body.

        ---

        Setext Title
        ---
        """
        let extracted = FrontmatterParser.extract(from: md)
        #expect(extracted != nil)
        #expect(extracted?.fields.count == 4)
        #expect(extracted?.fields[0] == FrontmatterField(key: "title", value: "Hello <script>alert(1)</script>"))
        #expect(extracted?.fields[2] == FrontmatterField(key: "tags", value: "swift, macos"))
        #expect(extracted?.fields[3] == FrontmatterField(key: "authors", value: "Alice, Bob"))
        #expect(extracted?.bodyStartLine == 9)

        let rendered = MarkdownRenderer.render(md)
        #expect(rendered.blocks.first?.kind == .frontmatter)
        #expect(rendered.blocks.first?.html.contains("<script>") == false)
        #expect(rendered.blocks.first?.html.contains("&lt;script&gt;") == true)

        // Heading block lineStart must match its actual line in `md` (line 10, 0-based)
        let headingBlock = rendered.blocks.first { $0.kind == .heading }
        #expect(headingBlock?.lineStart == 10)
        // Mid-document `---` still renders as <hr> and Setext `---` still renders as <h2>
        #expect(rendered.blocks.contains { $0.kind == .hr })
        #expect(rendered.blocks.contains { $0.kind == .heading && $0.html.contains("Setext Title") })

        // Outline extractor skips YAML `# comment` and reports exact line 10 for `# Real Heading`
        let outline = MarkdownOutlineExtractor.extractHeadings(from: md)
        #expect(outline.count == 2)
        #expect(outline[0].title == "Real Heading")
        #expect(outline[0].lineStart == 10)
        #expect(outline[1].title == "Setext Title")

        // Negative cases: unclosed `---`, empty `---\n---`, leading blank line before `---`, Setext at top
        #expect(FrontmatterParser.extract(from: "---\ntitle: Unclosed\n") == nil)
        #expect(FrontmatterParser.extract(from: "---\n---\n# Hi\n") == nil)
        #expect(FrontmatterParser.extract(from: "\n---\ntitle: NotAtByte0\n---\n") == nil)
        #expect(FrontmatterParser.extract(from: "Setext Heading\n---\nBody\n") == nil)
        #expect(FrontmatterParser.extract(from: "---\nJust a prose line\n---\n") == nil)
    }

    @Test("FallbackTextEncoding decodes Shift_JIS, EUC-JP, UTF-16LE/BE (with BOM), and ISO-8859-1 cleanly")
    func fallbackTextEncodings() throws {
        let sampleJA = "こんにちはSutto\r\n2行目"
        let sjisData = try #require(sampleJA.data(using: .shiftJIS))
        #expect(throws: DocumentCodecError.self) {
            _ = try DocumentCodec.decode(sjisData)
        }
        #expect(DocumentCodec.decodeFallback(sjisData, encoding: .shiftJIS) == "こんにちはSutto\n2行目")

        let eucData = try #require(sampleJA.data(using: .japaneseEUC))
        #expect(DocumentCodec.decodeFallback(eucData, encoding: .eucJP) == "こんにちはSutto\n2行目")

        var utf16LE = Data([0xFF, 0xFE])
        utf16LE.append(try #require(sampleJA.data(using: .utf16LittleEndian)))
        #expect(DocumentCodec.suggestedFallbackEncoding(for: utf16LE) == .utf16LE)
        #expect(DocumentCodec.decodeFallback(utf16LE, encoding: .utf16LE) == "こんにちはSutto\n2行目")

        var utf16BE = Data([0xFE, 0xFF])
        utf16BE.append(try #require(sampleJA.data(using: .utf16BigEndian)))
        #expect(DocumentCodec.suggestedFallbackEncoding(for: utf16BE) == .utf16BE)
        #expect(DocumentCodec.decodeFallback(utf16BE, encoding: .utf16BE) == "こんにちはSutto\n2行目")

        // Odd-length UTF-16 rejected cleanly
        #expect(DocumentCodec.decodeFallback(Data([0x41, 0x00, 0x42]), encoding: .utf16LE) == nil)

        let latin1 = Data([0x63, 0x61, 0x66, 0xE9]) // "café"
        #expect(DocumentCodec.decodeFallback(latin1, encoding: .isoLatin1) == "café")
    }

    @Test("Markdown Table Tab, Shift-Tab, Return, and fenced code guard")
    func markdownTableErgonomics() {
        let table = "| Name | Value |\n| --- | --- |\n| Alpha | 42 |"
        let ns = table as NSString

        // Tab from first cell `Name` selects `Value`
        let tab1 = SmartMarkdownEditor.handleTableTab(in: ns, selectedRange: NSRange(location: 2, length: 0), isBacktab: false)
        #expect(tab1 != nil)
        #expect(ns.substring(with: tab1!.newSelectedRange) == "Value")

        // Shift-Tab from `Value` selects `Name`
        let back1 = SmartMarkdownEditor.handleTableTab(in: ns, selectedRange: tab1!.newSelectedRange, isBacktab: true)
        #expect(back1 != nil)
        #expect(ns.substring(with: back1!.newSelectedRange) == "Name")

        // Tab on last cell of last row appends a matching 2-column empty row
        let lastRowLoc = ns.range(of: "42").location
        let tabAppend = SmartMarkdownEditor.handleTableTab(in: ns, selectedRange: NSRange(location: lastRowLoc, length: 0), isBacktab: false)
        #expect(tabAppend != nil)
        #expect(tabAppend?.replacementText == "\n|  |  |")

        // Return at end of populated row inserts matching empty row
        let retNew = SmartMarkdownEditor.handleTableNewline(in: ns, selectedRange: NSRange(location: ns.length, length: 0))
        #expect(retNew != nil)
        #expect(retNew?.replacementText == "\n|  |  |")

        // Return on a trailing empty row clears it to exit table cleanly (works from cell-0 caret too, i.e. Return twice!)
        let trailingEmptyTable = "| Name | Value |\n| --- | --- |\n|  |  |" as NSString
        let emptyCell0Caret = trailingEmptyTable.range(of: "|  |  |").location + 2
        let retExit = SmartMarkdownEditor.handleTableNewline(in: trailingEmptyTable, selectedRange: NSRange(location: emptyCell0Caret, length: 0))
        #expect(retExit?.replacementText == "")
        #expect(retExit?.replacementRange == trailingEmptyTable.range(of: "|  |  |"))

        // Tab from header last cell `Value` skips delimiter row and selects `Alpha`
        let valRange = ns.range(of: "Value")
        let tabOverDelim = SmartMarkdownEditor.handleTableTab(in: ns, selectedRange: valRange, isBacktab: false)
        #expect(tabOverDelim != nil)
        #expect(ns.substring(with: tabOverDelim!.newSelectedRange) == "Alpha")

        // Backtab from body first cell `Alpha` skips delimiter row and selects `Value`
        let alphaRange = ns.range(of: "Alpha")
        let backOverDelim = SmartMarkdownEditor.handleTableTab(in: ns, selectedRange: alphaRange, isBacktab: true)
        #expect(backOverDelim != nil)
        #expect(ns.substring(with: backOverDelim!.newSelectedRange) == "Value")

        // Return at end of header inserts below delimiter row so Markdown table stays valid
        let headerEnd = ns.range(of: "\n").location
        let retHeader = SmartMarkdownEditor.handleTableNewline(in: ns, selectedRange: NSRange(location: headerEnd, length: 0))
        #expect(retHeader != nil)
        let afterHeaderRet = ns.replacingCharacters(in: retHeader!.replacementRange, with: retHeader!.replacementText)
        let renderedAfterHeaderRet = MarkdownRenderer.render(afterHeaderRet)
        #expect(renderedAfterHeaderRet.blocks.count == 1 && renderedAfterHeaderRet.blocks[0].kind == .table)

        // Return with whole cell selected (right after Tab) inserts a new row cleanly
        let retSelectedCell = SmartMarkdownEditor.handleTableNewline(in: ns, selectedRange: alphaRange)
        #expect(retSelectedCell != nil)
        #expect(retSelectedCell?.replacementText == "\n|  |  |")

        // Interior empty row is NOT cleared on Return; inserts a new row instead
        let interiorEmpty = "| A | B |\n| --- | --- |\n|  |  |\n| X | Y |" as NSString
        let interiorRowStart = interiorEmpty.range(of: "|  |  |").location
        let retInterior = SmartMarkdownEditor.handleTableNewline(in: interiorEmpty, selectedRange: NSRange(location: interiorRowStart + 2, length: 0))
        #expect(retInterior?.replacementText == "\n|  |  |")

        // Indented table preserves leading indentation
        let indentedTable = "  | A | B |\n  | --- | --- |" as NSString
        let tabIndented = SmartMarkdownEditor.handleTableTab(in: indentedTable, selectedRange: indentedTable.range(of: "B"), isBacktab: false)
        #expect(tabIndented?.replacementText == "\n  |  |  |")

        // Plain prose with pipes (`|x| + |y|`) without delimiter row is NOT hijacked
        let prose = "|x| + |y|" as NSString
        #expect(SmartMarkdownEditor.handleTableTab(in: prose, selectedRange: NSRange(location: 1, length: 0), isBacktab: false) == nil)
        #expect(SmartMarkdownEditor.handleTableNewline(in: prose, selectedRange: NSRange(location: prose.length, length: 0)) == nil)

        // Caret before opening pipe selects cell 0 on forward Tab
        let caretBeforePipe = SmartMarkdownEditor.handleTableTab(in: indentedTable, selectedRange: NSRange(location: 0, length: 0), isBacktab: false)
        #expect(caretBeforePipe != nil)
        #expect(indentedTable.substring(with: caretBeforePipe!.newSelectedRange) == "A")

        // Disabled inside fenced code blocks
        #expect(SmartMarkdownEditor.handleTableTab(in: ns, selectedRange: NSRange(location: 2, length: 0), isBacktab: false, isInsideCodeFence: true) == nil)
        #expect(SmartMarkdownEditor.handleTableNewline(in: ns, selectedRange: NSRange(location: ns.length, length: 0), isInsideCodeFence: true) == nil)
    }

    @Test("Footnote slug collision, nested footnotes, image-alt no dangling backref, and outline cleanup")
    func footnoteEdgeCasesAndSafety() {
        // Heading slugs colliding with sutto-fn-1 / sutto-fnref-1-1 must be disambiguated
        let collision = "# sutto fn 1\n\n# sutto fnref 1 1\n\nRef[^n]\n\n[^n]: Note"
        let colDoc = MarkdownRenderer.render(collision)
        let colHTML = colDoc.blocks.map(\.html).joined(separator: "\n")
        #expect(colHTML.contains("id=\"sutto-fn-1-1\""))
        #expect(colHTML.contains("id=\"sutto-fnref-1-1-1\""))
        #expect(colHTML.contains("id=\"sutto-fn-1\""))
        #expect(colHTML.contains("id=\"sutto-fnref-1-1\""))

        // Nested footnote references emit target definitions without dangling links (even with unused earlier defs)
        let nested1 = "Ref[^n]\n\n[^n]: first [^b]\n\n[^a]: unrelated\n\n[^b]: second"
        let nestedDoc1 = MarkdownRenderer.render(nested1)
        let nestedHTML1 = nestedDoc1.blocks.map(\.html).joined(separator: "\n")
        #expect(nestedHTML1.contains("href=\"#sutto-fn-2\""))
        #expect(nestedHTML1.contains("id=\"sutto-fn-2\""))
        #expect(!nestedHTML1.contains("unrelated"))

        let nested2 = "A[^a].\n\n[^a]: see[^c]\n[^b]: unused\n[^c]: deep"
        let nestedDoc2 = MarkdownRenderer.render(nested2)
        let nestedHTML2 = nestedDoc2.blocks.map(\.html).joined(separator: "\n")
        #expect(nestedHTML2.contains("href=\"#sutto-fn-2\""))
        #expect(nestedHTML2.contains("id=\"sutto-fn-2\""))
        #expect(nestedHTML2.contains("deep"))
        #expect(!nestedHTML2.contains("unused"))

        // Image alt footnote must NOT emit a dangling backref pointing to an unemitted sup
        let imgFn = "![alt[^a]](a.png)\n\n[^a]: note"
        let imgDoc = MarkdownRenderer.render(imgFn)
        let imgHTML = imgDoc.blocks.map(\.html).joined(separator: "\n")
        #expect(!imgHTML.contains("href=\"#sutto-fnref-1-1\""))

        // Outline strips footnote markers from heading titles
        let outline = MarkdownOutlineExtractor.extractHeadings(from: "# Title[^a]\n\n[^a]: note")
        #expect(outline.count == 1 && outline[0].title == "Title")
    }

    @Test("YAML frontmatter supports Hugo/Jekyll lists, block scalars, quoted keys, and enforces strict 64 KiB cap")
    func frontmatterExtendedYAMLAndBounds() {
        let hugo = """
        ---
        "title": Quoted Title
        tags:
        - swift
        - macos
        description: |
          First line
          Second line
        summary: >-
          Folded text
        ---

        # Body
        """
        let ext = FrontmatterParser.extract(from: hugo)
        #expect(ext != nil)
        #expect(ext?.fields.count == 4)
        #expect(ext?.fields[0] == FrontmatterField(key: "title", value: "Quoted Title"))
        #expect(ext?.fields[1] == FrontmatterField(key: "tags", value: "swift, macos"))
        #expect(ext?.fields[2] == FrontmatterField(key: "description", value: "First line Second line"))
        #expect(ext?.fields[3] == FrontmatterField(key: "summary", value: "Folded text"))

        // Top-level list item with colon must NOT be misclassified as frontmatter
        #expect(FrontmatterParser.extract(from: "---\n- name: x\n---\n") == nil)

        // Trailing 70,000 spaces on closing delimiter must be rejected strictly at 64 KiB limit
        let hugeTrailing = "---\ntitle: 1\n---" + String(repeating: " ", count: 70_000) + "\n# Foo"
        #expect(FrontmatterParser.extract(from: hugeTrailing) == nil)

        // Exact 64 KiB boundary accepted; 64 KiB + 1 byte rejected
        let overhead = "---\ntitle: ".utf8.count + "\n---\n".utf8.count
        let exactVal = String(repeating: "a", count: 65_536 - overhead)
        let exactDoc = "---\ntitle: \(exactVal)\n---\n# Ok"
        #expect(FrontmatterParser.extract(from: exactDoc)?.bodyStartByte == 65_536)
        let overDoc = "---\ntitle: \(exactVal)a\n---\n# TooBig"
        #expect(FrontmatterParser.extract(from: overDoc) == nil)

        // Suggested fallback encoding for Latin-1 picks ISO-8859-1 (not Shift_JIS which fails to decode)
        let latin1 = Data([0x63, 0x61, 0x66, 0xE9])
        #expect(DocumentCodec.suggestedFallbackEncoding(for: latin1) == .isoLatin1)
    }

    @Test("PreviewPipeline never leaves stale preview when editing YAML frontmatter candidates")
    func frontmatterFastPathConsistency() async {
        let cases: [(initial: String, editLoc: Int, editLen: Int, replacement: String)] = [
            ("---\n\ntitle:X\n\n---\n\n# foo", 11, 0, " "),
            ("---\ntitle: 1\n\n...x\n\n# Foo", 17, 1, ""),
            ("---\ntitle: x\n\n..\n\nbody\n", 16, 0, ".")
        ]
        for tc in cases {
            let pipeline = PreviewPipeline(documentID: UUID(), debounceNs: 1_000_000, maxLatencyNs: 5_000_000)
            final class Box: @unchecked Sendable {
                private let lock = NSLock()
                private var outputs: [PreviewRenderOutput] = []
                func append(_ output: PreviewRenderOutput) {
                    lock.lock()
                    outputs.append(output)
                    lock.unlock()
                }
                func output(forGeneration gen: UInt64) -> PreviewRenderOutput? {
                    lock.lock()
                    defer { lock.unlock() }
                    return outputs.last { $0.generation == gen }
                }
            }
            let box = Box()
            await pipeline.setOutputHandler { out in
                box.append(out)
            }
            await pipeline.activate(snapshot: tc.initial, generation: 1, settings: .defaults, isComposingIME: false)
            _ = await pipeline.enqueueDelta(
                EditDelta(utf16Location: tc.editLoc, utf16Length: tc.editLen, replacement: tc.replacement, generation: 2)
            )

            let deadline = Date().addingTimeInterval(2.0)
            var gen2Out: PreviewRenderOutput? = nil
            while Date() < deadline {
                if let found = box.output(forGeneration: 2) {
                    gen2Out = found
                    break
                }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }

            let expectedText = (tc.initial as NSString).replacingCharacters(
                in: NSRange(location: tc.editLoc, length: tc.editLen),
                with: tc.replacement
            )
            let expectedRendered = MarkdownRenderer.render(expectedText, settings: .defaults)
            #expect(gen2Out != nil)
            #expect(gen2Out?.usedIncrementalFastPath == false)
            #expect(gen2Out?.rendered.blocks.map(\.html) == expectedRendered.blocks.map(\.html))
        }
    }

    @Test("AppPreferences v1.9.0 editor font, line width, tab width, and wrap lines persist cleanly")
    func v190PreferencesPersistence() {
        let suiteName = "sutto.m9.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let store = AppPreferencesStore(defaults: defaults)
        let def = store.load()
        #expect(def.editorFontStyle == .systemMono)
        #expect(def.editorLineWidth == .standard)
        #expect(def.tabWidth == .two)
        #expect(def.wrapLinesEnabled == true)

        var updated = def
        updated.editorFontStyle = .proportional
        updated.editorLineWidth = .wide
        updated.tabWidth = .four
        updated.wrapLinesEnabled = false
        store.save(updated)

        let reloaded = store.load()
        #expect(reloaded == updated)
    }

    @Test("Table dash-only body row, Unicode whitespace boundaries, and POSIXFileIO Int.max bound")
    func refactorCrossReviewRegressions() throws {
        // Tab from delimiter row moves cleanly into a dash-only body row without inserting a new row
        let dashBody = "| a | b |\n|---|---|\n| - | - |\n" as NSString
        let tabFromDelim = SmartMarkdownEditor.handleTableTab(
            in: dashBody,
            selectedRange: NSRange(location: 13, length: 0),
            isBacktab: false
        )
        #expect(tabFromDelim?.replacementRange.length == 0)
        #expect(tabFromDelim?.replacementText == "")
        #expect(tabFromDelim?.newSelectedRange == NSRange(location: 22, length: 1))

        // Outer full-width Japanese space on table row preserves Tab and Return behavior
        let fwTable = "| a | b |\u{3000}\n|---|---|" as NSString
        let fwTab = SmartMarkdownEditor.handleTableTab(in: fwTable, selectedRange: NSRange(location: 3, length: 0), isBacktab: false)
        #expect(fwTab?.newSelectedRange == NSRange(location: 6, length: 1))
        let fwRet = SmartMarkdownEditor.handleTableNewline(in: fwTable, selectedRange: NSRange(location: 3, length: 0))
        #expect(fwRet?.replacementText == "\n|  |  |")

        // Outer Unicode whitespace on thematic break prevents spurious list continuation
        let fwBreak = "- - -\u{3000}" as NSString
        #expect(SmartMarkdownEditor.handleNewline(in: fwBreak, selectedRange: NSRange(location: fwBreak.length, length: 0)) == nil)
        let nbspBreak = "* * *\u{00A0}" as NSString
        #expect(SmartMarkdownEditor.handleNewline(in: nbspBreak, selectedRange: NSRange(location: nbspBreak.length, length: 0)) == nil)

        // POSIXFileIO handles 0, exact, one-under, and Int.max bounds without signed addition overflow
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-posix-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Data("abc".utf8).write(to: tmp)

        #expect(throws: POSIXFileReadError.tooLarge(maxBytes: 0)) {
            _ = try POSIXFileIO.readRegularFileBounded(atPath: tmp.path, maxBytes: 0)
        }
        #expect(throws: POSIXFileReadError.tooLarge(maxBytes: 2)) {
            _ = try POSIXFileIO.readRegularFileBounded(atPath: tmp.path, maxBytes: 2)
        }
        #expect(try POSIXFileIO.readRegularFileBounded(atPath: tmp.path, maxBytes: 3) == Data("abc".utf8))
        #expect(try POSIXFileIO.readRegularFileBounded(atPath: tmp.path, maxBytes: Int.max) == Data("abc".utf8))
    }
}
