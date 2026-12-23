import Foundation

public struct BlockPatchItem: Sendable, Equatable, Codable {
    public let contentHash: String
    public let hasMath: Bool
    public let hasMermaid: Bool
    public let hasMedia: Bool
    public let hasMarkmap: Bool
    public let html: String

    public init(block: RenderedBlock) {
        self.contentHash = String(block.contentHash, radix: 16)
        self.hasMath = block.hasMath
        self.hasMermaid = block.hasMermaid
        self.hasMedia = block.hasMedia
        self.hasMarkmap = block.hasMarkmap
        self.html = block.html
    }
}

public struct BlockEditHunk: Sendable, Equatable, Codable {
    public let oldStart: Int
    public let deleteCount: Int
    public let inserted: [BlockPatchItem]

    public init(oldStart: Int, deleteCount: Int, inserted: [BlockPatchItem]) {
        self.oldStart = oldStart
        self.deleteCount = deleteCount
        self.inserted = inserted
    }
}

public struct BlockDiffPatch: Sendable, Equatable, Codable {
    public let hunks: [BlockEditHunk]

    public var totalInsertedCount: Int {
        hunks.reduce(0) { $0 + $1.inserted.count }
    }

    public init(hunks: [BlockEditHunk]) {
        self.hunks = hunks
    }
}

public enum BlockDiffer {
    public static func diff(old: [RenderedBlock], new: [RenderedBlock]) -> BlockDiffPatch {
        let oldCount = old.count
        let newCount = new.count
        if oldCount == newCount && sharesStorage(old, new) {
            return BlockDiffPatch(hunks: [])
        }

        var prefix = 0
        let maxPrefix = min(oldCount, newCount)
        while prefix < maxPrefix && sameVisualContent(old[prefix], new[prefix]) {
            prefix += 1
        }

        var suffix = 0
        let maxSuffix = min(oldCount - prefix, newCount - prefix)
        while suffix < maxSuffix
            && sameVisualContent(old[oldCount - 1 - suffix], new[newCount - 1 - suffix])
        {
            suffix += 1
        }

        let oldEnd = oldCount - suffix
        let newEnd = newCount - suffix
        var oldStart = prefix
        var newStart = prefix
        var hunks: [BlockEditHunk] = []

        // Preserve aligned interior blocks before searching for moved content.
        // Otherwise a renumbered heading can steal a later duplicate's match and
        // cause the intervening paragraphs and maps to be removed and reinserted.
        let overlap = min(oldEnd, newEnd) - prefix
        for offset in 0..<overlap {
            let oi = oldEnd - overlap + offset
            let ni = newEnd - overlap + offset
            guard sameVisualContent(old[oi], new[ni]) else { continue }
            if oldStart < oi || newStart < ni {
                appendChanges(old: old[oldStart..<oi], new: new[newStart..<ni], to: &hunks)
            }
            oldStart = oi + 1
            newStart = ni + 1
        }
        if oldStart < oldEnd || newStart < newEnd {
            appendChanges(old: old[oldStart..<oldEnd], new: new[newStart..<newEnd], to: &hunks)
        }
        return BlockDiffPatch(hunks: hunks)
    }

    // Compare addresses only while both immutable buffers are alive. Independent
    // arrays still need the exact byte and flag comparisons below.
    private static func sharesStorage(_ a: [RenderedBlock], _ b: [RenderedBlock]) -> Bool {
        a.withUnsafeBufferPointer { lhs in
            b.withUnsafeBufferPointer { rhs in lhs.baseAddress == rhs.baseAddress }
        }
    }

    // The C hash precedes tree embedding. Bucket identical fences by their
    // final bytes to avoid probing every other absolute position in the gap.
    private static func anchorHash(_ block: RenderedBlock) -> UInt64 {
        guard block.hasMarkmap else { return block.contentHash }
        var html = block.html
        var hasher = Hasher()
        html.withUTF8 { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
        return UInt64(truncatingIfNeeded: hasher.finalize())
    }

    private static func appendChanges(
        old: ArraySlice<RenderedBlock>, new: ArraySlice<RenderedBlock>, to hunks: inout [BlockEditHunk]
    ) {
        var oldStart = old.startIndex
        var newStart = new.startIndex
        func emit(untilOld oi: Int, new ni: Int) {
            guard oldStart < oi || newStart < ni else { return }
            hunks.append(BlockEditHunk(
                oldStart: oldStart, deleteCount: oi - oldStart,
                inserted: new[newStart..<ni].map(BlockPatchItem.init)
            ))
        }

        if !old.isEmpty && !new.isEmpty && (old.count > 1 || new.count > 1) {
            var candidates: [UInt64: [Int]] = [:]
            candidates.reserveCapacity(old.count)
            for i in old.indices.reversed() {
                candidates[anchorHash(old[i]), default: []].append(i)
            }
            for ni in new.indices {
                let key = anchorHash(new[ni])
                while let i = candidates[key]?.last, i < oldStart {
                    candidates[key]?.removeLast()
                }
                guard let oi = candidates[key]?.last(where: { sameVisualContent(old[$0], new[ni]) }) else { continue }
                emit(untilOld: oi, new: ni)
                oldStart = oi + 1
                newStart = ni + 1
            }
        }
        emit(untilOld: old.endIndex, new: new.endIndex)
    }

    static func sameVisualContent(_ a: RenderedBlock, _ b: RenderedBlock) -> Bool {
        a.contentHash == b.contentHash
            && a.kind == b.kind
            && a.hasMath == b.hasMath
            && a.hasMermaid == b.hasMermaid
            && a.hasAlert == b.hasAlert
            && a.hasMedia == b.hasMedia
            && a.hasMarkmap == b.hasMarkmap
            && sameHTML(a.html, b.html)
    }

    // Swift String equality allows canonical equivalence. Compare the actual
    // bytes and skip the scan for shared storage in unchanged preview blocks.
    private static func sameHTML(_ a: String, _ b: String) -> Bool {
        var lhs = a, rhs = b
        return lhs.withUTF8 { left in
            rhs.withUTF8 { right in
                guard left.count == right.count else { return false }
                guard let l = left.baseAddress, let r = right.baseAddress else { return left.isEmpty }
                return l == r || memcmp(l, r, left.count) == 0
            }
        }
    }
}
