import CMD4C
import Foundation

public enum BlockKind: UInt32, Sendable, Equatable, Codable {
    case paragraph = 0
    case heading = 1
    case code = 2
    case quote = 3
    case list = 4
    case table = 5
    case hr = 6
    case alert = 7
    case math = 8
    case other = 9

    init(cKind: SuttoBlockKind) {
        self = BlockKind(rawValue: cKind.rawValue) ?? .other
    }
}

public struct RenderedBlock: Sendable, Equatable {
    public let kind: BlockKind
    public let srcByteStart: Int
    public let srcByteEnd: Int
    public let lineStart: Int
    public let lineEnd: Int
    public let utf16Start: Int
    public let utf16End: Int
    public let contentHash: UInt64
    public let hasMath: Bool
    public let hasMermaid: Bool
    public let hasAlert: Bool
    public let hasMedia: Bool
    public let html: String

    public init(
        kind: BlockKind,
        srcByteStart: Int,
        srcByteEnd: Int,
        lineStart: Int,
        lineEnd: Int,
        utf16Start: Int,
        utf16End: Int,
        contentHash: UInt64,
        hasMath: Bool,
        hasMermaid: Bool,
        hasAlert: Bool,
        hasMedia: Bool = false,
        html: String
    ) {
        self.kind = kind
        self.srcByteStart = srcByteStart
        self.srcByteEnd = srcByteEnd
        self.lineStart = lineStart
        self.lineEnd = lineEnd
        self.utf16Start = utf16Start
        self.utf16End = utf16End
        self.contentHash = contentHash
        self.hasMath = hasMath
        self.hasMermaid = hasMermaid
        self.hasAlert = hasAlert
        self.hasMedia = hasMedia
        self.html = html
    }
}

public struct RenderedDocument: Sendable, Equatable {
    public let blocks: [RenderedBlock]
    public let hasMath: Bool
    public let hasMermaid: Bool
    public let hasAlerts: Bool
    public let didFail: Bool

    public init(
        blocks: [RenderedBlock],
        hasMath: Bool,
        hasMermaid: Bool,
        hasAlerts: Bool,
        didFail: Bool = false
    ) {
        self.blocks = blocks
        self.hasMath = hasMath
        self.hasMermaid = hasMermaid
        self.hasAlerts = hasAlerts
        self.didFail = didFail
    }

    public static let empty = RenderedDocument(blocks: [], hasMath: false, hasMermaid: false, hasAlerts: false, didFail: false)
    public static let failed = RenderedDocument(blocks: [], hasMath: false, hasMermaid: false, hasAlerts: false, didFail: true)
}

public enum MarkdownRenderer {
    public static func render(_ markdown: String, settings: ExtensionSettings = .defaults) -> RenderedDocument {
        if markdown.isEmpty {
            return .empty
        }

        var flags: UInt32 = 0
        if settings.githubAlertsEnabled {
            flags |= SUTTO_OPT_GITHUB_ALERTS.rawValue
        }
        if settings.texMathEnabled {
            flags |= SUTTO_OPT_TEX_MATH.rawValue
        }
        if settings.mermaidEnabled {
            flags |= SUTTO_OPT_MERMAID.rawValue
        }

        var utf8 = markdown
        return utf8.withUTF8 { buffer -> RenderedDocument in
            guard let base = buffer.baseAddress else { return .empty }
            let rawPtr = UnsafeRawPointer(base).assumingMemoryBound(to: CChar.self)
            var cResult = sutto_md4c_render(rawPtr, buffer.count, flags)
            defer { sutto_md4c_free(&cResult) }

            guard cResult.status == 0 else {
                return .failed
            }
            guard cResult.block_count > 0, let cBlocks = cResult.blocks else {
                return .empty
            }

            var blocks: [RenderedBlock] = []
            blocks.reserveCapacity(cResult.block_count)

            for i in 0..<cResult.block_count {
                let b = cBlocks[i]
                let html: String
                if let htmlPtr = b.html, b.html_len > 0 {
                    let bytes = UnsafeBufferPointer(
                        start: UnsafeRawPointer(htmlPtr).assumingMemoryBound(to: UInt8.self),
                        count: b.html_len
                    )
                    html = String(decoding: bytes, as: UTF8.self)
                } else {
                    html = ""
                }
                blocks.append(
                    RenderedBlock(
                        kind: BlockKind(cKind: b.kind),
                        srcByteStart: Int(b.src_byte_start),
                        srcByteEnd: Int(b.src_byte_end),
                        lineStart: Int(b.line_start),
                        lineEnd: Int(b.line_end),
                        utf16Start: Int(b.utf16_start),
                        utf16End: Int(b.utf16_end),
                        contentHash: b.content_hash,
                        hasMath: (b.flags & SUTTO_BLOCK_FLAG_HAS_MATH.rawValue) != 0,
                        hasMermaid: (b.flags & SUTTO_BLOCK_FLAG_HAS_MERMAID.rawValue) != 0,
                        hasAlert: (b.flags & SUTTO_BLOCK_FLAG_HAS_ALERT.rawValue) != 0,
                        hasMedia: (b.flags & SUTTO_BLOCK_FLAG_HAS_MEDIA.rawValue) != 0,
                        html: html
                    )
                )
            }

            return RenderedDocument(
                blocks: blocks,
                hasMath: (cResult.doc_flags & SUTTO_BLOCK_FLAG_HAS_MATH.rawValue) != 0,
                hasMermaid: (cResult.doc_flags & SUTTO_BLOCK_FLAG_HAS_MERMAID.rawValue) != 0,
                hasAlerts: (cResult.doc_flags & SUTTO_BLOCK_FLAG_HAS_ALERT.rawValue) != 0,
                didFail: false
            )
        }
    }
}
