import Foundation
import SuttoCore

struct MediaDescriptor: Encodable {
    let url: String
    let kind: String
    let isRemote: Bool
}

@MainActor
final class LocalMediaTokenStore {
    private static let maxLocalMediaTokens = 1024

    private(set) var documentDirectory: URL?
    private var documentDirectoryPin: MediaAttachmentPolicy.AuthorizedDirectoryPin?
    private(set) var allowedDroppedMediaURLs: Set<URL> = []
    private(set) var scopeGeneration: UInt64 = 0

    private var tokenToMedia: [String: ResolvedLocalMedia] = [:]
    private var urlToToken: [URL: String] = [:]
    private var tokenOrder: [String] = []

    func updateScope(
        documentDirectory: URL?,
        allowedDroppedURLs: Set<URL>
    ) -> (dirChanged: Bool, scopeChanged: Bool) {
        let normalizedDir = documentDirectory?.resolvingSymlinksInPath().standardizedFileURL
        let dirChanged = (self.documentDirectory != normalizedDir)
        let scopeChanged = (dirChanged || self.allowedDroppedMediaURLs != allowedDroppedURLs)

        if dirChanged {
            documentDirectoryPin = normalizedDir.flatMap { MediaAttachmentPolicy.pinDirectory($0) }
        } else if normalizedDir != nil && documentDirectoryPin == nil {
            documentDirectoryPin = normalizedDir.flatMap { MediaAttachmentPolicy.pinDirectory($0) }
        }
        self.documentDirectory = normalizedDir
        self.allowedDroppedMediaURLs = allowedDroppedURLs

        if scopeChanged {
            scopeGeneration &+= 1
            // Immediately retire old directory/allowlist grants so stale tokens cannot be fetched mid-transition
            clearAll()
        }
        return (dirChanged, scopeChanged)
    }

    func resolve(token: String) -> ResolvedLocalMedia? {
        tokenToMedia[token]
    }

    func clearAll() {
        tokenToMedia.removeAll()
        urlToToken.removeAll()
        tokenOrder.removeAll()
    }

    func clearPin() {
        documentDirectoryPin = nil
    }

    func resolveRelativeMarkdownLink(rawHref: String) -> MediaAttachmentPolicy.ResolvedRelativeMarkdownLink? {
        MediaAttachmentPolicy.resolveAuthorizedRelativeMarkdownLink(
            rawHref: rawHref,
            documentDirectory: documentDirectory,
            directoryPin: documentDirectoryPin
        )
    }

    func buildMediaMap(
        fromHTMLFragments fragments: [String],
        remoteEnabled: Bool,
        pruneUnusedTokens: Bool
    ) -> [String: MediaDescriptor] {
        guard !fragments.isEmpty else {
            if pruneUnusedTokens {
                clearAll()
            }
            return [:]
        }

        var result: [String: MediaDescriptor] = [:]
        var referencedTokens: Set<String> = []

        for html in fragments {
            let hasMediaSrc = html.contains("data-media-src=\"")
            let hasLocalHref = html.contains("data-local-href=\"")
            guard hasMediaSrc || hasLocalHref else { continue }

            if hasMediaSrc {
                for raw in Self.extractAttributeValues(named: "data-media-src", in: html) {
                    if result[raw] != nil { continue }
                    if let resolved = MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
                        rawSource: raw,
                        documentDirectory: documentDirectory,
                        allowedDroppedURLs: allowedDroppedMediaURLs
                    ) {
                        if let token = registerLocalMediaToken(for: resolved, protectedTokens: referencedTokens) {
                            referencedTokens.insert(token)
                            result[raw] = MediaDescriptor(
                                url: "\(PreviewSecurityPolicy.assetScheme):///doc-media/\(token)",
                                kind: resolved.kind.rawValue,
                                isRemote: false
                            )
                        }
                    } else if let (remoteURL, kind) = MediaAttachmentPolicy.isAllowedRemoteHTTPSMediaURL(raw) {
                        if remoteEnabled {
                            result[raw] = MediaDescriptor(
                                url: remoteURL.absoluteString,
                                kind: kind.rawValue,
                                isRemote: true
                            )
                        } else {
                            result[raw] = MediaDescriptor(
                                url: "",
                                kind: "blocked-remote",
                                isRemote: true
                            )
                        }
                    }
                }
            }

            if hasLocalHref {
                for raw in Self.extractAttributeValues(named: "data-local-href", in: html) {
                    if result[raw] != nil { continue }
                    if let resolved = MediaAttachmentPolicy.resolveAuthorizedLocalMedia(
                        rawSource: raw,
                        documentDirectory: documentDirectory,
                        allowedDroppedURLs: allowedDroppedMediaURLs
                    ), resolved.kind == .video {
                        if let token = registerLocalMediaToken(for: resolved, protectedTokens: referencedTokens) {
                            referencedTokens.insert(token)
                            result[raw] = MediaDescriptor(
                                url: "\(PreviewSecurityPolicy.assetScheme):///doc-media/\(token)",
                                kind: resolved.kind.rawValue,
                                isRemote: false
                            )
                        }
                    } else if resolveRelativeMarkdownLink(rawHref: raw) != nil {
                        result[raw] = MediaDescriptor(
                            url: raw,
                            kind: "markdown",
                            isRemote: false
                        )
                    }
                }
            }
        }

        if pruneUnusedTokens {
            let staleTokens = tokenOrder.filter { !referencedTokens.contains($0) }
            for stale in staleTokens {
                if let media = tokenToMedia.removeValue(forKey: stale) {
                    urlToToken.removeValue(forKey: media.fileURL)
                }
            }
            tokenOrder.removeAll { !referencedTokens.contains($0) }
        }

        return result
    }

    /// Mints or reuses a token without ever evicting any token already advertised in `protectedTokens`.
    /// Returns `nil` when `maxLocalMediaTokens` is exhausted by protected tokens (leaving excess items as safe placeholders).
    private func registerLocalMediaToken(
        for media: ResolvedLocalMedia,
        protectedTokens: Set<String>
    ) -> String? {
        if let existing = urlToToken[media.fileURL] {
            tokenToMedia[existing] = media
            return existing
        }
        if tokenOrder.count >= Self.maxLocalMediaTokens {
            if let evictIdx = tokenOrder.firstIndex(where: { !protectedTokens.contains($0) }) {
                let evicted = tokenOrder.remove(at: evictIdx)
                if let oldMedia = tokenToMedia.removeValue(forKey: evicted) {
                    urlToToken.removeValue(forKey: oldMedia.fileURL)
                }
            } else {
                return nil
            }
        }
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        tokenToMedia[token] = media
        urlToToken[media.fileURL] = token
        tokenOrder.append(token)
        return token
    }

    private static func extractAttributeValues(named attrName: String, in html: String) -> [String] {
        let needle = "\(attrName)=\""
        var results: [String] = []
        var searchStart = html.startIndex
        while let range = html.range(of: needle, range: searchStart..<html.endIndex) {
            let valStart = range.upperBound
            guard let endQuote = html[valStart...].firstIndex(of: "\"") else { break }
            let rawAttr = String(html[valStart..<endQuote])
            if !rawAttr.isEmpty {
                results.append(MarkdownExportHTML.unescapeHTML(rawAttr))
            }
            searchStart = html.index(after: endQuote)
        }
        return results
    }
}
