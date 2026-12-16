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

    public var isNoOp: Bool {
        hunks.isEmpty
    }

    public var totalInsertedCount: Int {
        hunks.reduce(0) { $0 + $1.inserted.count }
    }

    public var totalDeletedCount: Int {
        hunks.reduce(0) { $0 + $1.deleteCount }
    }

    public init(hunks: [BlockEditHunk]) {
        self.hunks = hunks
    }
}

public enum BlockDiffer {
    public static func diff(old: [RenderedBlock], new: [RenderedBlock]) -> BlockDiffPatch {
        let oldCount = old.count
        let newCount = new.count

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

        let oldMidStart = prefix
        let oldMidEnd = oldCount - suffix
        let newMidStart = prefix
        let newMidEnd = newCount - suffix

        if oldMidStart == oldMidEnd && newMidStart == newMidEnd {
            return BlockDiffPatch(hunks: [])
        }

        var buckets: [UInt64: [Int]] = [:]
        buckets.reserveCapacity(max(0, oldMidEnd - oldMidStart))
        for oi in oldMidStart..<oldMidEnd {
            buckets[old[oi].contentHash, default: []].append(oi)
        }

        var anchors: [(oldIdx: Int, newIdx: Int)] = []
        var oldCursor = oldMidStart
        for ni in newMidStart..<newMidEnd {
            let hash = new[ni].contentHash
            if let candidates = buckets[hash],
               let matchedOld = candidates.first(where: { $0 >= oldCursor && sameVisualContent(old[$0], new[ni]) })
            {
                anchors.append((matchedOld, ni))
                oldCursor = matchedOld + 1
            }
        }

        var hunks: [BlockEditHunk] = []
        var curOld = oldMidStart
        var curNew = newMidStart

        for anchor in anchors {
            if anchor.oldIdx > curOld || anchor.newIdx > curNew {
                let inserted = (curNew..<anchor.newIdx).map { BlockPatchItem(block: new[$0]) }
                hunks.append(
                    BlockEditHunk(
                        oldStart: curOld,
                        deleteCount: anchor.oldIdx - curOld,
                        inserted: inserted
                    )
                )
            }
            curOld = anchor.oldIdx + 1
            curNew = anchor.newIdx + 1
        }

        if oldMidEnd > curOld || newMidEnd > curNew {
            let inserted = (curNew..<newMidEnd).map { BlockPatchItem(block: new[$0]) }
            hunks.append(
                BlockEditHunk(
                    oldStart: curOld,
                    deleteCount: oldMidEnd - curOld,
                    inserted: inserted
                )
            )
        }

        return BlockDiffPatch(hunks: hunks)
    }

    private static func sameVisualContent(_ a: RenderedBlock, _ b: RenderedBlock) -> Bool {
        a.contentHash == b.contentHash
            && a.kind == b.kind
            && a.hasMath == b.hasMath
            && a.hasMermaid == b.hasMermaid
            && a.hasAlert == b.hasAlert
            && a.hasMarkmap == b.hasMarkmap
            && a.html == b.html
    }
}
