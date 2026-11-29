import Foundation

/// User-selected AI provider settings. API keys are never stored here —
/// they live in the Keychain, keyed per provider.
nonisolated struct AISettings: Equatable, Sendable {
    var provider: AIProvider
    var model: String
    /// Custom endpoint; nil means the provider's default base URL.
    var baseURL: URL?

    static let defaults = AISettings(provider: .ollama, model: "", baseURL: nil)

    func resolvedConfiguration(apiKey: String) -> AIProviderConfiguration {
        AIProviderConfiguration(
            provider: provider,
            model: model.isEmpty ? provider.defaultModel : model,
            baseURL: baseURL ?? provider.defaultBaseURL,
            apiKey: apiKey
        )
    }
}

protocol AISettingsPersisting: AnyObject {
    func loadSettings() -> AISettings
    func saveSettings(_ settings: AISettings)
    func loadAPIKey(for provider: AIProvider) -> String
    func saveAPIKey(_ key: String, for provider: AIProvider)
    func deleteAPIKey(for provider: AIProvider)
}

final class UserDefaultsAISettingsStore: AISettingsPersisting {
    private enum Key {
        static let provider = "aiProvider"
        static let model = "aiModel"
        static let baseURL = "aiBaseURL"
    }

    private let defaults: UserDefaults
    private let keychain: AIKeychainStoring

    init(defaults: UserDefaults = .standard, keychain: AIKeychainStoring = SystemAIKeychain()) {
        self.defaults = defaults
        self.keychain = keychain
    }

    func loadSettings() -> AISettings {
        let provider = defaults.string(forKey: Key.provider)
            .flatMap(AIProvider.init(rawValue:)) ?? AISettings.defaults.provider
        let model = defaults.string(forKey: Key.model) ?? ""
        let baseURL = defaults.string(forKey: Key.baseURL)
            .flatMap(URL.init(string:))
            .flatMap { url -> URL? in
                guard let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https",
                      url.host != nil else { return nil }
                return url
            }
        return AISettings(provider: provider, model: model, baseURL: baseURL)
    }

    func saveSettings(_ settings: AISettings) {
        defaults.set(settings.provider.rawValue, forKey: Key.provider)
        defaults.set(settings.model, forKey: Key.model)
        if let baseURL = settings.baseURL {
            defaults.set(baseURL.absoluteString, forKey: Key.baseURL)
        } else {
            defaults.removeObject(forKey: Key.baseURL)
        }
    }

    func loadAPIKey(for provider: AIProvider) -> String {
        keychain.readAPIKey(for: provider)
    }

    func saveAPIKey(_ key: String, for provider: AIProvider) {
        keychain.saveAPIKey(key, for: provider)
    }

    func deleteAPIKey(for provider: AIProvider) {
        keychain.deleteAPIKey(for: provider)
    }
}
