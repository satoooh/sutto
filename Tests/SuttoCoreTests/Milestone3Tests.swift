import Foundation
import Testing
@testable import SuttoCore

@Suite("Milestone 3 Extensions: GitHub Alerts, TeX Math, and Mermaid")
struct Milestone3ExtensionTests {
    @Test("GitHub Alerts recognizes all 5 types when enabled and falls back to normal blockquote when disabled")
    func githubAlertsAllFiveTypes() {
        let md = """
        > [!NOTE]
        > Note body

        > [!TIP]
        > Tip body

        > [!IMPORTANT]
        > Important body

        > [!WARNING]
        > Warning body

        > [!CAUTION]
        > Caution body
        """

        let offDoc = MarkdownRenderer.render(md, settings: ExtensionSettings(githubAlertsEnabled: false))
        #expect(offDoc.hasAlerts == false)
        let offHTML = offDoc.blocks.map(\.html).joined(separator: "\n")
        #expect(!offHTML.contains("sutto-alert"))
        #expect(offHTML.contains("<blockquote>"))
        #expect(offHTML.contains("[!NOTE]"))
        #expect(offHTML.contains("[!CAUTION]"))

        let onDoc = MarkdownRenderer.render(md, settings: ExtensionSettings(githubAlertsEnabled: true))
        #expect(onDoc.hasAlerts == true)
        #expect(onDoc.blocks.count == 5)
        let expected = [
            ("sutto-alert-note", "Note"),
            ("sutto-alert-tip", "Tip"),
            ("sutto-alert-important", "Important"),
            ("sutto-alert-warning", "Warning"),
            ("sutto-alert-caution", "Caution")
        ]
        for (idx, pair) in expected.enumerated() {
            #expect(onDoc.blocks[idx].kind == .alert)
            #expect(onDoc.blocks[idx].hasAlert == true)
            #expect(onDoc.blocks[idx].html.contains(pair.0))
            #expect(onDoc.blocks[idx].html.contains("<div class=\"sutto-alert-title\">\(pair.1)</div>"))
        }
    }

    @Test("TeX Math recognizes inline, standalone $$ fences, and math fences while excluding code, escapes, and currency")
    func texMathRecognitionAndExclusions() {
        let md = """
        Inline $a_1 + b_2 = \\frac{1}{2}$ and Japanese 面積は$S = \\pi r^2$です.

        Currency $5 and $10 and Japanese 価格は$5と$10です and spaced $ 5 + 5 $.

        Escaped \\$x_1\\$ and inline code `$y_1$` must not convert.

        ```
        $z_1 + z_2$
        ```

        $$
        \\begin{aligned}
        x_1 &= a \\\\
        + x_2 &= b
        - x_3 &= c
        =
        % comment line

        x_4 &= d
        \\end{aligned}
        $$

        ```math
        E = m c^2 \\quad (c_0 = 1)
        ```
        """

        let offDoc = MarkdownRenderer.render(md, settings: ExtensionSettings(texMathEnabled: false))
        #expect(offDoc.hasMath == false)
        let offHTML = offDoc.blocks.map(\.html).joined()
        #expect(!offHTML.contains("sutto-math"))

        let onDoc = MarkdownRenderer.render(md, settings: ExtensionSettings(texMathEnabled: true))
        #expect(onDoc.didFail == false)
        #expect(onDoc.hasMath == true)
        #expect(onDoc.blocks.count == 6)

        #expect(onDoc.blocks[0].hasMath == true)
        #expect(onDoc.blocks[0].html.contains("<span class=\"sutto-math-inline\" data-math-display=\"false\">a_1 + b_2 = \\frac{1}{2}</span>"))
        #expect(onDoc.blocks[0].html.contains("<span class=\"sutto-math-inline\" data-math-display=\"false\">S = \\pi r^2</span>"))
        #expect(!onDoc.blocks[0].html.contains("<em>"))

        #expect(onDoc.blocks[1].hasMath == false)
        #expect(!onDoc.blocks[1].html.contains("sutto-math"))

        #expect(onDoc.blocks[2].hasMath == false)
        #expect(!onDoc.blocks[2].html.contains("sutto-math"))
        #expect(onDoc.blocks[2].html.contains("<code>$y_1$</code>"))

        #expect(onDoc.blocks[3].hasMath == false)
        #expect(!onDoc.blocks[3].html.contains("sutto-math"))

        #expect(onDoc.blocks[4].kind == .math)
        #expect(onDoc.blocks[4].hasMath == true)
        #expect(onDoc.blocks[4].html.contains("sutto-math-block"))
        #expect(onDoc.blocks[4].html.contains("\\begin{aligned}\nx_1 &amp;= a \\\\\n+ x_2 &amp;= b\n- x_3 &amp;= c\n=\n% comment line\n\nx_4 &amp;= d\n\\end{aligned}"))
        #expect(!onDoc.blocks[4].html.contains("<ul>"))
        #expect(!onDoc.blocks[4].html.contains("<h1>"))

        #expect(onDoc.blocks[5].kind == .math)
        #expect(onDoc.blocks[5].hasMath == true)
        #expect(onDoc.blocks[5].html.contains("sutto-math-block"))
        #expect(onDoc.blocks[5].html.contains("E = m c^2 \\quad (c_0 = 1)"))
    }

    @Test("Currency earlier in the same paragraph never steals the opening dollar of later math")
    func currencyDoesNotStealMathOpener() {
        let cases: [(input: String, expectedMath: String)] = [
            ("価格は$5です。面積は$S$です。", "<span class=\"sutto-math-inline\" data-math-display=\"false\">S</span>"),
            ("料金は$10、変数は「$n$」とする。", "<span class=\"sutto-math-inline\" data-math-display=\"false\">n</span>"),
            ("It costs $5 (about ¥750). The radius ($r$) is small.", "<span class=\"sutto-math-inline\" data-math-display=\"false\">r</span>")
        ]
        let settings = ExtensionSettings(texMathEnabled: true)
        for item in cases {
            let doc = MarkdownRenderer.render(item.input, settings: settings)
            #expect(doc.blocks.count == 1)
            let html = doc.blocks[0].html
            #expect(html.contains(item.expectedMath))
            #expect(!html.contains("data-math-display=\"false\">5"))
            #expect(!html.contains("data-math-display=\"false\">10"))
            #expect(html.contains("$5") || html.contains("$10"))
        }
    }

    @Test("Mermaid marks only mermaid code fences when enabled and falls back to ordinary code blocks when disabled")
    func mermaidFencesOnly() {
        let md = """
        ```mermaid
        graph TD
            A[Start] --> B[End]
        ```

        ```swift
        let mermaid = "not a diagram"
        ```
        """

        let offDoc = MarkdownRenderer.render(md, settings: ExtensionSettings(mermaidEnabled: false))
        #expect(offDoc.hasMermaid == false)
        #expect(offDoc.blocks[0].hasMermaid == false)
        #expect(offDoc.blocks[0].html.contains("<pre><code class=\"language-mermaid\">"))

        let onDoc = MarkdownRenderer.render(md, settings: ExtensionSettings(mermaidEnabled: true))
        #expect(onDoc.hasMermaid == true)
        #expect(onDoc.blocks[0].hasMermaid == true)
        #expect(onDoc.blocks[0].html.contains("sutto-mermaid-block"))
        #expect(onDoc.blocks[1].hasMermaid == false)
        #expect(!onDoc.blocks[1].html.contains("sutto-mermaid"))
    }
}
