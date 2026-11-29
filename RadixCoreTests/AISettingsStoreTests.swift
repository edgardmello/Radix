import Foundation
import Testing

@testable import RadixCore

/// In-memory stand-in for the Keychain so unit tests never touch the real one.
final class InMemoryAIKeychain: AIKeychainStoring {
    var items: [String: String] = [:]

    func readAPIKey(for provider: AIProvider) -> String {
        items[provider.rawValue] ?? ""
    }

    func saveAPIKey(_ key: String, for provider: AIProvider) {
        items[provider.rawValue] = key
    }

    func deleteAPIKey(for provider: AIProvider) {
        items.removeValue(forKey: provider.rawValue)
    }
}

@Suite
@MainActor
struct AISettingsStoreTests {
    private func makeStore() -> (UserDefaultsAISettingsStore, UserDefaults) {
        let defaults = UserDefaults(suiteName: "AISettingsStoreTests-\(UUID().uuidString)")!
        return (UserDefaultsAISettingsStore(defaults: defaults), defaults)
    }

    @Test
    func defaultsWhenEmpty() {
        let (store, _) = makeStore()
        let settings = store.loadSettings()
        #expect(settings == AISettings.defaults)
        #expect(settings.provider == .ollama)
        #expect(settings.model.isEmpty)
        #expect(settings.baseURL == nil)
    }

    @Test
    func roundTripsSettings() {
        let (store, _) = makeStore()
        let settings = AISettings(
            provider: .deepSeek,
            model: "deepseek-reasoner",
            baseURL: URL(string: "https://proxy.example.com/v1")!
        )
        store.saveSettings(settings)
        #expect(store.loadSettings() == settings)
    }

    @Test
    func corruptedProviderFallsBackToDefault() {
        let (store, defaults) = makeStore()
        defaults.set("not-a-provider", forKey: "aiProvider")
        defaults.set("some-model", forKey: "aiModel")
        let settings = store.loadSettings()
        #expect(settings.provider == AISettings.defaults.provider)
        #expect(settings.model == "some-model")
    }

    @Test
    func invalidBaseURLIsIgnored() {
        let (store, defaults) = makeStore()
        defaults.set("ht tp://bad url", forKey: "aiBaseURL")
        #expect(store.loadSettings().baseURL == nil)
    }

    @Test
    func resolvedConfigurationFillsProviderDefaults() {
        let settings = AISettings(provider: .zai, model: "", baseURL: nil)
        let config = settings.resolvedConfiguration(apiKey: "key-123")
        #expect(config.provider == .zai)
        #expect(config.model == AIProvider.zai.defaultModel)
        #expect(config.baseURL == AIProvider.zai.defaultBaseURL)
        #expect(config.apiKey == "key-123")
        #expect(config.isReady)
    }

    @Test
    func resolvedConfigurationKeepsOverrides() {
        let override = URL(string: "http://localhost:11434/v1")!
        let settings = AISettings(provider: .ollama, model: "qwen3:8b", baseURL: override)
        let config = settings.resolvedConfiguration(apiKey: "")
        #expect(config.model == "qwen3:8b")
        #expect(config.baseURL == override)
        #expect(config.isReady)
    }

    @Test
    func keychainKeysAreIndependentPerProvider() {
        let keychain = InMemoryAIKeychain()
        keychain.saveAPIKey("deepseek-key", for: .deepSeek)
        keychain.saveAPIKey("anthropic-key", for: .anthropic)
        #expect(keychain.readAPIKey(for: .deepSeek) == "deepseek-key")
        #expect(keychain.readAPIKey(for: .anthropic) == "anthropic-key")
        #expect(keychain.readAPIKey(for: .zai).isEmpty)

        keychain.saveAPIKey("rotated", for: .deepSeek)
        #expect(keychain.readAPIKey(for: .deepSeek) == "rotated")

        keychain.deleteAPIKey(for: .deepSeek)
        #expect(keychain.readAPIKey(for: .deepSeek).isEmpty)
        #expect(keychain.readAPIKey(for: .anthropic) == "anthropic-key")
    }

    @Test
    func storeReadsAndWritesKeysThroughKeychain() {
        let defaults = UserDefaults(suiteName: "AISettingsStoreTests-\(UUID().uuidString)")!
        let keychain = InMemoryAIKeychain()
        let store = UserDefaultsAISettingsStore(defaults: defaults, keychain: keychain)
        store.saveAPIKey("secret", for: .zai)
        #expect(store.loadAPIKey(for: .zai) == "secret")
        store.deleteAPIKey(for: .zai)
        #expect(store.loadAPIKey(for: .zai).isEmpty)
    }
}
