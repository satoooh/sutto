import AppKit
import Foundation
import SuttoCore

@MainActor
public protocol EvictablePreviewOwner: AnyObject {
    var previewDocumentID: UUID { get }
    func evictWebViewFromPool()
}

@MainActor
public final class WebViewPoolManager {
    public static let shared = WebViewPoolManager()

    private var policy = WebViewEvictionPolicy(maxHiddenWebViews: 1, idleTimeoutSeconds: 30.0)
    private var owners: [UUID: WeakOwner] = [:]
    private var evictionTimer: Timer?
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    private struct WeakOwner {
        weak var value: (any EvictablePreviewOwner)?
    }

    private init() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.handleMemoryPressure()
            }
        }
        source.resume()
        self.memoryPressureSource = source
    }

    public func register(_ owner: any EvictablePreviewOwner) {
        owners[owner.previewDocumentID] = WeakOwner(value: owner)
    }

    public func markVisible(_ documentID: UUID) {
        policy.markVisible(documentID)
        rescheduleIdleTimer()
    }

    public func markHidden(_ documentID: UUID) {
        let evicted = policy.markHidden(documentID, at: Date())
        for id in evicted {
            evictOwner(id)
        }
        rescheduleIdleTimer()
    }

    public func unregister(_ documentID: UUID) {
        policy.documentClosed(documentID)
        owners.removeValue(forKey: documentID)
        rescheduleIdleTimer()
    }

    public func handleMemoryPressure() {
        let evicted = policy.evictAllHidden()
        for id in evicted {
            evictOwner(id)
        }
        rescheduleIdleTimer()
    }

    private func evictOwner(_ id: UUID) {
        if let owner = owners[id]?.value {
            owner.evictWebViewFromPool()
        } else {
            owners.removeValue(forKey: id)
        }
    }

    private func rescheduleIdleTimer() {
        evictionTimer?.invalidate()
        evictionTimer = nil

        guard let oldest = policy.hiddenRecords.first else {
            return
        }
        let elapsed = Date().timeIntervalSince(oldest.hiddenAt)
        let remaining = max(0.1, policy.idleTimeoutSeconds - elapsed)
        evictionTimer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.fireIdleEviction()
            }
        }
    }

    private func fireIdleEviction() {
        let expired = policy.evictExpired(at: Date())
        for id in expired {
            evictOwner(id)
        }
        rescheduleIdleTimer()
    }
}
