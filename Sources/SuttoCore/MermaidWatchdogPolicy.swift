import Foundation

public struct MermaidWatchdogPolicy: Sendable, Equatable {
    public let renderTimeoutSeconds: TimeInterval
    public let probeTimeoutSeconds: TimeInterval

    public private(set) var activeHash: String?
    public private(set) var activeToken: UInt64 = 0
    public private(set) var blockedHashes: Set<String> = []

    public init(renderTimeoutSeconds: TimeInterval = 3.5, probeTimeoutSeconds: TimeInterval = 0.5) {
        self.renderTimeoutSeconds = max(0.05, renderTimeoutSeconds)
        self.probeTimeoutSeconds = max(0.05, probeTimeoutSeconds)
    }

    public mutating func beginRender(hash: String) -> UInt64 {
        activeToken &+= 1
        activeHash = hash
        return activeToken
    }

    public mutating func finishRender(hash: String) {
        if activeHash == hash {
            activeHash = nil
        }
    }

    public mutating func clearActiveRender() {
        activeHash = nil
    }

    public func isActive(hash: String, token: UInt64) -> Bool {
        activeHash == hash && activeToken == token
    }

    public mutating func markBlocked(hash: String) {
        if !hash.isEmpty {
            blockedHashes.insert(hash)
        }
        if activeHash == hash {
            activeHash = nil
        }
    }

    public func isBlocked(_ hash: String) -> Bool {
        blockedHashes.contains(hash)
    }

    public var sortedBlockedHashes: [String] {
        blockedHashes.sorted()
    }
}
