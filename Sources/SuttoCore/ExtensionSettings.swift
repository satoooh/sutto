import Foundation

public struct ExtensionSettings: Codable, Sendable, Equatable {
    public var githubAlertsEnabled: Bool
    public var texMathEnabled: Bool
    public var mermaidEnabled: Bool

    public init(
        githubAlertsEnabled: Bool = false,
        texMathEnabled: Bool = false,
        mermaidEnabled: Bool = false
    ) {
        self.githubAlertsEnabled = githubAlertsEnabled
        self.texMathEnabled = texMathEnabled
        self.mermaidEnabled = mermaidEnabled
    }

    public static let defaults = ExtensionSettings()
}

public final class ExtensionSettingsStore: @unchecked Sendable {
    public nonisolated(unsafe) static var activeDefaults: UserDefaults = .standard

    private let defaults: UserDefaults
    private let alertsKey = "sutto.extension.githubAlerts"
    private let mathKey = "sutto.extension.texMath"
    private let mermaidKey = "sutto.extension.mermaid"

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? Self.activeDefaults
    }

    public func load() -> ExtensionSettings {
        ExtensionSettings(
            githubAlertsEnabled: defaults.bool(forKey: alertsKey),
            texMathEnabled: defaults.bool(forKey: mathKey),
            mermaidEnabled: defaults.bool(forKey: mermaidKey)
        )
    }

    public func save(_ settings: ExtensionSettings) {
        defaults.set(settings.githubAlertsEnabled, forKey: alertsKey)
        defaults.set(settings.texMathEnabled, forKey: mathKey)
        defaults.set(settings.mermaidEnabled, forKey: mermaidKey)
    }
}
