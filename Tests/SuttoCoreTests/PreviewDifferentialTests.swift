import Foundation
import Testing
@testable import SuttoCore

// Keep this generator independent of the renderer so the same stream can be
// replayed against a separately compiled, unmodified SuttoCore.
enum PreviewEditCases {
    static let settings = ExtensionSettings(
        githubAlertsEnabled: true, texMathEnabled: true, mermaidEnabled: true, markmapEnabled: true
    )
    static let mixed = """
    # 重複

    Text é e\u{301} 日本語 👩🏽‍💻 and **bold** & <markup>.

    ````markmap
    # "根" & 葉
    - [x] **項目** / 🌱
      - [リンク](https://example.org)
    ```
    ````

    - item
      ```markmap
      # inner
      ```
    - tail

    > ~~~markmap
    > # quote
    > ~~~
    >
    > ~~~markmap
    > ~~~

    # 重複

    | A | B |
    | - | - |
    | 1 | 2 |

    ```swift
    let x = "🐋"
    ```

    ```markmap
    ---
    layout: balanced
    ---
    # root
    - A
      - child
    ```
    """

    struct Batch {
        let initial: String
        let edits: [EditDelta]
    }

    static func batches(seed: UInt64 = 0x5A77_022, count: Int = 192) -> [Batch] {
        var state = seed
        func choose(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(state >> 32) % n
        }
        let starts = [
            mixed, "Intro\n\n" + mixed, mixed.replacingOccurrences(of: "\n", with: "\r\n"),
            "---\ntitle: 例 🎌\n---\n\n" + mixed,
            "One\nTwo\n\n- first\n- second\n\n## Heading\n\nText\n\n```markmap\n# Root\n- leaf\n```\n",
            "foo\n\nbar\n\n```markmap\n", "Header\n===\n\n> quote\n\n- [ ] list\n\nend",
            "[ref]\n\n[ref]: https://example.org\n\nA[^n]\n\n[^n]: note\n",
            "---\ntitle:X\n\n...\n\nplain text", "空\r文\r\r~~~markmap\r# map\r~~~", ""
        ]
        let pastes = [
            "", "", "", "x", "あ", "文書", "🌸", "か\u{3099}", "\u{301}", "👩‍💻", "&\"<>'",
            "\n", "\r", "\r\n", "\n\n", "\n- 新規", "\n\n## 重複\n\n", "   ", "\t",
            "```", "\n````\n", "\n~~~\n", "\n```markmap\n# 根\n- 新🌸\n```\n", "---\n",
            "## ", "[x]", "[ref]: /url", "[^n]", "- ", ">", " | ", "`code`", "*", "_", "$y$",
            "---\ntitle: 設定\n---\n", "\n| A | B |\n| - | - |\n| 1 | 2 |\n", "\\", "\u{0}"
        ]
        return (0..<count).map { id in
            let initial = starts[id % starts.count]
            let buffer = NSMutableString(string: initial)
            var edits: [EditDelta] = []
            for step in 0..<20 {
                var start = choose(buffer.length + 1)
                if step.isMultiple(of: 5) {
                    let target = ["根", "日本語", "```", "重複", "leaf", "title:", "item"][choose(7)]
                    let range = buffer.range(of: target)
                    if range.location != NSNotFound { start = range.location + range.length }
                }
                let end = start + choose(min(buffer.length - start, step.isMultiple(of: 4) ? 25 : 3) + 1)
                let replacement = pastes[choose(pastes.count)]
                let delta = EditDelta(utf16Location: start, utf16Length: end - start,
                                      replacement: replacement, generation: UInt64(step + 2))
                buffer.replaceCharacters(in: NSRange(location: start, length: end - start), with: replacement)
                edits.append(delta)
            }
            return Batch(initial: initial, edits: edits)
        }
    }
}

@Suite("Preview differential rendering")
struct PreviewDifferentialTests {
    private final class Latest: @unchecked Sendable {
        private let lock = NSLock()
        private var value: PreviewRenderOutput?
        func record(_ output: PreviewRenderOutput) { lock.withLock { value = output } }
        var output: PreviewRenderOutput? { lock.withLock { value } }
    }

    @Test("Replay 3,840 seeded UTF-16 edits, including IME batches and partial surrogate pairs")
    func randomizedEdits() async throws {
        for (index, batch) in PreviewEditCases.batches().enumerated() {
            try await check(batch, ime: index.isMultiple(of: 7))
        }
    }

    @Test("Deleting between two unpaired UTF-16 units restores the correct UTF-8 suffix offsets")
    func rejoinedSurrogate() async throws {
        let initial = "hello 😀 word\n\nNext paragraph\n\n```markmap\n# pos\n```"
        try await check(.init(initial: initial, edits: [
            EditDelta(utf16Location: 7, utf16Length: 0, replacement: "a", generation: 2),
            EditDelta(utf16Location: 7, utf16Length: 1, replacement: "", generation: 3),
            EditDelta(utf16Location: 8, utf16Length: 0, replacement: "漢", generation: 4)
        ]))
    }

    @Test("Escaping matches Character boundaries around combining marks, emoji and CJK")
    func escapeHTML() {
        let entities: [Character: String] = ["&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;"]
        let neighbors = ["", "a", "日", "😀", "👩‍💻", "\u{301}", "\u{600}", "\u{fe0f}", "\u{200d}", "\r\n"]
        for left in neighbors {
            for right in neighbors {
                let text = ["&", "\"", "'", "<", ">"].map { left + $0 + right }.joined(separator: " ")
                let reference = text.map { entities[$0] ?? String($0) }.joined()
                #expect(MarkdownExportHTML.escapeHTML(text).utf8.elementsEqual(reference.utf8))
            }
        }
    }

    @Test("Generated suffixes, pre-existing numeric suffixes and reserved IDs share one collision domain")
    func headingCollisions() {
        let names = ["A", "a", "A 1", "A-1", "a-1-1", "A", "sutto-root", "sutto-root-1",
                     "sutto-fn-2", "sutto-fn-2", "sutto-fnref-1-2", "A", "🔥 日本", "🔥 日本"]
        var text = names.map { "## \($0)" }.joined(separator: "\n")
        text += "\n\n" + String(repeating: "# A\n", count: 200)
        let headings = MarkdownRenderer.extractHeadingTargets(from: MarkdownRenderer.render(text).blocks)
        #expect(headings.prefix(names.count).map(\.id) == [
            "a", "a-1", "a-1-1", "a-1-2", "a-1-1-1", "a-2", "sutto-root-1", "sutto-root-1-1",
            "sutto-fn-2-1", "sutto-fn-2-2", "sutto-fnref-1-2-1", "a-3", "🔥-日本", "🔥-日本-1"
        ])
        #expect(headings.last?.id == "a-203")
    }

    @Test("Duplicate headings cannot consume footnote or reference IDs")
    func footnotePrefixHeadings() {
        let names = [
            "sutto-fn", "SUTTO FN", "sutto--fn", "sutto-fn--1", "sutto-fn-1-1",
            "sutto-fnref-1", "Sutto FNREF 1", "sutto-fnref-1--1",
            "sutto-fnref-007", "sutto-fnref-007", "sutto-fnref-x", "sutto-fnref-x"
        ]
        let source = names.map { "# \($0)" }.joined(separator: "\n") + "\n\nBody[^n]\n\n[^n]: Note"
        let document = MarkdownRenderer.render(source)
        let ids = MarkdownRenderer.extractHeadingTargets(from: document.blocks).map(\.id)
        #expect(ids == [
            "sutto-fn", "sutto-fn--1", "sutto-fn--2", "sutto-fn-1-1", "sutto-fn-1-1-1",
            "sutto-fnref-1", "sutto-fnref-1--1", "sutto-fnref-1-1-1",
            "sutto-fnref-007", "sutto-fnref-007--1", "sutto-fnref-x", "sutto-fnref-x-1"
        ])
        let html = document.blocks.map(\.html).joined()
        for id in ["sutto-fn-1", "sutto-fnref-1-1"] {
            #expect(html.components(separatedBy: "id=\"\(id)\"").count == 2)
        }
        #expect(MarkdownRenderer.findHeadingTarget(matchingFragment: "#sutto-fn--2", in: source)?.lineStart == 2)

        // A previously generated ID can be the first occurrence of a problematic base.
        let generated = MarkdownRenderer.render("# sutto-fnref\n# sutto-fnref\n# sutto-fnref-1")
        #expect(MarkdownRenderer.extractHeadingTargets(from: generated.blocks).map(\.id) == [
            "sutto-fnref", "sutto-fnref-1", "sutto-fnref-1--1"
        ])
    }

    @Test("Thousands of reserved-prefix duplicates have deterministic independent suffixes")
    func manyFootnotePrefixHeadings() {
        let text = String(repeating: "# sutto-fn\n# sutto-fnref-1\n", count: 1_025)
        let expected = ["sutto-fn", "sutto-fnref-1"] + (1...1_024).flatMap {
            ["sutto-fn--\($0)", "sutto-fnref-1--\($0)"]
        }
        for _ in 0..<2 {
            let doc = MarkdownRenderer.render(text)
            let ids = MarkdownRenderer.extractHeadingTargets(from: doc.blocks).map(\.id)
            #expect(ids == expected)
        }
    }

    @Test("A local heading edit can introduce and remove a footnote-prefix duplicate")
    func editFootnotePrefixHeading() async throws {
        for name in ["sutto-fn", "sutto-fnref-1"] {
            let initial = "# \(name)\n\n## Edit\n\n```markmap\n# Tree\n```\n\n# \(name)"
            let offset = (initial as NSString).range(of: "Edit").location
            try await check(.init(initial: initial, edits: [
                EditDelta(utf16Location: offset, utf16Length: 4, replacement: name, generation: 2),
                EditDelta(utf16Location: offset, utf16Length: name.utf16.count, replacement: "Edit", generation: 3)
            ]), local: true)
        }
    }

    @Test("Task offsets are relative to each container across CR, CRLF, LF and surrogate pairs")
    func taskPositions() throws {
        for newline in ["\r", "\r\n", "\n"] {
            let lines = ["# 🌷", "", "- [ ] 漢字🎌", "  - [x] nested", "- [ ] last", "",
                         "text", "", "> - [x] second", "> - [ ] end", "", "note[^1]", "", "[^1]: final"]
            let source = lines.joined(separator: newline)
            let document = MarkdownRenderer.render(source)
            let list = try #require(document.blocks.first { $0.kind == .list })
            let quote = try #require(document.blocks.first { $0.kind == .quote })
            let ns = source as NSString
            for (block, indices) in [(list, [2, 3, 4]), (quote, [8, 9])] {
                for index in indices {
                    let line = lines[index] as NSString
                    let check = ns.range(of: lines[index]).location + line.range(of: "[").location + 1
                    #expect(block.html.contains("data-task-rel-utf16=\"\(check - block.utf16Start)\""))
                }
                #expect(block.lineStart == indices.first)
                #expect(block.lineEnd == indices.last)
            }
            let notes = try #require(document.blocks.last)
            #expect(notes.kind == .footnoteSection)
            #expect(notes.utf16Start == ns.length && notes.utf16End == ns.length)
            #expect(notes.lineStart == lines.count - 1 && notes.lineEnd == notes.lineStart)
        }
    }

    @Test("A hash match still requires identical HTML bytes and media flags")
    func patchIdentity() {
        func block(_ html: String, media: Bool = false) -> RenderedBlock {
            RenderedBlock(kind: .paragraph, srcByteStart: 0, srcByteEnd: 1, lineStart: 0, lineEnd: 0,
                          utf16Start: 0, utf16End: 1, contentHash: 42, hasMath: false, hasMermaid: false,
                          hasAlert: false, hasMedia: media, html: html)
        }
        let a = block("é")
        let b = block("e\u{301}")
        let c = block("é", media: true)
        #expect(BlockDiffer.diff(old: [a], new: [b]).totalInsertedCount == 1)
        #expect(BlockDiffer.diff(old: [a], new: [c]).totalInsertedCount == 1)
        #expect(BlockDiffer.diff(old: [a, b, c], new: [a, b, c]).hunks.isEmpty)
    }

    @Test("The same array is a no-op until an edit detaches its storage")
    func sharedBlockStorage() {
        let blocks = MarkdownRenderer.render("# Title\n\nA\n\nB").blocks
        var copy = blocks
        #expect(BlockDiffer.diff(old: [], new: []).hunks.isEmpty)
        #expect(BlockDiffer.diff(old: blocks, new: copy).hunks.isEmpty)
        copy[1] = blocks[2]
        let changed = BlockDiffer.diff(old: blocks, new: copy)
        #expect(changed.hunks == [BlockEditHunk(oldStart: 1, deleteCount: 1, inserted: [BlockPatchItem(block: blocks[2])])])
        copy = blocks
        copy.removeLast()
        #expect(BlockDiffer.diff(old: blocks, new: copy).hunks == [
            BlockEditHunk(oldStart: 2, deleteCount: 1, inserted: [])
        ])
    }

    @Test("Paragraph splits and joins, list additions and closed-fence edits only parse the affected blocks")
    func isolatedEdits() async throws {
        let source = """
        はじめに。

        ここに改行と段落を追加します。

        - task A
        - task B

        ```swift
        let example = 1
        ```

        ````markmap
        # 根
        - 対象
        ````

        > ~~~markmap
        > # 真ん中 ,"lineStart":99
        > ~~~

        ```markmap
        ```
        """
        let edits = [
            ("に改行", "に\n改行"), ("と段落", "と\n\n段落"),
            ("task A", "task A\n- 日本語 🎌"), ("let example", "print(123)\nlet example"),
            ("対象", "変更 🌱\n  - 孫"), ("対象", "🌱")
        ]
        for (old, new) in edits {
            let range = (source as NSString).range(of: old)
            try await check(.init(initial: source, edits: [
                EditDelta(utf16Location: range.location, utf16Length: range.length, replacement: new, generation: 2),
                EditDelta(utf16Location: range.location, utf16Length: new.utf16.count, replacement: old, generation: 3)
            ]), local: true)
        }
    }

    @Test("Ambiguous boundaries, reference definitions and changed fence structure require global parsing")
    func structuralFallbacks() async throws {
        let cases = [
            ("```markmap\n# Root\n- 末尾\n```\n\nnext", "- 末尾", "```\nnew"),
            ("A test\n\nNext", "test", "para\n\n# Next"),
            ("[a]\n\n[a]: https://example.org", "example", "test"),
            ("## A\n\n- simple\n- list\n\n## A", "list", "# A"),
            ("Header\n===\n\n> quote\n\n- [ ] list\n\nend", "[ ] lis", "```"),
            ("a paragraph\n\ntext", "paragraph", "paragraph\n```"),
            ("---\ntitle:X\n\n...\n\nBody", ":X", ": X")
        ]
        for (initial, key, replacement) in cases {
            let range = (initial as NSString).range(of: key)
            try await check(.init(initial: initial, edits: [
                EditDelta(utf16Location: range.location, utf16Length: range.length,
                          replacement: replacement, generation: 2)
            ]), local: false)
        }
    }

    @Test("ATX edits preserve duplicate, generated and reserved heading IDs downstream")
    func headingEdits() async throws {
        let source = """
        # Same

        Text.

        ## Change

        ## Same 1

        - item

        ### Same

        ```markmap
        # Map
        ```

        ## sutto-root

        ## Same 1 1

        ## Same
        """
        let range = (source as NSString).range(of: "Change")
        for name in ["Same", "Same 1", "sutto-root", "sutto-fn-1", "**見出し** 🌷", "[link](#same)"] {
            try await check(.init(initial: source, edits: [
                EditDelta(utf16Location: range.location, utf16Length: range.length, replacement: name, generation: 2),
                EditDelta(utf16Location: range.location, utf16Length: name.utf16.count, replacement: "Change", generation: 3)
            ]), local: true)
        }
        for extra in ["\n\n> ## Same", "\n\n- # Same", "\n\nSetext\n---", "\n\n# Closing ###"] {
            try await check(.init(initial: source + extra, edits: [
                EditDelta(utf16Location: range.location, utf16Length: range.length, replacement: "Same", generation: 2)
            ]), local: false)
        }
    }

    @Test("A large table, long list, repeated headings and multiple embedded trees")
    func largeContainers() async throws {
        let table = "| A | B |\n| - | - |\n" + String(repeating: "| 🐳 | 値 & 行 |\n", count: 4096)
        let list = String(repeating: "- [ ] 項目 👩‍💻\n", count: 4096)
        let initial = PreviewEditCases.mixed + "\n\n" + table + "\n" + list + "\n" + PreviewEditCases.mixed
        let buffer = NSMutableString(string: initial)
        var edits: [EditDelta] = []
        for (key, text) in [("Text", "Text🌸"), ("項目 👩‍💻", "項目\n- 追加"), ("値 & 行", "値"),
                            ("重複", "別名"), ("# root", "# 根\n- もう一つ"), ("```swift", "````swift")] {
            let range = buffer.range(of: key)
            edits.append(EditDelta(utf16Location: range.location, utf16Length: range.length,
                                   replacement: text, generation: UInt64(edits.count + 2)))
            buffer.replaceCharacters(in: range, with: text)
        }
        try await check(.init(initial: initial, edits: edits))
    }

    @Test("Only the parsed YAML region affects the frontmatter decision")
    func bodyAfterFrontmatter() async throws {
        for title in ["普通の文書", "\"[ref]: 表示用\""] {
            let prefix = "---\ntitle: \(title)\n---\n\n"
            let body = "Body 日本語\n\n```markmap\n# 同期\n```"
            let edit = EditDelta(utf16Location: prefix.utf16.count + 4, utf16Length: 0,
                                 replacement: "🌱", generation: 2)
            try await check(.init(initial: prefix + body, edits: [edit]), local: true)
            try await check(.init(initial: prefix + body + "\n\n[ref]: https://example.org", edits: [edit]), local: false)
            try await check(.init(initial: prefix + body, edits: [
                EditDelta(utf16Location: prefix.utf16.count - 4, utf16Length: 1,
                          replacement: "", generation: 2)
            ]), local: false)
        }
    }

    private func check(_ batch: PreviewEditCases.Batch, ime: Bool = false, local: Bool? = nil) async throws {
        let pipeline = PreviewPipeline(documentID: UUID(), debounceNs: 0, maxLatencyNs: 0)
        let box = Latest()
        let settings = PreviewEditCases.settings
        let source = NSMutableString(string: batch.initial)
        await pipeline.setOutputHandler { box.record($0) }
        await pipeline.activate(snapshot: batch.initial, generation: 1, settings: settings, isComposingIME: false)
        var previous = try #require(box.output)
        var display = previous.rendered.blocks.map(BlockPatchItem.init)
        for (i, edit) in batch.edits.enumerated() {
            if ime && i.isMultiple(of: 2) { await pipeline.setIMEComposing(true) }
            let accepted = await pipeline.enqueueDelta(edit)
            try #require(accepted)
            source.replaceCharacters(in: NSRange(location: edit.utf16Location, length: edit.utf16Length),
                                     with: edit.replacement)
            if ime {
                try #require(box.output?.generation == previous.generation)
                if i.isMultiple(of: 2) && i + 1 < batch.edits.count { continue }
                await pipeline.setIMEComposing(false)
            }

            let current = try #require(box.output)
            try #require(current.generation == edit.generation && current.baseGeneration == previous.generation)
            if let local { #expect(current.usedIncrementalFastPath == local, "Edit \(edit)") }
            let expected = MarkdownRenderer.render(String(source), settings: settings)
            try #require(!expected.didFail && !current.isFullRefresh)
            // String equality alone would allow canonically equivalent Unicode sequences.
            let matches = current.rendered == expected && zip(current.rendered.blocks, expected.blocks).allSatisfy {
                $0.html.utf8.elementsEqual($1.html.utf8)
            }
            if !matches {
                let difference = zip(current.rendered.blocks, expected.blocks).first {
                    $0 != $1 || !$0.html.utf8.elementsEqual($1.html.utf8)
                }
                Issue.record("Edit \(edit) on \(String(source).debugDescription.prefix(1024)), fast=\(current.usedIncrementalFastPath), mismatch \(String(describing: difference).prefix(2048))")
                throw Mismatch.render
            }
            // Mirror PreviewShellScriptBridge.applyPatch, which uses old indices in reverse.
            for hunk in current.patch.hunks.reversed() {
                let end = hunk.oldStart + hunk.deleteCount
                try #require(hunk.oldStart >= 0 && hunk.deleteCount >= 0 && end <= display.count)
                display.replaceSubrange(hunk.oldStart..<end, with: hunk.inserted)
            }
            let target = expected.blocks.map(BlockPatchItem.init)
            let correctPatch = display == target && zip(display, target).allSatisfy {
                $0.html.utf8.elementsEqual($1.html.utf8)
            }
            try #require(correctPatch, "Patch mismatch at \(edit)")
            previous = current
        }
    }

    private enum Mismatch: Error { case render }
}
