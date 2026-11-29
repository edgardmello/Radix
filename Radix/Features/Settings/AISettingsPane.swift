import SwiftUI

/// Configures the AI provider used by "Explain with AI". Settings persist in
/// UserDefaults; API keys persist per provider in the Keychain. Ollama runs
/// locally and needs no key.
struct AISettingsPane: View {
    @State private var settings = AISettings.defaults
    @State private var baseURLText = ""
    @State private var apiKeys: [AIProvider: String] = [:]
    @State private var isLoaded = false
    private let store = UserDefaultsAISettingsStore()

    var body: some View {
        Form {
            Section {
                Picker("Provider", selection: providerBinding) {
                    ForEach(AIProvider.allCases) { provider in
                        Text(verbatim: provider.displayName).tag(provider)
                    }
                }
                TextField(
                    "Model",
                    text: $settings.model,
                    prompt: Text(verbatim: modelPrompt)
                )
                TextField(
                    "Base URL",
                    text: $baseURLText,
                    prompt: Text(verbatim: settings.provider.defaultBaseURL.absoluteString)
                )
                if settings.provider.requiresAPIKey {
                    SecureField("API Key", text: apiKeyBinding)
                }
            } footer: {
                Text(settings.provider.isLocal
                     ? "Runs locally on this Mac. Folder metrics never leave your device."
                     : "Folder metrics are sent to the configured provider to generate the explanation.")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .task {
            settings = store.loadSettings()
            baseURLText = settings.baseURL?.absoluteString ?? ""
            var keys: [AIProvider: String] = [:]
            for provider in AIProvider.allCases {
                keys[provider] = store.loadAPIKey(for: provider)
            }
            apiKeys = keys
            isLoaded = true
        }
        .onChange(of: baseURLText) { _, text in
            settings.baseURL = text.isEmpty ? nil : URL(string: text)
        }
        .onChange(of: settings) { _, newValue in
            guard isLoaded else { return }
            store.saveSettings(newValue)
        }
        .onChange(of: apiKeys) { _, newValue in
            guard isLoaded else { return }
            for (provider, key) in newValue {
                store.saveAPIKey(key, for: provider)
            }
        }
    }

    private var modelPrompt: String {
        settings.provider.defaultModel.isEmpty
            ? String(localized: "Model name")
            : settings.provider.defaultModel
    }

    private var providerBinding: Binding<AIProvider> {
        Binding(
            get: { settings.provider },
            set: { newValue in
                settings.provider = newValue
                settings.model = ""
                settings.baseURL = nil
                baseURLText = ""
            }
        )
    }

    private var apiKeyBinding: Binding<String> {
        Binding(
            get: { apiKeys[settings.provider] ?? "" },
            set: { apiKeys[settings.provider] = $0 }
        )
    }
}
