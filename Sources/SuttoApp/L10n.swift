import Foundation

enum L10n {
    static func tr(_ key: String, fallback: String) -> String {
        let value = Bundle.main.localizedString(forKey: key, value: fallback, table: nil)
        return value == key ? fallback : value
    }

    static func format(_ key: String, fallback: String, _ args: CVarArg...) -> String {
        let template = tr(key, fallback: fallback)
        return String(format: template, locale: Locale.current, arguments: args)
    }
}
