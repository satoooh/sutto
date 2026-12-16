import Foundation
import Testing
@testable import SuttoCore

@Suite("Markmap Core: Parser, Renderer, Settings, Security, Highlighting, and Pipeline")
struct MarkmapCoreTests {
    @Test("MarkmapParser builds single-root vs synthetic-root trees across headings, Setext, nested lists, tasks, and paragraphs")
    func hierarchyAndRootNormalization() {
        let singleRootMD = """
        # Architecture

        Overview summary

        ## Core
        - Parser
        \t- Lexer
        \t- AST
        - [x] Renderer
        - [ ] Exporter

        Setext Section
        ---
        1. Step one
        2) Step two
        """
        let doc = MarkmapParser.parse(singleRootMD, fallbackTitle: "Ignored")
        #expect(doc.root.title == "Architecture")
        #expect(doc.root.depth == 0)
        #expect(doc.root.children.count == 3) // Overview summary, Core, Setext Section
        #expect(doc.root.children[0].title == "Overview summary")
        #expect(doc.root.children[0].depth == 1)
        #expect(doc.root.children[0].children.isEmpty)

        let core = doc.root.children[1]
        #expect(core.title == "Core")
        #expect(core.depth == 1)
        #expect(core.children.count == 3)
        #expect(core.children[0].title == "Parser")
        #expect(core.children[0].children.map(\.title) == ["Lexer", "AST"])
        #expect(core.children[0].children[0].depth == 3)
        #expect(core.children[1].checked == true)
        #expect(core.children[1].title == "Renderer")
        #expect(core.children[2].checked == false)
        #expect(core.children[2].title == "Exporter")

        let setext = doc.root.children[2]
        #expect(setext.title == "Setext Section")
        #expect(setext.depth == 1)
        #expect(setext.children.map(\.title) == ["Step one", "Step two"])
        #expect(doc.nodeCount == 11)

        let multiTopMD = """
        # Branch A
        - Leaf A

        # Branch B
        - Leaf B
        """
        let multiDoc = MarkmapParser.parse(multiTopMD, fallbackTitle: "Roadmap")
        #expect(multiDoc.root.title == "Roadmap")
        #expect(multiDoc.root.depth == 0)
        #expect(multiDoc.root.children.count == 2)
        #expect(multiDoc.root.children[0].title == "Branch A")
        #expect(multiDoc.root.children[0].depth == 1)
        #expect(multiDoc.root.children[0].children[0].depth == 2)
        #expect(multiDoc.nodeCount == 5)

        let emptyDoc = MarkmapParser.parse("", fallbackTitle: "Empty Map")
        #expect(emptyDoc.root.title == "Empty Map")
        #expect(emptyDoc.root.depth == 0)
        #expect(emptyDoc.root.children.isEmpty)
        #expect(emptyDoc.nodeCount == 1)
    }

    @Test("MarkmapParser skips nested fenced code blocks and horizontal rules")
    func skipsFencedCodeBlocksAndHRs() {
        let md = """
        # Guide

        ---
        ***
        * * *

        ```swift
        # Not a heading
        - Not a list item
        ```

        - Real item
        """
        let doc = MarkmapParser.parse(md)
        #expect(doc.root.title == "Guide")
        #expect(doc.root.children.count == 1)
        #expect(doc.root.children[0].title == "Real item")
    }

    @Test("MarkmapParser parses inline tokens and strips unsafe URL schemes")
    func inlineTokensAndURLSecurity() {
        let md = """
        # **Bold** __Also__ *Em* _It_ foo_bar_baz `code()` ~~Old~~ [Safe](https://example.com/a_(b)) [Frag](#sec) [Rel](docs/guide.md#s1) [XSS](javascript:alert(1)) [Data](data:text/html,hi)
        """
        let doc = MarkmapParser.parse(md)
        let tokens = doc.root.tokens
        #expect(tokens.contains(.strong("Bold")))
        #expect(tokens.contains(.strong("Also")))
        #expect(tokens.contains(.emphasis("Em")))
        #expect(tokens.contains(.emphasis("It")))
        #expect(tokens.contains(.text(" foo_bar_baz ")))
        #expect(tokens.contains(.code("code()")))
        #expect(tokens.contains(.strikethrough("Old")))
        #expect(tokens.contains(.link(label: "Safe", url: "https://example.com/a_(b)")))
        #expect(tokens.contains(.link(label: "Frag", url: "#sec")))
        #expect(tokens.contains(.link(label: "Rel", url: "docs/guide.md#s1")))
        // Unsafe URLs must degrade to plain text without .link
        #expect(!tokens.contains { if case .link(_, let u) = $0 { return u.contains("javascript") || u.contains("data:") }; return false })
        #expect(doc.root.title.contains("XSS"))
        #expect(doc.root.title.contains("Data"))
    }

    @Test("MarkmapParser extracts nested and flat YAML frontmatter options and encodes compact JSON")
    func frontmatterOptionsAndJSONRoundTrip() throws {
        let nestedMD = """
        ---
        title: Ignored Outer
        markmap:
          initialExpandLevel: 2
          maxWidth: 240
          layout: balanced # center tree
        ---

        # 日本語ルート
        - サブ項目
        """
        let doc = MarkmapParser.parse(nestedMD)
        #expect(doc.options.initialExpandLevel == 2)
        #expect(doc.options.maxWidth == 240)
        #expect(doc.options.layout == .balanced)
        #expect(doc.root.title == "日本語ルート")
        #expect(doc.root.lineStart == 8)

        let flatMD = """
        ---
        initialExpandLevel: 1
        maxWidth: 300
        layout: right
        ---

        # Root
        """
        let flatDoc = MarkmapParser.parse(flatMD)
        #expect(flatDoc.options == MarkmapOptions(initialExpandLevel: 1, maxWidth: 300, layout: .right))

        let json = try #require(MarkmapParser.encodeJSON(doc))
        let decoded = try JSONDecoder().decode(MarkmapDocument.self, from: Data(json.utf8))
        #expect(decoded == doc)
    }

    @Test("MarkmapParser assigns edit-resilient deterministic IDs and exact source offsets")
    func stableIDsAndSourceOffsets() {
        let beforeMD = """
        # Plan
        - Alpha
        - Target
          - Sub
        - Alpha
        """
        let afterMD = """
        # Plan
        - Inserted Sibling
        - Alpha
        - Target
          - Sub
        - Alpha
        """
        let d1 = MarkmapParser.parse(beforeMD, baseLineOffset: 10, baseUTF16Offset: 100)
        let d2 = MarkmapParser.parse(afterMD, baseLineOffset: 10, baseUTF16Offset: 100)

        let target1 = d1.root.children.first { $0.title == "Target" }
        let target2 = d2.root.children.first { $0.title == "Target" }
        #expect(target1 != nil && target1?.id == target2?.id)
        #expect(target1?.children[0].id == target2?.children[0].id)

        // Duplicate siblings under same parent get #0 and #1
        let alphas1 = d1.root.children.filter { $0.title == "Alpha" }
        #expect(alphas1.count == 2)
        #expect(alphas1[0].id != alphas1[1].id)
        #expect(alphas1[0].id.hasSuffix("#0"))
        #expect(alphas1[1].id.hasSuffix("#1"))

        // Verify baseLineOffset / baseUTF16Offset propagation
        #expect(d1.root.lineStart == 10)
        #expect(d1.root.utf16Start == 100)
        #expect(target1?.lineStart == 12)
        #expect(target1?.children[0].lineStart == 13)
    }

    @Test("MarkdownRenderer emits data-markmap-tree when enabled, supports nested fences, and falls back when disabled")
    func rendererIntegration() throws {
        let md = """
        ---
        title: Spec
        ---

        # Intro

        ```markmap
        # Map Root
        - Branch 1
        ```

        - List wrapper
          ```markmap
          # Nested Root
          - Nested Leaf
          ```

        ```swift
        let x = 1
        ```
        """

        let offDoc = MarkdownRenderer.render(md, settings: ExtensionSettings(markmapEnabled: false))
        #expect(offDoc.hasMarkmap == false)
        let offHasAnyMarkmap = offDoc.blocks.contains(where: \.hasMarkmap)
        #expect(!offHasAnyMarkmap)
        let offCombined = offDoc.blocks.map(\.html).joined()
        #expect(offCombined.contains("<pre><code class=\"language-markmap\">"))
        #expect(!offCombined.contains("data-markmap-tree"))

        let onDoc = MarkdownRenderer.render(md, settings: ExtensionSettings(markmapEnabled: true))
        #expect(onDoc.didFail == false)
        #expect(onDoc.hasMarkmap == true)

        let topMarkmapBlock = try #require(onDoc.blocks.first { $0.kind == .code && $0.hasMarkmap })
        #expect(topMarkmapBlock.html.contains("class=\"sutto-markmap-block\""))
        #expect(topMarkmapBlock.html.contains("data-markmap-tree=\""))
        #expect(topMarkmapBlock.html.contains("<pre class=\"sutto-markmap-source\"><code class=\"language-markmap\">"))

        // Extract JSON attribute from top block and verify lineStart points inside the ```markmap fence (line 7, 0-based)
        let treeAttrRange = try #require(topMarkmapBlock.html.range(of: "data-markmap-tree=\""))
        let afterStart = treeAttrRange.upperBound
        let endQuote = try #require(topMarkmapBlock.html[afterStart...].firstIndex(of: "\""))
        let escapedJSON = String(topMarkmapBlock.html[afterStart..<endQuote])
        let json = escapedJSON
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
        let decodedTree = try JSONDecoder().decode(MarkmapDocument.self, from: Data(json.utf8))
        #expect(decodedTree.root.title == "Map Root")
        #expect(decodedTree.root.lineStart == 7)
        let ns = md as NSString
        #expect(ns.substring(from: decodedTree.root.utf16Start).hasPrefix("# Map Root"))

        // Nested markmap block inside list item also receives data-markmap-tree
        let listMarkmapBlock = try #require(onDoc.blocks.first { $0.kind == .list && $0.hasMarkmap })
        #expect(listMarkmapBlock.html.contains("data-markmap-tree=\""))
        #expect(listMarkmapBlock.html.contains("Nested Root"))

        // Regular swift code block stays untouched
        let swiftBlock = try #require(onDoc.blocks.last { $0.kind == .code })
        #expect(swiftBlock.hasMarkmap == false)
        #expect(!swiftBlock.html.contains("sutto-markmap"))
    }

    @Test("ExtensionSettings persists markmapEnabled and PreviewSecurityPolicy allows sutto-markmap.js")
    func settingsAndSecurityPolicy() {
        let suiteName = "sutto.test.markmap.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ExtensionSettingsStore(defaults: defaults)
        #expect(store.load().markmapEnabled == false)

        store.save(ExtensionSettings(githubAlertsEnabled: false, texMathEnabled: false, mermaidEnabled: false, markmapEnabled: true))
        #expect(store.load().markmapEnabled == true)

        #expect(PreviewSecurityPolicy.isAllowedAssetPath("/markmap/sutto-markmap.js") == true)
        #expect(PreviewSecurityPolicy.isAllowedAssetPath("/markmap/../secret.js") == false)
    }

    @Test("Syntax highlighting, smart editing fence queries, and Quick Outline work properly for markmap fences")
    func highlightingAndEditingInMarkmapFence() {
        let doc = """
        # Outer Heading

        ```markmap
        # Map **Bold**
        - [x] Task [link](https://example.com)
        ```

        ```swift
        # Swift comment
        - not a list
        ```
        """
        let ns = doc as NSString
        let fenceIndex = MarkdownFenceIndex(text: ns)
        let spans = MarkdownSyntaxHighlighter.highlightSpans(
            in: ns,
            visibleRange: NSRange(location: 0, length: ns.length),
            fenceIndex: fenceIndex
        )

        let mapHeadingRange = ns.range(of: "Map ")
        let taskRange = ns.range(of: "[x]")
        let swiftLineRange = ns.range(of: "# Swift comment")

        #expect(spans.contains { $0.kind == .heading && NSIntersectionRange($0.range, mapHeadingRange).length > 0 })
        #expect(spans.contains { $0.kind == .strong })
        #expect(spans.contains { $0.kind == .taskChecked && NSIntersectionRange($0.range, taskRange).length > 0 })
        #expect(spans.contains { $0.kind == .linkText })
        #expect(spans.contains { $0.kind == .codeBlock && NSIntersectionRange($0.range, swiftLineRange).length > 0 })
        #expect(!spans.contains { $0.kind == .heading && NSIntersectionRange($0.range, swiftLineRange).length > 0 })

        // Inside markmap fence: non-markdown fence check is false -> SmartMarkdownEditor works!
        let insideMarkmap = ns.range(of: "- [x] Task").location + 10
        #expect(fenceIndex.isInsideCodeFence(atUTF16Offset: insideMarkmap) == true)
        #expect(fenceIndex.isInsideNonMarkdownCodeFence(atUTF16Offset: insideMarkmap) == false)

        let enterInMap = SmartMarkdownEditor.handleNewline(
            in: ns,
            selectedRange: NSRange(location: insideMarkmap, length: 0),
            isInsideCodeFence: fenceIndex.isInsideNonMarkdownCodeFence(atUTF16Offset: insideMarkmap)
        )
        #expect(enterInMap?.replacementText == "\n- [ ] ")

        // Inside swift fence: non-markdown fence check is true -> SmartMarkdownEditor stays disabled!
        let insideSwift = ns.range(of: "- not a list").location + 12
        #expect(fenceIndex.isInsideNonMarkdownCodeFence(atUTF16Offset: insideSwift) == true)
        #expect(SmartMarkdownEditor.handleNewline(
            in: ns,
            selectedRange: NSRange(location: insideSwift, length: 0),
            isInsideCodeFence: fenceIndex.isInsideNonMarkdownCodeFence(atUTF16Offset: insideSwift)
        ) == nil)

        // Quick Outline still ignores headings inside ```markmap fences
        let outline = MarkdownOutlineExtractor.extractHeadings(from: doc)
        #expect(outline.count == 1)
        #expect(outline[0].title == "Outer Heading")
    }

    @Test("PreviewPipeline threads hasMarkmap across full and incremental paragraph edits")
    func previewPipelineHasMarkmap() async {
        let docID = UUID()
        let pipeline = PreviewPipeline(documentID: docID, debounceNs: 1_000_000, maxLatencyNs: 5_000_000)

        actor Box {
            var outputs: [PreviewRenderOutput] = []
            func append(_ o: PreviewRenderOutput) { outputs.append(o) }
            func all() -> [PreviewRenderOutput] { outputs }
        }
        let box = Box()
        await pipeline.setOutputHandler { output in
            Task { await box.append(output) }
        }

        let initial = "Intro line.\n\n```markmap\n# Root\n- Child\n```\n"
        await pipeline.activate(
            snapshot: initial,
            generation: 1,
            settings: ExtensionSettings(markmapEnabled: true),
            isComposingIME: false
        )
        try? await Task.sleep(nanoseconds: 30_000_000)

        // Safe inline paragraph edit in block 0 triggers fast path; hasMarkmap must remain true
        let delta = EditDelta(utf16Location: 5, utf16Length: 0, replacement: " updated", generation: 2)
        let ok = await pipeline.enqueueDelta(delta)
        #expect(ok == true)
        try? await Task.sleep(nanoseconds: 60_000_000)

        let outputs = await box.all()
        #expect(outputs.count >= 2)
        if let latest = outputs.last {
            #expect(latest.usedIncrementalFastPath == true)
            #expect(latest.rendered.hasMarkmap == true)
            #expect(latest.rendered.blocks.count == 2)
            #expect(latest.rendered.blocks[1].hasMarkmap == true)
        }
    }
}
