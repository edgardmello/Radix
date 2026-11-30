import SwiftUI
import UniformTypeIdentifiers

/// Configures the AI provider used by "Explain with AI". Settings persist in
/// UserDefaults; API keys persist per provider in the Keychain. Ollama runs
/// locally and needs no key.
struct AISettingsPane: View {
    @State private var settings = AISettings.defaults
    @State private var baseURLText = ""
    @State private var apiKeys: [AIProvider: String] = [:]
    @State private var isLoaded = false
    @State private var customPaths: [URL] = []
    @State private var choosingCustomFolder = false
    @State private var connectionState: ConnectionState = .idle
    @State private var ollamaModelList: [String] = []
    private let store = UserDefaultsAISettingsStore()
    private let customPathsStore = UserDefaultsAIUsageCustomPathsStore()

    private enum ConnectionState: Equatable {
        case idle, testing, success
        case failed(String)
    }

    var body: some View {
        Form {
            Section {
                Picker("Provider", selection: providerBinding) {
                    ForEach(AIProvider.allCases) { provider in
                        Text(verbatim: provider.displayName).tag(provider)
                    }
                }
                HStack(spacing: 6) {
                    TextField(
                        "Model",
                        text: $settings.model,
                        prompt: Text(verbatim: modelPrompt)
                    )
                    Menu {
                        ForEach(availableModels, id: \.self) { model in
                            Button(model) { settings.model = model }
                        }
                        if settings.provider == .ollama {
                            if !availableModels.isEmpty { Divider() }
                            Button("Refresh Models") { Task { await loadOllamaModels() } }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(availableModels.isEmpty && settings.provider != .ollama)
                    .help(Text("Model"))
                }
                TextField(
                    "Base URL",
                    text: $baseURLText,
                    prompt: Text(verbatim: settings.provider.defaultBaseURL.absoluteString)
                )
                if settings.provider.requiresAPIKey {
                    SecureField("API Key", text: apiKeyBinding)
                }
                HStack(spacing: 8) {
                    Button("Test Connection") { Task { await testConnection() } }
                        .disabled(connectionState == .testing)
                    switch connectionState {
                    case .idle:
                        EmptyView()
                    case .testing:
                        ProgressView().controlSize(.small)
                    case .success:
                        Label("Connected", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    case .failed(let message):
                        Label(message, systemImage: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    }
                }
            } footer: {
                Text(settings.provider.isLocal
                     ? "Runs locally on this Mac. Folder metrics never leave your device."
                     : "Folder metrics are sent to the configured provider to generate the explanation.")
            }

            Section {
                if customPaths.isEmpty {
                    Text("No custom folders.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(customPaths, id: \.path) { url in
                        LabeledContent {
                            Button("Remove", role: .destructive) { removeCustomPath(url) }
                        } label: {
                            Text(verbatim: url.path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(url.path)
                        }
                    }
                }
                Button("Add Folder…") { choosingCustomFolder = true }
            } header: {
                Text("Custom Model Folders")
            } footer: {
                Text("Add model folders to include in AI Usage.")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .fileImporter(isPresented: $choosingCustomFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let folder) = result else { return }
            addCustomPath(folder)
        }
        .task {
            customPaths = customPathsStore.load()
            settings = store.loadSettings()
            baseURLText = settings.baseURL?.absoluteString ?? ""
            var keys: [AIProvider: String] = [:]
            for provider in AIProvider.allCases {
                keys[provider] = store.loadAPIKey(for: provider)
            }
            apiKeys = keys
            isLoaded = true
            if settings.provider == .ollama { await loadOllamaModels() }
        }
        .onChange(of: settings.provider) { _, newValue in
            connectionState = .idle
            ollamaModelList = []
            if newValue == .ollama { Task { await loadOllamaModels() } }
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

    private func addCustomPath(_ url: URL) {
        customPaths = AIUsageCustomPaths.normalized(customPaths + [url])
        customPathsStore.save(customPaths)
    }

    private func removeCustomPath(_ url: URL) {
        customPaths.removeAll { $0.standardizedFileURL.path == url.standardizedFileURL.path }
        customPathsStore.save(customPaths)
    }

    private var availableModels: [String] {
        settings.provider == .ollama ? ollamaModelList : settings.provider.suggestedModels
    }

    private func testConnection() async {
        connectionState = .testing
        let provider = settings.provider
        let trimmed = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = trimmed.isEmpty ? provider.defaultModel : trimmed
        let baseURL = settings.baseURL ?? provider.defaultBaseURL
        let configuration = AIProviderConfiguration(
            provider: provider,
            model: model,
            baseURL: baseURL,
            apiKey: apiKeys[provider] ?? ""
        )
        do {
            if provider == .ollama {
                _ = try await AIChatClient.ollamaModels(baseURL: baseURL)
            } else {
                _ = try await AIChatClient().complete(
                    configuration: configuration,
                    system: "Reply with the single word OK.",
                    user: "ping"
                )
            }
            connectionState = .success
        } catch let error as AIChatError {
            connectionState = .failed(error.errorDescription ?? String(localized: "The AI request failed."))
        } catch {
            connectionState = .failed(error.localizedDescription)
        }
    }

    private func loadOllamaModels() async {
        let baseURL = settings.baseURL ?? AIProvider.ollama.defaultBaseURL
        ollamaModelList = (try? await AIChatClient.ollamaModels(baseURL: baseURL)) ?? []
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
