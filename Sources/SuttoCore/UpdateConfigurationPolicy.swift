import Foundation

public enum UpdateConfigurationPolicy: Sendable {
    public static let defaultFeedURL = "https://github.com/satoooh/sutto/releases/latest/download/appcast.xml"

    /// Requires a strict HTTPS URL with a real hostname, optional valid port (1...65535),
    /// no embedded credentials, and no whitespace or control characters.
    public static func isValidFeedURL(_ raw: String?) -> Bool {
        guard let raw, !raw.isEmpty else { return false }
        for scalar in raw.unicodeScalars {
            if scalar.value <= 0x20 || scalar.value == 0x7F {
                return false
            }
        }
        guard let components = URLComponents(string: raw),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              let host = components.host,
              !host.isEmpty
        else {
            return false
        }
        if let port = components.port, !(1...65535).contains(port) {
            return false
        }
        return true
    }

    /// Sparkle 2 EdDSA public keys are Base64-encoded non-zero 32-byte Ed25519 keys.
    public static func isValidEdDSAPublicKey(_ raw: String?) -> Bool {
        guard let raw, !raw.isEmpty else { return false }
        for scalar in raw.unicodeScalars {
            if scalar.value <= 0x20 || scalar.value == 0x7F {
                return false
            }
        }
        guard let decoded = Data(base64Encoded: raw), decoded.count == 32 else {
            return false
        }
        return decoded.contains { $0 != 0 }
    }

    /// Updater is enabled only for non-benchmark runs whose bundle carries a valid HTTPS feed URL
    /// and a valid non-zero 32-byte Base64 Ed25519 public key.
    public static func shouldEnableUpdater(
        feedURL: String?,
        publicKey: String?,
        isAutomatedBenchMode: Bool
    ) -> Bool {
        guard !isAutomatedBenchMode else { return false }
        return isValidFeedURL(feedURL) && isValidEdDSAPublicKey(publicKey)
    }
}
