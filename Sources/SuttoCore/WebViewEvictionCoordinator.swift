import Foundation

public struct WebViewEvictionRecord: Sendable, Equatable {
    public let documentID: UUID
    public let hiddenAt: Date

    public init(documentID: UUID, hiddenAt: Date) {
        self.documentID = documentID
        self.hiddenAt = hiddenAt
    }
}

public struct WebViewEvictionPolicy: Sendable, Equatable {
    public let maxHiddenWebViews: Int
    public let idleTimeoutSeconds: TimeInterval
    public private(set) var hiddenRecords: [WebViewEvictionRecord] = []

    public init(maxHiddenWebViews: Int = 1, idleTimeoutSeconds: TimeInterval = 30.0) {
        self.maxHiddenWebViews = maxHiddenWebViews
        self.idleTimeoutSeconds = idleTimeoutSeconds
    }

    public mutating func markVisible(_ documentID: UUID) {
        hiddenRecords.removeAll { $0.documentID == documentID }
    }

    public mutating func markHidden(_ documentID: UUID, at now: Date = Date()) -> [UUID] {
        hiddenRecords.removeAll { $0.documentID == documentID }
        hiddenRecords.append(WebViewEvictionRecord(documentID: documentID, hiddenAt: now))

        var toEvict: [UUID] = []
        while hiddenRecords.count > maxHiddenWebViews {
            let oldest = hiddenRecords.removeFirst()
            toEvict.append(oldest.documentID)
        }
        return toEvict
    }

    public mutating func evictExpired(at now: Date = Date()) -> [UUID] {
        var expired: [UUID] = []
        hiddenRecords.removeAll { record in
            if now.timeIntervalSince(record.hiddenAt) >= idleTimeoutSeconds {
                expired.append(record.documentID)
                return true
            }
            return false
        }
        return expired
    }

    public mutating func evictAllHidden() -> [UUID] {
        let ids = hiddenRecords.map(\.documentID)
        hiddenRecords.removeAll()
        return ids
    }

    public mutating func documentClosed(_ documentID: UUID) {
        hiddenRecords.removeAll { $0.documentID == documentID }
    }
}
