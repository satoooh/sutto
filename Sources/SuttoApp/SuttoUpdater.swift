import AppKit
import Sparkle
import SuttoCore

/// Safe Sparkle 2 wrapper:
/// - Only initializes when Info.plist contains a valid HTTPS `SUFeedURL` and a non-zero 32-byte Ed25519 `SUPublicEDKey`,
///   and never runs in automated benchmark/screenshot modes.
/// - Defers `SPUStandardUpdaterController` startup until after the first window is interactive so cold launch stays fast.
/// - Keeps menu validation strictly side-effect free (never starts Sparkle during `validateMenuItem`).
@MainActor
final class SuttoUpdater {
    let isConfigured: Bool
    private var controller: SPUStandardUpdaterController?
    private var didScheduleStart = false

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
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        NSApp.mainMenu?.update()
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
        }
    }

    func checkForUpdates(_ sender: Any?) {
        guard isConfigured else { return }
        ensureControllerStarted()
        guard let controller, controller.updater.canCheckForUpdates else { return }
        controller.checkForUpdates(sender)
    }
}
