import Foundation
import SuttoCore
import Testing

@Suite("UpdateConfigurationPolicy validation for Sparkle 2 feed URL and Ed25519 public key")
struct UpdateConfigurationPolicyTests {
    private let validKey = Data(repeating: 0x42, count: 32).base64EncodedString()

    @Test("Accepts only strict HTTPS feed URLs without credentials, controls, or invalid ports")
    func feedURLValidation() {
        #expect(UpdateConfigurationPolicy.isValidFeedURL(UpdateConfigurationPolicy.defaultFeedURL) == true)
        #expect(UpdateConfigurationPolicy.isValidFeedURL("https://example.com:8443/appcast.xml") == true)
        #expect(UpdateConfigurationPolicy.isValidFeedURL("http://example.com/appcast.xml") == false)
        #expect(UpdateConfigurationPolicy.isValidFeedURL("file:///tmp/appcast.xml") == false)
        #expect(UpdateConfigurationPolicy.isValidFeedURL("https://") == false)
        #expect(UpdateConfigurationPolicy.isValidFeedURL("https://:8443/appcast.xml") == false)
        #expect(UpdateConfigurationPolicy.isValidFeedURL("https://user:pass@example.com/appcast.xml") == false)
        #expect(UpdateConfigurationPolicy.isValidFeedURL("https://example.com:99999/appcast.xml") == false)
        #expect(UpdateConfigurationPolicy.isValidFeedURL("https://example.com/appcast.xml\n") == false)
        #expect(UpdateConfigurationPolicy.isValidFeedURL(" https://example.com/appcast.xml") == false)
        #expect(UpdateConfigurationPolicy.isValidFeedURL("") == false)
        #expect(UpdateConfigurationPolicy.isValidFeedURL(nil) == false)
    }

    @Test("Accepts only non-zero 32-byte Base64 Ed25519 public keys")
    func eddsaPublicKeyValidation() {
        #expect(UpdateConfigurationPolicy.isValidEdDSAPublicKey(validKey) == true)
        #expect(UpdateConfigurationPolicy.isValidEdDSAPublicKey(Data(repeating: 0, count: 32).base64EncodedString()) == false)
        #expect(UpdateConfigurationPolicy.isValidEdDSAPublicKey("REPLACE_ME") == false)
        #expect(UpdateConfigurationPolicy.isValidEdDSAPublicKey(Data(repeating: 1, count: 16).base64EncodedString()) == false)
        #expect(UpdateConfigurationPolicy.isValidEdDSAPublicKey(Data(repeating: 1, count: 33).base64EncodedString()) == false)
        #expect(UpdateConfigurationPolicy.isValidEdDSAPublicKey(" \(validKey)") == false)
        #expect(UpdateConfigurationPolicy.isValidEdDSAPublicKey("") == false)
        #expect(UpdateConfigurationPolicy.isValidEdDSAPublicKey(nil) == false)
    }

    @Test("Enables updater only when feed URL and key are valid and not in benchmark mode")
    func enableGate() {
        #expect(UpdateConfigurationPolicy.shouldEnableUpdater(
            feedURL: UpdateConfigurationPolicy.defaultFeedURL,
            publicKey: validKey,
            isAutomatedBenchMode: false
        ) == true)

        #expect(UpdateConfigurationPolicy.shouldEnableUpdater(
            feedURL: UpdateConfigurationPolicy.defaultFeedURL,
            publicKey: validKey,
            isAutomatedBenchMode: true
        ) == false)

        #expect(UpdateConfigurationPolicy.shouldEnableUpdater(
            feedURL: UpdateConfigurationPolicy.defaultFeedURL,
            publicKey: nil,
            isAutomatedBenchMode: false
        ) == false)

        #expect(UpdateConfigurationPolicy.shouldEnableUpdater(
            feedURL: "http://example.com/appcast.xml",
            publicKey: validKey,
            isAutomatedBenchMode: false
        ) == false)
    }
}
