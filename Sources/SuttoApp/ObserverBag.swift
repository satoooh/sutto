import Foundation

/// RAII container for NotificationCenter observers and KVO tokens.
/// Automatically removes every registered observer on deallocation or explicit `invalidateAll()`.
public final class ObserverBag: @unchecked Sendable {
    private let lock = NSLock()
    private var notificationEntries: [(NotificationCenter, NSObjectProtocol)] = []
    private var kvoEntries: [NSKeyValueObservation] = []

    public init() {}

    public func addObserver(
        forName name: Notification.Name?,
        object: Any? = nil,
        center: NotificationCenter = .default,
        queue: OperationQueue? = .main,
        using block: @escaping @Sendable (Notification) -> Void
    ) {
        let token = center.addObserver(forName: name, object: object, queue: queue, using: block)
        lock.lock()
        notificationEntries.append((center, token))
        lock.unlock()
    }

    public func store(_ observation: NSKeyValueObservation) {
        lock.lock()
        kvoEntries.append(observation)
        lock.unlock()
    }

    public func invalidateAll() {
        lock.lock()
        let notifs = notificationEntries
        let kvos = kvoEntries
        notificationEntries.removeAll()
        kvoEntries.removeAll()
        lock.unlock()

        for (center, token) in notifs {
            center.removeObserver(token)
        }
        for kvo in kvos {
            kvo.invalidate()
        }
    }

    deinit {
        invalidateAll()
    }
}
