import Foundation

public enum AppearancePreference: String, CaseIterable, Sendable, Equatable {
    case system
    case light
    case dark
}

public struct AppPreferences: Equatable, Sendable {
    public var appearance: AppearancePreference
    public var autosaveEnabled: Bool
    public var loadRemoteMediaEnabled: Bool
    public var syntaxHighlightingEnabled: Bool
    public var autoReloadCleanFilesEnabled: Bool

    public static let defaults = AppPreferences(
        appearance: .system,
        autosaveEnabled: true,
        loadRemoteMediaEnabled: false,
        syntaxHighlightingEnabled: true,
        autoReloadCleanFilesEnabled: true
    )

    public init(
        appearance: AppearancePreference = .system,
        autosaveEnabled: Bool = true,
        loadRemoteMediaEnabled: Bool = false,
        syntaxHighlightingEnabled: Bool = true,
        autoReloadCleanFilesEnabled: Bool = true
    ) {
        self.appearance = appearance
        self.autosaveEnabled = autosaveEnabled
        self.loadRemoteMediaEnabled = loadRemoteMediaEnabled
        self.syntaxHighlightingEnabled = syntaxHighlightingEnabled
        self.autoReloadCleanFilesEnabled = autoReloadCleanFilesEnabled
    }
}

public final class AppPreferencesStore: @unchecked Sendable {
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
    nonisolated(unsafe) private static var _activeDefaults: UserDefaults = .standard

    private let defaultsOverride: UserDefaults?
    private let keyPrefix: String

    private var defaults: UserDefaults {
        defaultsOverride ?? Self.activeDefaults
    }

    public init(defaults: UserDefaults? = nil, keyPrefix: String = "sutto.pref.") {
        self.defaultsOverride = defaults
        self.keyPrefix = keyPrefix
    }

    public func load() -> AppPreferences {
        let appearanceRaw = defaults.string(forKey: keyPrefix + "appearance") ?? AppearancePreference.system.rawValue
        let appearance = AppearancePreference(rawValue: appearanceRaw) ?? .system
        let autosave = defaults.object(forKey: keyPrefix + "autosaveEnabled") as? Bool ?? AppPreferences.defaults.autosaveEnabled
        let remoteMedia = defaults.object(forKey: keyPrefix + "loadRemoteMediaEnabled") as? Bool ?? AppPreferences.defaults.loadRemoteMediaEnabled
        let syntaxHL = defaults.object(forKey: keyPrefix + "syntaxHighlightingEnabled") as? Bool ?? AppPreferences.defaults.syntaxHighlightingEnabled
        let autoReload = defaults.object(forKey: keyPrefix + "autoReloadCleanFilesEnabled") as? Bool ?? AppPreferences.defaults.autoReloadCleanFilesEnabled
        return AppPreferences(
            appearance: appearance,
            autosaveEnabled: autosave,
            loadRemoteMediaEnabled: remoteMedia,
            syntaxHighlightingEnabled: syntaxHL,
            autoReloadCleanFilesEnabled: autoReload
        )
    }

    public func save(_ prefs: AppPreferences) {
        defaults.set(prefs.appearance.rawValue, forKey: keyPrefix + "appearance")
        defaults.set(prefs.autosaveEnabled, forKey: keyPrefix + "autosaveEnabled")
        defaults.set(prefs.loadRemoteMediaEnabled, forKey: keyPrefix + "loadRemoteMediaEnabled")
        defaults.set(prefs.syntaxHighlightingEnabled, forKey: keyPrefix + "syntaxHighlightingEnabled")
        defaults.set(prefs.autoReloadCleanFilesEnabled, forKey: keyPrefix + "autoReloadCleanFilesEnabled")
    }
}
