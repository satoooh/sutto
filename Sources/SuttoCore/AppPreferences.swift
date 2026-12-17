import Foundation

public enum AppearancePreference: String, CaseIterable, Sendable, Equatable {
    case system
    case light
    case dark
}

public enum EditorFontStyle: String, CaseIterable, Sendable, Equatable {
    case systemMono
    case proportional
    case menlo
}

public enum EditorLineWidth: String, CaseIterable, Sendable, Equatable {
    case narrow
    case standard
    case wide

    /// Max readable editor column width in points (at 1.0x zoom).
    public var maxEditorWidthPt: Double {
        switch self {
        case .narrow: return 580.0
        case .standard: return 700.0
        case .wide: return 860.0
        }
    }

    /// Max preview reading column width in CSS pixels (at 1.0x zoom).
    public var previewColumnMaxPx: Int {
        switch self {
        case .narrow: return 580
        case .standard: return 680
        case .wide: return 840
        }
    }
}

public enum TabWidthPreference: Int, CaseIterable, Sendable, Equatable {
    case two = 2
    case four = 4
}

public struct AppPreferences: Equatable, Sendable {
    public var appearance: AppearancePreference
    public var autosaveEnabled: Bool
    public var loadRemoteMediaEnabled: Bool
    public var syntaxHighlightingEnabled: Bool
    public var autoReloadCleanFilesEnabled: Bool
    public var editorFontStyle: EditorFontStyle
    public var editorLineWidth: EditorLineWidth
    public var tabWidth: TabWidthPreference
    public var wrapLinesEnabled: Bool

    public static let defaults = AppPreferences(
        appearance: .system,
        autosaveEnabled: true,
        loadRemoteMediaEnabled: false,
        syntaxHighlightingEnabled: true,
        autoReloadCleanFilesEnabled: true,
        editorFontStyle: .systemMono,
        editorLineWidth: .standard,
        tabWidth: .two,
        wrapLinesEnabled: true
    )

    public init(
        appearance: AppearancePreference = .system,
        autosaveEnabled: Bool = true,
        loadRemoteMediaEnabled: Bool = false,
        syntaxHighlightingEnabled: Bool = true,
        autoReloadCleanFilesEnabled: Bool = true,
        editorFontStyle: EditorFontStyle = .systemMono,
        editorLineWidth: EditorLineWidth = .standard,
        tabWidth: TabWidthPreference = .two,
        wrapLinesEnabled: Bool = true
    ) {
        self.appearance = appearance
        self.autosaveEnabled = autosaveEnabled
        self.loadRemoteMediaEnabled = loadRemoteMediaEnabled
        self.syntaxHighlightingEnabled = syntaxHighlightingEnabled
        self.autoReloadCleanFilesEnabled = autoReloadCleanFilesEnabled
        self.editorFontStyle = editorFontStyle
        self.editorLineWidth = editorLineWidth
        self.tabWidth = tabWidth
        self.wrapLinesEnabled = wrapLinesEnabled
    }
}

final class LockedUserDefaultsBox: @unchecked Sendable {
    private let lock = NSLock()
    private nonisolated(unsafe) var storage: UserDefaults

    init(_ initial: UserDefaults = .standard) {
        self.storage = initial
    }

    var value: UserDefaults {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }
}

public final class AppPreferencesStore: @unchecked Sendable {
    private static let activeDefaultsBox = LockedUserDefaultsBox()

    public static var activeDefaults: UserDefaults {
        get { activeDefaultsBox.value }
        set { activeDefaultsBox.value = newValue }
    }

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
        let fontRaw = defaults.string(forKey: keyPrefix + "editorFontStyle") ?? AppPreferences.defaults.editorFontStyle.rawValue
        let fontStyle = EditorFontStyle(rawValue: fontRaw) ?? .systemMono
        let widthRaw = defaults.string(forKey: keyPrefix + "editorLineWidth") ?? AppPreferences.defaults.editorLineWidth.rawValue
        let lineWidth = EditorLineWidth(rawValue: widthRaw) ?? .standard
        let tabRaw = defaults.object(forKey: keyPrefix + "tabWidth") as? Int ?? AppPreferences.defaults.tabWidth.rawValue
        let tabWidth = TabWidthPreference(rawValue: tabRaw) ?? .two
        let wrapLines = defaults.object(forKey: keyPrefix + "wrapLinesEnabled") as? Bool ?? AppPreferences.defaults.wrapLinesEnabled
        return AppPreferences(
            appearance: appearance,
            autosaveEnabled: autosave,
            loadRemoteMediaEnabled: remoteMedia,
            syntaxHighlightingEnabled: syntaxHL,
            autoReloadCleanFilesEnabled: autoReload,
            editorFontStyle: fontStyle,
            editorLineWidth: lineWidth,
            tabWidth: tabWidth,
            wrapLinesEnabled: wrapLines
        )
    }

    public func save(_ prefs: AppPreferences) {
        defaults.set(prefs.appearance.rawValue, forKey: keyPrefix + "appearance")
        defaults.set(prefs.autosaveEnabled, forKey: keyPrefix + "autosaveEnabled")
        defaults.set(prefs.loadRemoteMediaEnabled, forKey: keyPrefix + "loadRemoteMediaEnabled")
        defaults.set(prefs.syntaxHighlightingEnabled, forKey: keyPrefix + "syntaxHighlightingEnabled")
        defaults.set(prefs.autoReloadCleanFilesEnabled, forKey: keyPrefix + "autoReloadCleanFilesEnabled")
        defaults.set(prefs.editorFontStyle.rawValue, forKey: keyPrefix + "editorFontStyle")
        defaults.set(prefs.editorLineWidth.rawValue, forKey: keyPrefix + "editorLineWidth")
        defaults.set(prefs.tabWidth.rawValue, forKey: keyPrefix + "tabWidth")
        defaults.set(prefs.wrapLinesEnabled, forKey: keyPrefix + "wrapLinesEnabled")
    }
}
