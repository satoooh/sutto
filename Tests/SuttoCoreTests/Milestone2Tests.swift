import Foundation
import Testing
@testable import SuttoCore

@Suite("MarkdownRenderer C bridge: standard syntax, security, and exact source mapping")
struct MarkdownRendererTests {
    @Test("Renders standard Markdown blocks, task lists, tables, and strips unsafe links/raw HTML")
    func standardMarkdownAndSecurity() {
        let md = """
        # Title

        Hello *em* **strong** ~~del~~ `code` [ok](https://example.com) [ent](https&colon;//example.org) [bad](javascript:alert(1)) [file](file:///etc/passwd) [mail](mailto:a@b.com).

        - [x] Done task
        - [ ] Open task

        > Outer quote
        > > Nested quote

        | Left | Center | Right |
        | :--- | :---: | ---: |
        | a | b | c |

        ---

        <script>alert('xss')</script>
        <img src="https://evil.example/tracker.png" onerror="alert(1)">

        ![Architecture diagram](https://example.com/arch.png)
        """

        let doc = MarkdownRenderer.render(md)
        #expect(doc.didFail == false)
        #expect(doc.blocks.count >= 7)
        #expect(doc.hasMath == false)
        #expect(doc.hasMermaid == false)
        #expect(doc.hasAlerts == false)

        let fullHTML = doc.blocks.map(\.html).joined(separator: "\n")
        #expect(fullHTML.contains("<h1 id=\"title\">Title</h1>"))
        #expect(fullHTML.contains("<em>em</em>"))
        #expect(fullHTML.contains("<strong>strong</strong>"))
        #expect(fullHTML.contains("<del>del</del>"))
        #expect(fullHTML.contains("<code>code</code>"))
        #expect(fullHTML.contains("href=\"https://example.com\""))
        #expect(fullHTML.contains("href=\"https://example.org\""))
        #expect(!fullHTML.contains("javascript:alert"))
        #expect(!fullHTML.contains("href=\"file://"))
        #expect(!fullHTML.contains("href=\"mailto:"))
        #expect(fullHTML.contains("<input type=\"checkbox\" disabled checked>"))
        #expect(fullHTML.contains("<input type=\"checkbox\" disabled>"))
        #expect(fullHTML.contains("<blockquote>"))
        #expect(fullHTML.contains("text-align:left"))
        #expect(fullHTML.contains("text-align:center"))
        #expect(fullHTML.contains("text-align:right"))
        #expect(fullHTML.contains("<hr>"))
        #expect(!fullHTML.contains("<script>"))
        #expect(fullHTML.contains("&lt;script&gt;"))
        #expect(!fullHTML.contains("<img "))
        #expect(fullHTML.contains("sutto-image-placeholder"))
        #expect(fullHTML.contains("Architecture diagram"))
        #expect(fullHTML.contains("https://example.com/arch.png"))
    }

    @Test("Maps exact line numbers and UTF-16 offsets across tight lists, nested lists, setext, emoji, Japanese, empty code blocks, nested quotes, tables, duplicate paragraphs, and CRLF")
    func exactSourceMappingAllEdgeCases() {
        let md = [
            "# 見出し 🎉",
            "",
            "重複段落",
            "",
            "重複段落",
            "",
            "```",
            "```",
            "",
            "> 外側の引用",
            "> > 内側の引用",
            "",
            "| A | B |",
            "| - | - |",
            "| 1 | 2 |",
            "",
            "- 漢字",
            "- 🚀",
            "",
            "1. a",
            "   - n1",
            "   - n2",
            "2. b",
            "   continuation",
            "",
            "Setext Heading",
            "==============",
            "",
            "末尾段落 🚀"
        ].joined(separator: "\r\n")

        let doc = MarkdownRenderer.render(md)
        #expect(doc.didFail == false)
        #expect(doc.blocks.count == 10)

        #expect(doc.blocks[0].kind == .heading)
        #expect(doc.blocks[0].lineStart == 0)
        #expect(doc.blocks[0].lineEnd == 0)

        #expect(doc.blocks[1].kind == .paragraph)
        #expect(doc.blocks[1].lineStart == 2)
        #expect(doc.blocks[1].lineEnd == 2)

        #expect(doc.blocks[2].kind == .paragraph)
        #expect(doc.blocks[2].lineStart == 4)
        #expect(doc.blocks[2].lineEnd == 4)
        #expect(doc.blocks[1].contentHash == doc.blocks[2].contentHash)
        #expect(doc.blocks[2].utf16Start > doc.blocks[1].utf16End)

        #expect(doc.blocks[3].kind == .code)
        #expect(doc.blocks[3].lineStart == 6)
        #expect(doc.blocks[3].lineEnd == 7)

        #expect(doc.blocks[4].kind == .quote)
        #expect(doc.blocks[4].lineStart == 9)
        #expect(doc.blocks[4].lineEnd == 10)

        #expect(doc.blocks[5].kind == .table)
        #expect(doc.blocks[5].lineStart == 12)
        #expect(doc.blocks[5].lineEnd == 14)

        #expect(doc.blocks[6].kind == .list)
        #expect(doc.blocks[6].lineStart == 16)
        #expect(doc.blocks[6].lineEnd == 17)

        #expect(doc.blocks[7].kind == .list)
        #expect(doc.blocks[7].lineStart == 19)
        #expect(doc.blocks[7].lineEnd == 23)

        #expect(doc.blocks[8].kind == .heading)
        #expect(doc.blocks[8].lineStart == 25)
        #expect(doc.blocks[8].lineEnd == 26)

        #expect(doc.blocks[9].kind == .paragraph)
        #expect(doc.blocks[9].lineStart == 28)
        #expect(doc.blocks[9].lineEnd == 28)

        let ns = md as NSString
        for block in doc.blocks {
            #expect(block.utf16Start >= 0)
            #expect(block.utf16End > block.utf16Start)
            #expect(block.utf16End <= ns.length)
        }
        let tightSlice = ns.substring(with: NSRange(location: doc.blocks[6].utf16Start, length: doc.blocks[6].utf16End - doc.blocks[6].utf16Start))
        #expect(tightSlice == "- 漢字\r\n- 🚀")
        let singleTight = MarkdownRenderer.render("- a")
        #expect(singleTight.blocks.count == 1)
        #expect(singleTight.blocks[0].srcByteStart == 0)
        #expect(singleTight.blocks[0].srcByteEnd == 3)
        #expect(singleTight.blocks[0].lineStart == 0)
        #expect(singleTight.blocks[0].lineEnd == 0)
    }

    @Test("Generates collision-free heading anchor IDs for ASCII, Japanese, duplicates, and reserved sutto-root, and permits #fragment links")
    func headingAnchorsAndFragmentLinks() {
        let md = """
        [Jump](#日本語の見出し) [Dup](#foo-2)

        # Foo

        ## Foo 1

        ### Foo

        ## 日本語の見出し

        ## sutto-root
        """
        let doc = MarkdownRenderer.render(md)
        #expect(doc.didFail == false)
        let html = doc.blocks.map(\.html).joined(separator: "\n")
        #expect(html.contains("href=\"#日本語の見出し\""))
        #expect(html.contains("href=\"#foo-2\""))
        #expect(html.contains("<h1 id=\"foo\">Foo</h1>"))
        #expect(html.contains("<h2 id=\"foo-1\">Foo 1</h2>"))
        #expect(html.contains("<h3 id=\"foo-2\">Foo</h3>"))
        #expect(html.contains("<h2 id=\"日本語の見出し\">日本語の見出し</h2>"))
        #expect(html.contains("<h2 id=\"sutto-root-1\">sutto-root</h2>"))
    }

    @Test("Keeps extensions disabled by default")
    func extensionsDisabledByDefault() {
        let md = """
        > [!NOTE]
        > Alert body

        Inline $x^2 + y^2$ math.

        ```mermaid
        graph TD; A-->B;
        ```
        """
        let doc = MarkdownRenderer.render(md, settings: .defaults)
        #expect(doc.hasAlerts == false)
        #expect(doc.hasMath == false)
        #expect(doc.hasMermaid == false)
        let html = doc.blocks.map(\.html).joined()
        #expect(html.contains("<blockquote>"))
        #expect(html.contains("[!NOTE]"))
        #expect(!html.contains("sutto-alert"))
        #expect(!html.contains("sutto-math"))
        #expect(!html.contains("sutto-mermaid"))
    }
}

@Suite("BlockDiffer incremental multi-hunk patching and reference propagation")
struct BlockDifferTests {
    @Test("Single paragraph edit patches only that block")
    func minimalPatchPreservesUntouchedBlocks() {
        let before = """
        # Top

        First paragraph.

        Second paragraph.

        ```swift
        let untouched = 1
        ```
        """
        let after = """
        # Top

        First paragraph edited.
        Extra line in first paragraph.

        Second paragraph.

        ```swift
        let untouched = 1
        ```
        """

        let oldDoc = MarkdownRenderer.render(before)
        let newDoc = MarkdownRenderer.render(after)
        let patch = BlockDiffer.diff(old: oldDoc.blocks, new: newDoc.blocks)

        #expect(patch.hunks.count == 1)
        #expect(patch.hunks[0].oldStart == 1)
        #expect(patch.hunks[0].deleteCount == 1)
        #expect(patch.hunks[0].inserted.count == 1)
    }

    @Test("Disjoint reference-definition propagation leaves interior unchanged paragraph untouched")
    func disjointChangesPreserveInteriorBlocks() {
        let before = """
        First [link][g].

        Untouched middle paragraph with active selection.

        Second [link][g].

        [g]: https://example.com/v1
        """
        let after = """
        First [link][g].

        Untouched middle paragraph with active selection.

        Second [link][g].

        [g]: https://example.com/v2
        """
        let oldDoc = MarkdownRenderer.render(before)
        let newDoc = MarkdownRenderer.render(after)
        let patch = BlockDiffer.diff(old: oldDoc.blocks, new: newDoc.blocks)

        #expect(patch.hunks.count == 2)
        #expect(patch.hunks[0].oldStart == 0)
        #expect(patch.hunks[0].deleteCount == 1)
        #expect(patch.hunks[1].oldStart == 2)
        #expect(patch.hunks[1].deleteCount == 1)
        #expect(patch.hunks[0].inserted[0].html.contains("https://example.com/v2"))
        #expect(patch.hunks[1].inserted[0].html.contains("https://example.com/v2"))
    }
}

@Suite("PreviewPipeline incremental mirror, ordering, IME hold, and baseGeneration tracking")
struct PreviewPipelineTests {
    @Test("Applies sequential UTF-16 deltas across Japanese and emoji accurately")
    func mirrorDeltaAccuracy() {
        let mirror = PreviewDocumentMirror(initialText: "こんにちは 🎉 世界")
        let initialNS = "こんにちは 🎉 世界" as NSString
        let emojiLoc = initialNS.range(of: "🎉").location
        #expect(mirror.apply(EditDelta(utf16Location: emojiLoc, utf16Length: 2, replacement: "🚀✨", generation: 2)) == true)
        #expect(mirror.snapshotString() == "こんにちは 🚀✨ 世界")
    }

    @Test("Rejects out-of-order deltas and recovers cleanly on resyncSnapshot")
    func rejectsOutOfOrderDeltasAndResyncs() async throws {
        let docID = UUID()
        let pipeline = PreviewPipeline(documentID: docID, debounceNs: 5_000_000, maxLatencyNs: 15_000_000)
        let collector = OutputCollector()
        await pipeline.setOutputHandler { output in
            Task { await collector.append(output) }
        }

        await pipeline.activate(snapshot: "abc", generation: 1, settings: .defaults, isComposingIME: false)
        let rejected = await pipeline.enqueueDelta(EditDelta(utf16Location: 0, utf16Length: 0, replacement: "y", generation: 3))
        #expect(rejected == false)

        await pipeline.resyncSnapshot("yxabc", generation: 3)
        try await Task.sleep(nanoseconds: 40_000_000)
        let outputs = await collector.all()
        #expect(outputs.last?.generation == 3)
        #expect(outputs.last?.rendered.blocks.first?.html == "<p>yxabc</p>")
    }

    @Test("Renders immediately on activate, holds during IME including settings change, and flushes on commit")
    func pipelineLifecycleAndIMEHold() async throws {
        let docID = UUID()
        let pipeline = PreviewPipeline(documentID: docID, debounceNs: 5_000_000, maxLatencyNs: 20_000_000)

        let collector = OutputCollector()
        await pipeline.setOutputHandler { output in
            Task { await collector.append(output) }
        }

        await pipeline.activate(snapshot: "# Hello\n", generation: 1, settings: .defaults, isComposingIME: false)
        try await Task.sleep(nanoseconds: 15_000_000)
        var outputs = await collector.all()
        #expect(outputs.count == 1)
        #expect(outputs[0].baseGeneration == 0)
        #expect(outputs[0].generation == 1)

        await pipeline.setIMEComposing(true)
        let ok2 = await pipeline.enqueueDelta(EditDelta(utf16Location: 7, utf16Length: 0, replacement: " かんじ", generation: 2))
        #expect(ok2 == true)
        try await Task.sleep(nanoseconds: 40_000_000)
        outputs = await collector.all()
        #expect(outputs.count == 1)

        let ok3 = await pipeline.enqueueDelta(EditDelta(utf16Location: 8, utf16Length: 3, replacement: "漢字", generation: 3))
        #expect(ok3 == true)
        await pipeline.setIMEComposing(false)
        try await Task.sleep(nanoseconds: 40_000_000)
        outputs = await collector.all()
        #expect(outputs.count == 2)
        #expect(outputs.last?.baseGeneration == 1)
        #expect(outputs.last?.generation == 3)
        #expect(outputs.last?.rendered.blocks.first?.html.contains("漢字") == true)

        await pipeline.deactivate()
        let ok4 = await pipeline.enqueueDelta(EditDelta(utf16Location: 0, utf16Length: 0, replacement: "Z", generation: 4))
        #expect(ok4 == true)
        try await Task.sleep(nanoseconds: 30_000_000)
        outputs = await collector.all()
        #expect(outputs.count == 2)
    }
}

private actor OutputCollector {
    private var items: [PreviewRenderOutput] = []
    func append(_ item: PreviewRenderOutput) { items.append(item) }
    func all() -> [PreviewRenderOutput] { items }
}

@Suite("ScrollSyncState, PreviewSecurityPolicy, and WebViewEvictionPolicy")
struct PreviewInfrastructureTests {
    @Test("Maps lines to blocks and pauses auto-follow on manual preview scroll until editor scrolls")
    func scrollSyncBehavior() {
        let md = "# H1\n\nPara 1\nline 2\n\nPara 2\n"
        let blocks = MarkdownRenderer.render(md).blocks

        let target = ScrollSyncState.target(forSourceLine: 3, in: blocks)
        #expect(target?.blockIndex == 1)

        var sync = ScrollSyncState()
        #expect(sync.isAutoFollowPaused == false)
        sync.userScrolledPreviewManually()
        #expect(sync.isAutoFollowPaused == true)
        #expect(sync.editorScrolled() == true)
        #expect(sync.isAutoFollowPaused == false)
    }

    @Test("Enforces strict asset allowlist, CSP, and HTTP(S)-only external navigation")
    func securityPolicy() {
        #expect(PreviewSecurityPolicy.isAllowedAssetPath("/katex/katex.min.js") == true)
        #expect(PreviewSecurityPolicy.isAllowedAssetPath("/katex/fonts/KaTeX_Main-Regular.woff2") == true)
        #expect(PreviewSecurityPolicy.isAllowedAssetPath("/mermaid/mermaid.min.js") == true)
        #expect(PreviewSecurityPolicy.isAllowedAssetPath("/katex/../../etc/passwd") == false)
        #expect(PreviewSecurityPolicy.isAllowedAssetPath("/etc/passwd") == false)

        #expect(PreviewSecurityPolicy.isAllowedExternalNavigation(URL(string: "https://example.com")!) == true)
        #expect(PreviewSecurityPolicy.isAllowedExternalNavigation(URL(string: "http://example.com")!) == true)
        #expect(PreviewSecurityPolicy.isAllowedExternalNavigation(URL(string: "file:///etc/passwd")!) == false)
        #expect(PreviewSecurityPolicy.isAllowedExternalNavigation(URL(string: "javascript:alert(1)")!) == false)
        #expect(PreviewSecurityPolicy.extractLocalFragment(from: URL(string: "sutto-asset://app/#intro")!) == "intro")
        #expect(PreviewSecurityPolicy.extractLocalFragment(from: URL(string: "sutto-asset://app/#%E6%97%A5%E6%9C%AC%E8%AA%9E")!) == "日本語")
        #expect(PreviewSecurityPolicy.extractLocalFragment(from: URL(string: "sutto-asset://app/katex/katex.min.js#foo")!) == nil)
        #expect(PreviewSecurityPolicy.extractLocalFragment(from: URL(string: "https://example.com/#intro")!) == nil)

        let csp = PreviewSecurityPolicy.contentSecurityPolicy(nonce: "abc123")
        #expect(csp.contains("img-src 'none'"))
        #expect(csp.contains("connect-src 'none'"))
        #expect(csp.contains("nonce-abc123"))
    }

    @Test("MermaidWatchdogPolicy tracks active render tokens and isolates hung block hashes without blocking edited blocks")
    func mermaidWatchdogPolicy() {
        var policy = MermaidWatchdogPolicy(renderTimeoutSeconds: 3.5, probeTimeoutSeconds: 0.5)
        let t1 = policy.beginRender(hash: "hash-a")
        #expect(policy.isActive(hash: "hash-a", token: t1) == true)
        #expect(policy.isActive(hash: "hash-a", token: t1 + 1) == false)

        policy.markBlocked(hash: "hash-a")
        #expect(policy.isBlocked("hash-a") == true)
        #expect(policy.isBlocked("hash-b") == false)
        #expect(policy.activeHash == nil)
        #expect(policy.sortedBlockedHashes == ["hash-a"])

        let t2 = policy.beginRender(hash: "hash-b")
        #expect(policy.isActive(hash: "hash-b", token: t2) == true)
        policy.finishRender(hash: "hash-b")
        #expect(policy.activeHash == nil)
    }

    @Test("Retains at most one hidden WebView and evicts after 30 seconds or memory pressure")
    func evictionPolicy() {
        var policy = WebViewEvictionPolicy(maxHiddenWebViews: 1, idleTimeoutSeconds: 30.0)
        let id1 = UUID()
        let id2 = UUID()
        let t0 = Date(timeIntervalSince1970: 1_000)

        #expect(policy.markHidden(id1, at: t0).isEmpty)
        #expect(policy.markHidden(id2, at: t0.addingTimeInterval(5)) == [id1])
        #expect(policy.evictExpired(at: t0.addingTimeInterval(34)).isEmpty)
        #expect(policy.evictExpired(at: t0.addingTimeInterval(35)) == [id2])

        #expect(policy.markHidden(id1, at: t0).isEmpty)
        #expect(policy.evictAllHidden() == [id1])
    }
}
