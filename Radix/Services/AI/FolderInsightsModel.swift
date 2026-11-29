import Foundation
import Observation

/// Drives the "Explain with AI" flow for one folder: builds the factual
/// summary, resolves the configured provider, and tracks the request through
/// a small state machine the sheet observes.
@MainActor
@Observable
final class FolderInsightsModel {
    enum Phase: Equatable {
        case idle
        case loading
        case ready(String)
        case unavailable
        case failed(AIChatError)
    }

    static let systemPrompt = String(localized: "You are a disk-space analyst inside a macOS storage analyzer. You receive factual metrics about one scanned folder: sizes, file counts, file types, and modification dates. Explain what occupies the space, highlight notable patterns (large media, caches, duplicates, old files), and suggest concrete cleanup opportunities. Never invent files or numbers that are not in the data. If contents are summarized or inaccessible, say the picture is partial. Never recommend automatic deletion. Respond in the language requested at the end of the data, using concise Markdown of at most 250 words.")

    private(set) var phase: Phase = .idle
    private(set) var folderPath = ""

    private let settingsStore: AISettingsPersisting
    private let completer: AIChatCompleting
    private var requestTask: Task<Void, Never>?
    private var generation = 0

    init(
        settingsStore: AISettingsPersisting = UserDefaultsAISettingsStore(),
        completer: AIChatCompleting = AIChatClient()
    ) {
        self.settingsStore = settingsStore
        self.completer = completer
    }

    /// Starts an explanation for `nodeID`, superseding any pending request.
    func explain(nodeID: String, in store: FileTreeStore) {
        cancel()
        guard let summary = FolderInsightsSummary.make(store: store, nodeID: nodeID) else {
            phase = .unavailable
            return
        }
        folderPath = summary.folderPath

        let settings = settingsStore.loadSettings()
        let key = settingsStore.loadAPIKey(for: settings.provider)
        let configuration = settings.resolvedConfiguration(apiKey: key)
        if let error = configuration.validationError {
            phase = .failed(error)
            return
        }

        phase = .loading
        generation += 1
        let requestGeneration = generation
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let userPrompt = summary.promptPayload + "\nRespond in language: \(language)"
        let completer = self.completer
        requestTask = Task { [weak self] in
            do {
                let text = try await completer.complete(
                    configuration: configuration,
                    system: Self.systemPrompt,
                    user: userPrompt
                )
                guard let self, self.generation == requestGeneration, !Task.isCancelled else { return }
                self.phase = .ready(text)
            } catch {
                guard let self, self.generation == requestGeneration, !Task.isCancelled else { return }
                if let chatError = error as? AIChatError {
                    self.phase = .failed(chatError)
                } else {
                    self.phase = .failed(.transport(error.localizedDescription))
                }
            }
        }
    }

    /// Aborts a pending request; late completions are ignored.
    func cancel() {
        requestTask?.cancel()
        requestTask = nil
        generation += 1
        if phase == .loading { phase = .idle }
    }

    func reset() {
        cancel()
        phase = .idle
        folderPath = ""
    }
}
