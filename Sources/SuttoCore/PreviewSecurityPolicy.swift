import Foundation

public enum PreviewSecurityPolicy {
    public static let assetScheme = "sutto-asset"

    public static let allowedAssetPaths: Set<String> = [
        "/katex/katex.min.css",
        "/katex/katex.min.js",
        "/mermaid/mermaid.min.js",
        "/highlight/sutto-highlight.js",
        "/markmap/sutto-markmap.js"
    ]

    public static func isAllowedAssetPath(_ path: String) -> Bool {
        guard !path.contains(".."), !path.contains("\\"), path.hasPrefix("/") else {
            return false
        }
        if allowedAssetPaths.contains(path) {
            return true
        }
        if path.hasPrefix("/katex/fonts/") && path.hasSuffix(".woff2") {
            let filename = String(path.dropFirst("/katex/fonts/".count))
            return !filename.contains("/") && !filename.isEmpty
        }
        if path.hasPrefix("/doc-media/") {
            let token = String(path.dropFirst("/doc-media/".count))
            return !token.isEmpty && token.count <= 64 && token.allSatisfy { $0.isHexDigit }
        }
        return false
    }

    public static func isAllowedExternalNavigation(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    public static func extractLocalFragment(from url: URL) -> String? {
        guard url.scheme?.lowercased() == assetScheme,
              (url.host ?? "").lowercased() == "app",
              url.path.isEmpty || url.path == "/",
              let rawFragment = url.fragment,
              !rawFragment.isEmpty
        else {
            return nil
        }
        let decoded = rawFragment.removingPercentEncoding ?? rawFragment
        return decoded.isEmpty ? nil : decoded
    }

    public static func contentSecurityPolicy(
        nonce: String,
        allowLocalMedia: Bool = false,
        allowRemoteMedia: Bool = false
    ) -> String {
        let imgSrc: String
        let mediaSrc: String
        switch (allowLocalMedia, allowRemoteMedia) {
        case (false, false):
            imgSrc = "'none'"
            mediaSrc = "'none'"
        case (true, false):
            imgSrc = "\(assetScheme):"
            mediaSrc = "\(assetScheme):"
        case (false, true):
            imgSrc = "https:"
            mediaSrc = "https:"
        case (true, true):
            imgSrc = "\(assetScheme): https:"
            mediaSrc = "\(assetScheme): https:"
        }
        return [
            "default-src 'none'",
            "style-src 'unsafe-inline' \(assetScheme):",
            "script-src 'nonce-\(nonce)' \(assetScheme):",
            "font-src \(assetScheme):",
            "img-src \(imgSrc)",
            "connect-src 'none'",
            "media-src \(mediaSrc)",
            "object-src 'none'",
            "frame-src 'none'",
            "base-uri 'none'",
            "form-action 'none'"
        ].joined(separator: "; ")
    }
}
