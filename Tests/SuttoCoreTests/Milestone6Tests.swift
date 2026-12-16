import Foundation
import SuttoCore
import Testing

@Suite("v1.6.0 Syntax Highlighting, Smart Editing, Outline, and Task Toggling")
struct Milestone6Tests {
    @Test("MarkdownSyntaxHighlighter highlights headings, inline syntax, links, tasks, and long code fences (>200 lines) across viewport boundaries")
    func syntaxHighlightingViewportAndFences() {
        let doc = """
        # Title **Bold**

        > Quote with `code` and *em* and ~~del~~

        - [x] Done [link](https://example.com)

        ```swift
        let #notHeading = "**notBold**"
        let y = 2
        ```
        """
        let ns = doc as NSString
        let allSpans = MarkdownSyntaxHighlighter.highlightSpans(in: ns, visibleRange: NSRange(location: 0, length: ns.length))
        #expect(allSpans.contains { $0.kind == .heading })
        #expect(allSpans.contains { $0.kind == .strong })
        #expect(allSpans.contains { $0.kind == .emphasis })
        #expect(allSpans.contains { $0.kind == .strikethrough })
        #expect(allSpans.contains { $0.kind == .inlineCode })
        #expect(allSpans.contains { $0.kind == .blockquote })
        #expect(allSpans.contains { $0.kind == .taskChecked })
        #expect(allSpans.contains { $0.kind == .linkText })
        #expect(allSpans.contains { $0.kind == .linkURL })
        #expect(allSpans.contains { $0.kind == .codeFence })
        #expect(allSpans.contains { $0.kind == .codeBlock })

        // Viewport starting INSIDE a 200-line fenced code block must still detect codeBlock (never heading/strong!)
        var longFence = "```swift\n"
        for i in 0..<220 {
            longFence += "let line\(i) = \"# not heading **not bold**\"\n"
        }
        longFence += "```\n# Real Heading\n"
        let longNS = longFence as NSString
        let fenceIdx = MarkdownFenceIndex(text: longNS)
        let deepRange = longNS.range(of: "let line180")
        #expect(deepRange.location != NSNotFound)
        let partialSpans = MarkdownSyntaxHighlighter.highlightSpans(in: longNS, visibleRange: deepRange, fenceIndex: fenceIdx)
        #expect(!partialSpans.isEmpty)
        #expect(partialSpans.allSatisfy { $0.kind == .codeBlock })
        #expect(!partialSpans.contains { $0.kind == .heading || $0.kind == .strong })
    }

    @Test("MarkdownSyntaxHighlighter stays strictly linear on 100k malformed single-line input")
    func syntaxHighlighterLinearWorstCase() {
        let pathological = String(repeating: "[a](", count: 25_000) as NSString
        let t0 = DispatchTime.now().uptimeNanoseconds
        let spans = MarkdownSyntaxHighlighter.highlightSpans(
            in: pathological,
            visibleRange: NSRange(location: 0, length: pathological.length)
        )
        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0
        #expect(elapsedMs < 100.0)
        #expect(spans.isEmpty)
    }

    @Test("SmartMarkdownEditor handles list/quote Enter continuation, thematic breaks, code fences, Tab/Backtab emoji safety, wrapping, and URL paste guards")
    func smartEditingTransformations() {
        // Bullet continue
        let bullet = "- First item" as NSString
        let cont = SmartMarkdownEditor.handleNewline(in: bullet, selectedRange: NSRange(location: bullet.length, length: 0))
        #expect(cont?.replacementText == "\n- ")

        // Inside code fence: never intercept Enter or Tab
        #expect(SmartMarkdownEditor.handleNewline(in: bullet, selectedRange: NSRange(location: bullet.length, length: 0), isInsideCodeFence: true) == nil)
        #expect(SmartMarkdownEditor.handleTab(in: bullet, selectedRange: NSRange(location: 4, length: 0), isBacktab: false, isInsideCodeFence: true) == nil)

        // Thematic break `* * *` must NOT continue as a bullet
        let hr = "* * *" as NSString
        #expect(SmartMarkdownEditor.handleNewline(in: hr, selectedRange: NSRange(location: hr.length, length: 0)) == nil)

        // Checked task continues as unchecked task
        let task = "  - [x] Ship release" as NSString
        let nextTask = SmartMarkdownEditor.handleNewline(in: task, selectedRange: NSRange(location: task.length, length: 0))
        #expect(nextTask?.replacementText == "\n  - [ ] ")

        // Ordered list increments number and indents by marker width (3 spaces for `1. `)
        let ordered = "3. Third" as NSString
        let nextNum = SmartMarkdownEditor.handleNewline(in: ordered, selectedRange: NSRange(location: ordered.length, length: 0))
        #expect(nextNum?.replacementText == "\n4. ")
        let ordIndent = SmartMarkdownEditor.handleTab(in: ordered, selectedRange: NSRange(location: 4, length: 0), isBacktab: false)
        #expect(ordIndent?.replacementText == "   3. Third")

        // Empty list marker clears the marker cleanly
        let emptyItem = "- " as NSString
        let exitList = SmartMarkdownEditor.handleNewline(in: emptyItem, selectedRange: NSRange(location: emptyItem.length, length: 0))
        #expect(exitList?.replacementRange == NSRange(location: 0, length: 2))
        #expect(exitList?.replacementText == "")

        // Tab indents list item, Shift+Tab outdents without splitting UTF-16 emoji surrogate pairs
        let emojiList = "  - 😀 hello\n  - 🚀 world" as NSString
        let emojiSel = emojiList.range(of: "😀")
        let outdentedEmoji = SmartMarkdownEditor.handleTab(in: emojiList, selectedRange: emojiSel, isBacktab: true)
        #expect(outdentedEmoji?.replacementText == "- 😀 hello\n")
        if let out = outdentedEmoji {
            let updated = emojiList.replacingCharacters(in: out.replacementRange, with: out.replacementText) as NSString
            #expect(updated.substring(with: out.newSelectedRange) == "😀")
        }

        // Blank lines in a multi-line list selection stay blank on Tab
        let multiWithBlank = "- a\n\n- b" as NSString
        let indentedMulti = SmartMarkdownEditor.handleTab(in: multiWithBlank, selectedRange: NSRange(location: 0, length: multiWithBlank.length), isBacktab: false)
        #expect(indentedMulti?.replacementText == "  - a\n\n  - b")

        // Non-list line returns nil for Tab
        #expect(SmartMarkdownEditor.handleTab(in: "Plain paragraph" as NSString, selectedRange: NSRange(location: 5, length: 0), isBacktab: false) == nil)

        // Wrap and toggle unwrap; Cmd+I on `**bold**` must NOT unwrap bold
        let prose = "Hello world" as NSString
        let bolded = SmartMarkdownEditor.wrapSelection(in: prose, selectedRange: NSRange(location: 6, length: 5), prefix: "**", suffix: "**")
        #expect(bolded?.replacementText == "**world**")
        let unbolded = SmartMarkdownEditor.wrapSelection(in: "Hello **world**" as NSString, selectedRange: NSRange(location: 8, length: 5), prefix: "**", suffix: "**")
        #expect(unbolded?.replacementRange == NSRange(location: 6, length: 9))
        #expect(unbolded?.replacementText == "world")
        let italicOnBold = SmartMarkdownEditor.wrapSelection(in: "Hello **world**" as NSString, selectedRange: NSRange(location: 8, length: 5), prefix: "*", suffix: "*")
        #expect(italicOnBold?.replacementText == "*world*")

        // URL paste linkifies selection; wraps unbalanced parentheses in `<...>`
        let linked = SmartMarkdownEditor.linkifySelection(
            in: "Read Sutto docs" as NSString,
            selectedRange: NSRange(location: 5, length: 10),
            urlString: "https://example.com/a(b",
            requireValidURL: true
        )
        #expect(linked?.replacementText == "[Sutto docs](<https://example.com/a(b>)")

        // URL paste refuses to corrupt a selected URL, inline code, link destination, or brackets
        let urlDoc = "Visit https://old.example.com now" as NSString
        let oldURLRange = urlDoc.range(of: "https://old.example.com")
        #expect(SmartMarkdownEditor.linkifySelection(
            in: urlDoc,
            selectedRange: oldURLRange,
            urlString: "https://new.example.com",
            requireValidURL: true
        ) == nil)

        let codeDoc = "Run `target` here" as NSString
        #expect(SmartMarkdownEditor.linkifySelection(
            in: codeDoc,
            selectedRange: codeDoc.range(of: "target"),
            urlString: "https://example.com",
            requireValidURL: true
        ) == nil)

        let linkDestDoc = "[label](https://example.com/path)" as NSString
        #expect(SmartMarkdownEditor.linkifySelection(
            in: linkDestDoc,
            selectedRange: linkDestDoc.range(of: "path"),
            urlString: "https://other.example.com",
            requireValidURL: true
        ) == nil)
    }

    @Test("MarkdownOutlineExtractor extracts ATX and Setext headings with exact LF lines and UTF-16 offsets across U+2028")
    func outlineExtractionAndFiltering() {
        let md = "# はじめに\n\n```bash\n# shell comment not a heading\n```\n\nLine with \u{2028} separator\n\nSetext Title\n============\n\n## 設計方針 ##\n\n### パフォーマンス\n"
        let headings = MarkdownOutlineExtractor.extractHeadings(from: md)
        #expect(headings.count == 4)
        #expect(headings[0].level == 1 && headings[0].title == "はじめに" && headings[0].lineStart == 0)
        #expect(headings[1].level == 1 && headings[1].title == "Setext Title" && headings[1].lineStart == 8)
        #expect(headings[2].level == 2 && headings[2].title == "設計方針" && headings[2].lineStart == 11)
        #expect(headings[3].level == 3 && headings[3].title == "パフォーマンス" && headings[3].lineStart == 13)

        let ns = md as NSString
        #expect(ns.substring(from: headings[2].utf16Start).hasPrefix("## 設計方針"))

        let filtered = MarkdownOutlineExtractor.filter(headings, query: "設計")
        #expect(filtered.count == 1 && filtered[0].title == "設計方針")
    }

    @Test("MD4C emits exact data-task-rel-utf16 and MarkdownTaskToggler edits only real task markers even with fenced code inside list items")
    func taskCheckboxToggling() throws {
        let md = """
        # Tasks

        - [ ] First task

          ```md
          - [ ] Fake task inside code fence
          ```

        - [x] Second task
          - [ ] Nested third
        """
        let rendered = MarkdownRenderer.render(md, settings: .defaults)
        let listBlock = try #require(rendered.blocks.first { $0.kind == .list })
        let ns = md as NSString

        // Extract all data-task-rel-utf16 offsets directly from MD4C HTML
        let regex = try NSRegularExpression(pattern: #"data-task-rel-utf16="(\d+)""#)
        let htmlNS = listBlock.html as NSString
        let matches = regex.matches(in: listBlock.html, range: NSRange(location: 0, length: htmlNS.length))
        #expect(matches.count == 3)
        let offsets = matches.compactMap { Int(htmlNS.substring(with: $0.range(at: 1))) }
        #expect(offsets.count == 3)

        // Toggle first task [ ] -> [x]
        let edit0 = try #require(MarkdownTaskToggler.toggleTask(
            in: ns,
            blockUTF16Start: listBlock.utf16Start,
            blockUTF16End: listBlock.utf16End,
            relativeUTF16: offsets[0],
            desiredChecked: true
        ))
        #expect(edit0.replacementText == "x")
        #expect(edit0.newCheckedState == true)
        let after0 = ns.replacingCharacters(in: edit0.replacementRange, with: edit0.replacementText)
        #expect(after0.contains("- [x] First task"))
        #expect(after0.contains("- [ ] Fake task inside code fence"))

        // Idempotency: requesting desiredChecked == false on already-unchecked task returns nil
        #expect(MarkdownTaskToggler.toggleTask(
            in: ns,
            blockUTF16Start: listBlock.utf16Start,
            blockUTF16End: listBlock.utf16End,
            relativeUTF16: offsets[0],
            desiredChecked: false
        ) == nil)

        // Toggle second task [x] -> [ ] (must NOT hit the fake task inside the code fence!)
        let edit1 = try #require(MarkdownTaskToggler.toggleTask(
            in: ns,
            blockUTF16Start: listBlock.utf16Start,
            blockUTF16End: listBlock.utf16End,
            relativeUTF16: offsets[1],
            desiredChecked: false
        ))
        #expect(edit1.replacementText == " ")
        #expect(edit1.newCheckedState == false)
        let after1 = ns.replacingCharacters(in: edit1.replacementRange, with: edit1.replacementText)
        #expect(after1.contains("- [ ] Second task"))
        #expect(after1.contains("- [ ] Fake task inside code fence"))
    }
}
