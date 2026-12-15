import AppKit
import Sparkle
import SuttoCore

/// Safe Sparkle 2 wrapper:
/// - Only initializes when Info.plist contains a valid HTTPS `SUFeedURL` and a non-zero 32-byte Ed25519 `SUPublicEDKey`,
///   and never runs in automated benchmark/screenshot modes.
/// - Defers `SPUStandardUpdaterController` startup until after the first window is interactive so cold launch stays fast.
/// - Lets Sparkle own `SUAutomaticallyUpdate` and `SUEnableAutomaticChecks` directly (never overwrites user choices on launch).
/// - Observes live Sparkle updater KVO properties so Settings and menus stay in sync with Sparkle dialogs.
@MainActor
final class SuttoUpdater {
    static let stateDidChangeNotification = Notification.Name("SuttoUpdaterStateDidChange")

    let isConfigured: Bool
    private var controller: SPUStandardUpdaterController?
    private var didScheduleStart = false
    private let observerBag = ObserverBag()

    init(isAutomatedBenchMode: Bool) {
        let info = Bundle.main.infoDictionary
        let feedURL = info?["SUFeedURL"] as? String
        let publicKey = info?["SUPublicEDKey"] as? String
        self.isConfigured = UpdateConfigurationPolicy.shouldEnableUpdater(
            feedURL: feedURL,
            publicKey: publicKey,
            isAutomatedBenchMode: isAutomatedBenchMode
        )
    }

    /// Defers Sparkle initialization until the next main run-loop turn after window creation.
    func startDeferredIfConfigured() {
        guard isConfigured, !didScheduleStart else { return }
        didScheduleStart = true
        DispatchQueue.main.async { [weak self] in
            self?.ensureControllerStarted()
        }
    }

    private func ensureControllerStarted() {
        guard isConfigured, controller == nil else { return }
        let stdController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        controller = stdController
        let spu = stdController.updater
        observerBag.store(spu.observe(\.canCheckForUpdates, options: [.new]) { _, _ in
            Task { @MainActor in
                NSApp.mainMenu?.update()
                NotificationCenter.default.post(name: SuttoUpdater.stateDidChangeNotification, object: nil)
            }
        })
        observerBag.store(spu.observe(\.automaticallyChecksForUpdates, options: [.new]) { _, _ in
            Task { @MainActor in
                NSApp.mainMenu?.update()
                NotificationCenter.default.post(name: SuttoUpdater.stateDidChangeNotification, object: nil)
            }
        })
        observerBag.store(spu.observe(\.automaticallyDownloadsUpdates, options: [.new]) { _, _ in
            Task { @MainActor in
                NotificationCenter.default.post(name: SuttoUpdater.stateDidChangeNotification, object: nil)
            }
        })
        NSApp.mainMenu?.update()
        NotificationCenter.default.post(name: Self.stateDidChangeNotification, object: nil)
    }

    var isReady: Bool {
        controller != nil
    }

    var canCheckForUpdates: Bool {
        guard isConfigured, let controller else { return false }
        return controller.updater.canCheckForUpdates
    }

    var automaticallyChecksForUpdates: Bool {
        get {
            guard isConfigured, let controller else { return false }
            return controller.updater.automaticallyChecksForUpdates
        }
        set {
            guard isConfigured else { return }
            ensureControllerStarted()
            controller?.updater.automaticallyChecksForUpdates = newValue
            NotificationCenter.default.post(name: Self.stateDidChangeNotification, object: nil)
        }
    }

    var automaticallyDownloadsUpdates: Bool {
        get {
            guard isConfigured, let controller else { return false }
            return controller.updater.automaticallyDownloadsUpdates
        }
        set {
            guard isConfigured else { return }
            ensureControllerStarted()
            controller?.updater.automaticallyDownloadsUpdates = newValue
            NotificationCenter.default.post(name: Self.stateDidChangeNotification, object: nil)
        }
    }

    func checkForUpdates(_ sender: Any?) {
        guard isConfigured else { return }
        ensureControllerStarted()
        guard let controller, controller.updater.canCheckForUpdates else { return }
        controller.checkForUpdates(sender)
    }
}
