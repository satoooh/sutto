import Foundation

public struct ScrollTarget: Sendable, Equatable {
    public let blockIndex: Int
    public let fractionWithinBlock: Double

    public init(blockIndex: Int, fractionWithinBlock: Double) {
        self.blockIndex = blockIndex
        self.fractionWithinBlock = min(max(fractionWithinBlock, 0.0), 1.0)
    }
}

public struct ScrollSyncState: Sendable, Equatable {
    public private(set) var isAutoFollowPaused: Bool = false

    public init() {}

    public mutating func userScrolledPreviewManually() {
        isAutoFollowPaused = true
    }

    public mutating func editorScrolled() -> Bool {
        isAutoFollowPaused = false
        return true
    }

    public mutating func reset() {
        isAutoFollowPaused = false
    }

    public static func target(forSourceLine line: Int, in blocks: [RenderedBlock]) -> ScrollTarget? {
        guard !blocks.isEmpty else { return nil }
        if line <= blocks[0].lineStart {
            return ScrollTarget(blockIndex: 0, fractionWithinBlock: 0.0)
        }
        if let last = blocks.last, line > last.lineEnd {
            return ScrollTarget(blockIndex: blocks.count - 1, fractionWithinBlock: 1.0)
        }

        var lo = 0
        var hi = blocks.count
        while lo + 1 < hi {
            let mid = lo + (hi - lo) / 2
            if blocks[mid].lineStart <= line {
                lo = mid
            } else {
                hi = mid
            }
        }

        let block = blocks[lo]
        let span = max(1, block.lineEnd - block.lineStart + 1)
        let offset = max(0, min(line - block.lineStart, span))
        return ScrollTarget(
            blockIndex: lo,
            fractionWithinBlock: Double(offset) / Double(span)
        )
    }

    public static func sourceLine(forBlockIndex index: Int, in blocks: [RenderedBlock]) -> Int {
        guard !blocks.isEmpty else { return 0 }
        let clamped = min(max(index, 0), blocks.count - 1)
        return blocks[clamped].lineStart
    }
}
