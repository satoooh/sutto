import Foundation
import Testing
@testable import SuttoCore

@Suite("Markmap source positions in incremental previews")
struct MarkmapPreviewTests {
    private let settings = ExtensionSettings(markmapEnabled: true)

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

        // JSON object key order can differ between independent renders.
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
