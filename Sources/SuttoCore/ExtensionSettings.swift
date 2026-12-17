import Foundation

public struct ExtensionSettings: Codable, Sendable, Equatable {
    public var githubAlertsEnabled: Bool
    public var texMathEnabled: Bool
    public var mermaidEnabled: Bool
    public var markmapEnabled: Bool

    public init(
        githubAlertsEnabled: Bool = false,
        texMathEnabled: Bool = false,
        mermaidEnabled: Bool = false,
        markmapEnabled: Bool = false
    ) {
        self.githubAlertsEnabled = githubAlertsEnabled
        self.texMathEnabled = texMathEnabled
        self.mermaidEnabled = mermaidEnabled
        self.markmapEnabled = markmapEnabled
    }

    public static let defaults = ExtensionSettings()
}

public final class ExtensionSettingsStore: @unchecked Sendable {
    public static var activeDefaults: UserDefaults {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _activeDefaults
        }
        set {
            lock.lock()
            _activeDefaults = newValue
            lock.unlock()
        }
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var _activeDefaults: UserDefaults = .standard

    private let defaultsOverride: UserDefaults?
    private let alertsKey = "sutto.extension.githubAlerts"
    private let mathKey = "sutto.extension.texMath"
    private let mermaidKey = "sutto.extension.mermaid"
    private let markmapKey = "sutto.extension.markmap"

    private var defaults: UserDefaults {
        defaultsOverride ?? Self.activeDefaults
    }

    public init(defaults: UserDefaults? = nil) {
        self.defaultsOverride = defaults
    }

    public func load() -> ExtensionSettings {
        let store = defaults
        return ExtensionSettings(
            githubAlertsEnabled: store.bool(forKey: alertsKey),
            texMathEnabled: store.bool(forKey: mathKey),
            mermaidEnabled: store.bool(forKey: mermaidKey),
            markmapEnabled: store.bool(forKey: markmapKey)
        )
    }

    public func save(_ settings: ExtensionSettings) {
        let store = defaults
        store.set(settings.githubAlertsEnabled, forKey: alertsKey)
        store.set(settings.texMathEnabled, forKey: mathKey)
        store.set(settings.mermaidEnabled, forKey: mermaidKey)
        store.set(settings.markmapEnabled, forKey: markmapKey)
    }
}
