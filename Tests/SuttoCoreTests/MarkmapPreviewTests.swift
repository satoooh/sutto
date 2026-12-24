import Foundation
import Testing
@testable import SuttoCore

@Suite("Markmap source positions in incremental previews")
struct MarkmapPreviewTests {
    private let settings = ExtensionSettings(markmapEnabled: true)

    @Test("Code entities decode exactly once, including literal HTML entity names")
    func escapedSource() throws {
        let opening = "```markmap\n"
        let body = "# &amp; &lt; &gt; &quot; &#39;\n- < & > \" ' 日本語 &amp;lt;\n"
        let rendered = MarkdownRenderer.render(opening + body + "```", settings: settings)
        let decoded = try trees(in: rendered.blocks.map(\.html))
        #expect(decoded == [MarkmapParser.parse(body, baseLineOffset: 1, baseUTF16Offset: opening.utf16.count)])
    }

    @Test("Independent maps preserve input order, positions and bytes across repeated full renders")
    func orderedMaps() throws {
        var source = "---\ntitle: 地図\n---\n\n"
        var expected: [MarkmapDocument] = []
        for i in 0..<33 {
            source += "第 \(i) 章 🌱\n\n```markmap\n"
            let body = "# 設計 \(i)\n- [x] 子 \(i) & 🍀\n"
            expected.append(MarkmapParser.parse(body, baseLineOffset: source.utf8.filter { $0 == 10 }.count,
                                                 baseUTF16Offset: source.utf16.count))
            source += body + "```\n\n"
        }
        let first = MarkdownRenderer.render(source, settings: settings)
        let initial = try trees(in: first.blocks.map(\.html))
        #expect(initial == expected)
        for _ in 0..<10 {
            let next = MarkdownRenderer.render(source, settings: settings)
            #expect(next.blocks.count == first.blocks.count)
            #expect(zip(first.blocks, next.blocks).allSatisfy { $0.html.utf8.elementsEqual($1.html.utf8) })
            #expect(BlockDiffer.diff(old: first.blocks, new: next.blocks).hunks.isEmpty)
        }
    }

    @Test("Standalone map fences retain their raw body, escaping and absolute tree locations")
    func standaloneFences() throws {
        for newline in ["\n", "\r\n"] {
            for fence in ["```", "````", "~~~~"] {
                let prefix = "前文 🌱" + newline + newline + fence + "MARKMAP extra" + newline
                let body = "# 日本語 <&> \"引用\"" + newline + "- [x] 🍀"
                for suffix in ["", newline + fence] {
                    let output = MarkdownRenderer.render(prefix + body + suffix, settings: settings)
                    let map = try #require(output.blocks.last)
                    let tree = try #require(try trees(in: [map.html]).first)
                    #expect(tree.root.title == "日本語 <&> \"引用\"")
                    #expect(tree.root.lineStart == 3)
                    #expect(tree.root.utf16Start == prefix.utf16.count)
                    #expect(tree.root.children.first?.checked == true)
                    #expect(map.html.contains("&lt;&amp;&gt; &quot;引用&quot;"))
                }
            }
        }
    }

    @Test("Every tree uses sorted JSON keys and equal-position edits preserve unrelated maps")
    func stableAttributes() throws {
        let text = PreviewEditCases.mixed
        let reference = MarkdownRenderer.render(text, settings: settings)
        let html = reference.blocks.map(\.html)
        let decoded = try trees(in: html)
        try #require(decoded.count >= 4)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for tree in decoded {
            let expected = String(decoding: try encoder.encode(tree), as: UTF8.self)
            let json = try #require(MarkmapParser.encodeJSON(tree))
            try #require(json.utf8.elementsEqual(expected.utf8))
            let attribute = "data-markmap-tree=\"\(MarkdownExportHTML.escapeHTML(expected))\""
            #expect(html.contains { $0.range(of: attribute, options: .literal) != nil })
        }
        for _ in 0..<16 {
            let again = MarkdownRenderer.render(text, settings: settings)
            #expect(again.blocks.count == reference.blocks.count)
            #expect(zip(again.blocks, reference.blocks).allSatisfy { $0.html.utf8.elementsEqual($1.html.utf8) })
            #expect(BlockDiffer.diff(old: reference.blocks, new: again.blocks).hunks.isEmpty)
        }
        let edited = MarkdownRenderer.render(text.replacingOccurrences(of: "Text", with: "Body"), settings: settings)
        let patch = BlockDiffer.diff(old: reference.blocks, new: edited.blocks)
        #expect(patch.totalInsertedCount == 1)
        #expect(!patch.hunks.flatMap(\.inserted).contains { $0.hasMarkmap })
    }

    @Test("Identical source blocks after frontmatter keep independent embedded positions")
    func repeatedBlocks() throws {
        let text = "---\ntitle: テスト\n---\n\n" + String(repeating: """
        本文 & 🌱

        ```markmap
        # Same
        - leaf
        ```


        """, count: 3)
        let rendered = MarkdownRenderer.render(text, settings: settings)
        let paragraphs = rendered.blocks.filter { $0.kind == .paragraph }
        #expect(paragraphs.map(\.html) == Array(repeating: "<p>本文 &amp; 🌱</p>", count: 3))
        let maps = rendered.blocks.filter(\.hasMarkmap)
        try #require(maps.count == 3)
        #expect(Set(maps.map(\.contentHash)).count == 1)
        let decoded = try trees(in: maps.map(\.html))
        #expect(decoded.map(\.root.utf16Start) == maps.map { $0.utf16Start + "```markmap\n".utf16.count })
        #expect(decoded.map(\.root.lineStart) == maps.map { $0.lineStart + 1 })
    }

    @Test("Renumbering repeated headings preserves the map and paragraph between them")
    func alignedHeadingPatch() async throws {
        let before = "# X\n\n```markmap\n# Keep\n```\n\n# A\n\nStable\n\n# A"
        let after = before.replacingOccurrences(of: "# X", with: "# A")
        let outputs = try await render(before, edits: [
            EditDelta(utf16Location: 2, utf16Length: 1, replacement: "A", generation: 2)
        ])
        try #require(outputs.count == 2)
        _ = try checkUpdate(from: outputs[0], to: outputs[1], expected: after)
        let direct = BlockDiffer.diff(old: outputs[0].rendered.blocks, new: outputs[1].rendered.blocks)
        for patch in [direct, outputs[1].patch] {
            #expect(patch.hunks.map(\.oldStart) == [0, 2, 4])
            #expect(patch.hunks.map(\.deleteCount) == [1, 1, 1])
            #expect(!patch.hunks.flatMap(\.inserted).contains { $0.hasMarkmap })
        }
    }

    @Test("Typing before an open fence moves the root in both the rendered block and the patch")
    func openFence() async throws {
        let outputs = try await render("a\n```markmap", edits: [
            EditDelta(utf16Location: 1, utf16Length: 0, replacement: "b", generation: 2)
        ])
        try #require(outputs.map(\.generation) == [1, 2])
        let trees = try checkUpdate(from: outputs[0], to: outputs[1], expected: "ab\n```markmap")
        #expect(trees.map(\.root.utf16Start) == [13])
    }

    @Test("Multiple trees and descendants follow insertions, replacements, deletions and trailing spaces")
    func nestedTrees() async throws {
        let suffix = "\n\n" + """
        > ~~~markmap
        > # 根 & "utf16Start":99
        > - [x] 葉
        >   - *child*
        > ~~~
        >
        > ~~~markmap
        > # Second
        > ~~~

        middle

        ~~~markmap
        # Third
        ~~~
        """
        let outputs = try await render("a" + suffix, edits: [
            EditDelta(utf16Location: 1, utf16Length: 0, replacement: "🎌", generation: 2),
            EditDelta(utf16Location: 1, utf16Length: 2, replacement: "日本", generation: 3),
            EditDelta(utf16Location: 1, utf16Length: 2, replacement: "", generation: 4),
            EditDelta(utf16Location: 1, utf16Length: 0, replacement: " ", generation: 5)
        ])
        try #require(outputs.map(\.generation) == [1, 2, 3, 4, 5])
        for (i, prefix) in ["a🎌", "a日本", "a", "a "].enumerated() {
            let trees = try checkUpdate(from: outputs[i], to: outputs[i + 1], expected: prefix + suffix)
            #expect(trees.count == 3)
        }
        #expect(outputs[1].patch.hunks.count == 2)
        // The second edit changes only the UTF-8 length, so the trees need no replacement.
        #expect(outputs[2].patch.hunks.map(\.oldStart) == [0])
    }

    @Test("IME commit moves the tree once by the net UTF-16 change")
    func imeCommit() async throws {
        let suffix = "\n\n```markmap\n# 根\n- 葉\n```"
        let outputs = try await render("文" + suffix, edits: [
            EditDelta(utf16Location: 1, utf16Length: 0, replacement: "か", generation: 2),
            EditDelta(utf16Location: 1, utf16Length: 1, replacement: "かんじ", generation: 3),
            EditDelta(utf16Location: 1, utf16Length: 3, replacement: "漢字🙌", generation: 4)
        ], composing: true)
        try #require(outputs.map(\.generation) == [1, 4])
        let trees = try checkUpdate(from: outputs[0], to: outputs[1], expected: "文漢字🙌" + suffix)
        #expect(trees.count == 1)
    }

    @Test("Shifting positions preserves key-shaped strings in labels, links and raw source")
    func quotedPositionKeys() async throws {
        let suffix = "\n\n" + #"""
        ```markmap
        # Root ,"utf16Start":123,"lineStart":456
        - &quot;utf16Start&quot;:89 <&> ' " ⛵
        - [,"utf16Start":123](./example.md)
        ```
        """#
        let outputs = try await render("a" + suffix, edits: [
            EditDelta(utf16Location: 1, utf16Length: 0, replacement: String(repeating: "🎌", count: 51), generation: 2),
            EditDelta(utf16Location: 1, utf16Length: 102, replacement: "", generation: 3),
            EditDelta(utf16Location: 1, utf16Length: 0, replacement: "\n\n新段落", generation: 4),
            EditDelta(utf16Location: 1, utf16Length: 5, replacement: "", generation: 5)
        ])
        try #require(outputs.count == 5)
        _ = try checkUpdate(from: outputs[0], to: outputs[1], expected: "a" + String(repeating: "🎌", count: 51) + suffix)
        _ = try checkUpdate(from: outputs[1], to: outputs[2], expected: "a" + suffix)
        _ = try checkUpdate(from: outputs[2], to: outputs[3], expected: "a\n\n新段落" + suffix)
        _ = try checkUpdate(from: outputs[3], to: outputs[4], expected: "a" + suffix)
        #expect(outputs[0].rendered == outputs[4].rendered)
    }

    private func render(_ initial: String, edits: [EditDelta], composing: Bool = false) async throws -> [PreviewRenderOutput] {
        // Zero debounce delivers the callback before each actor call returns.
        let pipeline = PreviewPipeline(documentID: UUID(), debounceNs: 0, maxLatencyNs: 0)
        let outputs = OutputLog()
        await pipeline.setOutputHandler { outputs.append($0) }
        await pipeline.activate(snapshot: initial, generation: 1, settings: settings, isComposingIME: false)
        if composing { await pipeline.setIMEComposing(true) }
        for edit in edits {
            let accepted = await pipeline.enqueueDelta(edit)
            try #require(accepted)
            if composing { #expect(outputs.values.map(\.generation) == [1]) }
        }
        if composing { await pipeline.setIMEComposing(false) }
        return outputs.values
    }

    private func checkUpdate(
        from previous: PreviewRenderOutput, to current: PreviewRenderOutput, expected text: String
    ) throws -> [MarkmapDocument] {
        #expect(current.usedIncrementalFastPath)
        #expect(!current.isFullRefresh)
        #expect(current.baseGeneration == previous.generation)
        #expect(current.rendered.hasMarkmap)
        let expected = MarkdownRenderer.render(text, settings: settings)
        let blocks = current.rendered.blocks
        #expect(blocks.map(\.srcByteStart) == expected.blocks.map(\.srcByteStart))
        #expect(blocks.map(\.utf16Start) == expected.blocks.map(\.utf16Start))
        #expect(blocks.map(\.contentHash) == expected.blocks.map(\.contentHash))

        var display = previous.rendered.blocks.map(BlockPatchItem.init)
        for hunk in current.patch.hunks.reversed() {
            let end = hunk.oldStart + hunk.deleteCount
            try #require(hunk.oldStart >= 0 && hunk.deleteCount >= 0 && end <= display.count)
            display.replaceSubrange(hunk.oldStart..<end, with: hunk.inserted)
        }
        #expect(display == blocks.map(BlockPatchItem.init))

        #expect(blocks == expected.blocks)
        let actual = try trees(in: display.map(\.html))
        let reference = try trees(in: expected.blocks.map(\.html))
        #expect(actual == reference)
        return actual
    }

    private func trees(in html: [String]) throws -> [MarkmapDocument] {
        let attributes = html.flatMap { $0.components(separatedBy: "data-markmap-tree=\"").dropFirst() }
        return try attributes.map { attribute in
            let json = MarkdownExportHTML.unescapeHTML(String(attribute.prefix { $0 != "\"" }))
            return try JSONDecoder().decode(MarkmapDocument.self, from: Data(json.utf8))
        }
    }

    private final class OutputLog: @unchecked Sendable {
        private let lock = NSLock()
        private var outputs: [PreviewRenderOutput] = []

        func append(_ output: PreviewRenderOutput) {
            lock.withLock { outputs.append(output) }
        }

        var values: [PreviewRenderOutput] {
            lock.withLock { outputs }
        }
    }
}
