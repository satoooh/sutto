import Foundation
import SuttoCore

public struct PreviewShellLabels: Encodable, Sendable {
    public struct Markmap: Encodable, Sendable {
        public let fit: String
        public let zoomIn: String
        public let zoomOut: String
        public let expandAll: String
        public let collapseAll: String
        public let toggleLayout: String
    }

    public let copyCode: String
    public let copyHeading: String
    public let allowRemoteMedia: String
    public let emptyTask: String
    public let footnoteBackref: String
    public let frontmatterTitle: String
    public let frontmatterOneProp: String
    public let frontmatterManyProps: String
    public let markmap: Markmap

    public static func localized() -> PreviewShellLabels {
        PreviewShellLabels(
            copyCode: L10n.tr("preview.copyCode", fallback: "Copy code"),
            copyHeading: L10n.tr("preview.copyHeadingLink", fallback: "Copy heading link"),
            allowRemoteMedia: L10n.tr("preview.allowRemoteMediaOnce", fallback: "Load remote media"),
            emptyTask: L10n.tr("preview.taskItemFallback", fallback: "Task item"),
            footnoteBackref: L10n.tr("preview.footnoteBackref", fallback: "Back to reference"),
            frontmatterTitle: L10n.tr("preview.frontmatter.title", fallback: "Frontmatter"),
            frontmatterOneProp: L10n.tr("preview.frontmatter.oneProperty", fallback: "1 property"),
            frontmatterManyProps: L10n.tr("preview.frontmatter.manyProperties", fallback: "%d properties"),
            markmap: Markmap(
                fit: L10n.tr("markmap.hud.fit", fallback: "Fit to view"),
                zoomIn: L10n.tr("markmap.hud.zoomIn", fallback: "Zoom in"),
                zoomOut: L10n.tr("markmap.hud.zoomOut", fallback: "Zoom out"),
                expandAll: L10n.tr("markmap.hud.expandAll", fallback: "Expand all"),
                collapseAll: L10n.tr("markmap.hud.collapseAll", fallback: "Collapse all"),
                toggleLayout: L10n.tr("markmap.hud.toggleLayout", fallback: "Switch layout")
            )
        )
    }
}

public enum PreviewShellHTML {
    private static func encodeInlineScriptJSON<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value),
              let raw = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return raw
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    public static func makeShell(
        nonce: String,
        isDark: Bool,
        zoomScale: Double,
        accentHex: String = "#007aff",
        headerInsetPx: Int = 64,
        languageCode: String = "ja",
        labels: PreviewShellLabels = .localized(),
        allowLocalMedia: Bool = true,
        allowRemoteMedia: Bool = false
    ) -> String {
        let csp = PreviewSecurityPolicy.contentSecurityPolicy(
            nonce: nonce,
            allowLocalMedia: allowLocalMedia,
            allowRemoteMedia: allowRemoteMedia
        )
        let theme = isDark ? "dark" : "light"
        let safeAccent = accentHex.range(of: #"^#[0-9a-fA-F]{6}$"#, options: .regularExpression) != nil
            ? accentHex
            : (isDark ? "#0a84ff" : "#007aff")
        let safeHeaderInset = max(40, headerInsetPx)
        let safeLang = languageCode.lowercased().hasPrefix("ja") ? "ja" : "en"
        let labelsJSON = encodeInlineScriptJSON(labels)
        let css = stylesheet(accentHex: safeAccent, headerInsetPx: safeHeaderInset, zoomScale: zoomScale)
        let domJS = scriptDOM(labelsJSON: labelsJSON, headerInsetPx: safeHeaderInset)
        let bridgeJS = scriptBridge()

        return """
        <!DOCTYPE html>
        <html lang="\(safeLang)" data-theme="\(theme)">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(csp)">
        <meta name="referrer" content="no-referrer">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>Sutto Preview</title>
        <style>
        \(css)
        </style>
        </head>
        <body>
        <main id="sutto-root"></main>
        <div id="sutto-mindmap-root"></div>
        <script nonce="\(nonce)">
        (function() {
        \(domJS)
        \(bridgeJS)
        })();
        </script>
        </body>
        </html>
        """
    }
}
