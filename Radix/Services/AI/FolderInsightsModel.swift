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
        case ready(FolderInsightsResult)
        case unavailable
        case failed(AIChatError)
    }

    /// A single grounded follow-up question, answered against the same payload.
    enum FollowUpPhase: Equatable {
        case idle
        case loading
        case ready(String)
        case failed(AIChatError)
    }

    static let systemPrompt = String(localized: "You are a disk-space safety advisor inside Sektora, a macOS storage analyzer. You receive factual metrics about one scanned folder AND, for each notable item, an authoritative safety verdict computed by the app: risk (safe / review / care), kind (build artifact / dependency / cache / model / personal), and age/size signals. Your job: explain WHAT occupies the space and WHY each item has its verdict, prioritize by reclaimable impact, and surface patterns (large media, caches, duplicates, old files). Help the user decide what is safe to remove and what removing it actually does (regenerable data vs personal files). Hard rules: NEVER override, soften, or contradict the app's risk verdict. \"safe\" means regenerable; \"review\"/\"care\" means personal or uncertain — say so plainly. Never invent files, numbers, or paths that are not in the data. If contents are summarized or inaccessible, say the picture is partial. Never recommend automatic deletion. Everything moves to the Trash (recoverable) and requires explicit user action. Respond in the language requested at the end of the data. Output ONLY strict JSON, no prose outside it: {\"summary\":\"<=120 words, Markdown allowed\",\"items\":[{\"id\":\"<exact id from the data>\",\"why\":\"<=40 words\",\"priority\":<1=highest impact>}]}. Every \"id\" must match an item id provided in the data.")

    private(set) var phase: Phase = .idle
    private(set) var followUpPhase: FollowUpPhase = .idle
    private(set) var folderPath = ""

    /// Provider brand name for the privacy banner (product names stay verbatim).
    var providerName: String { settingsStore.loadSettings().provider.displayName }
    var providerIsLocal: Bool { settingsStore.loadSettings().provider.isLocal }

    private let settingsStore: AISettingsPersisting
    private let completer: AIChatCompleting
    private var requestTask: Task<Void, Never>?
    private var followUpTask: Task<Void, Never>?
    private var generation = 0
    private var followUpGeneration = 0

    // Active context for follow-ups (not cached).
    private var activePayload: String?
    private var activeConfiguration: AIProviderConfiguration?
    private var activeLanguage = "en"

    // In-memory explanation cache: same facts + provider/model + locale.
    private var cachedSummary: FolderInsightsSummary?
    private var cachedConfigurationKey: String?
    private var cachedResult: FolderInsightsResult?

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

        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let configurationKey = "\(settings.provider.rawValue)|\(configuration.model)|\(configuration.baseURL.absoluteString)|\(language)"
        let userPrompt = summary.promptPayload + "\nRespond in language: \(language)"
        activePayload = userPrompt
        activeConfiguration = configuration
        activeLanguage = language

        // Cache hit: identical facts and provider/model/locale → no request.
        if cachedSummary == summary, cachedConfigurationKey == configurationKey, let cachedResult {
            phase = .ready(cachedResult)
            return
        }

        phase = .loading
        generation += 1
        let requestGeneration = generation
        let entries = summary.notableItems
        let completer = self.completer
        requestTask = Task { [weak self] in
            do {
                let text = try await completer.complete(
                    configuration: configuration,
                    system: Self.systemPrompt,
                    user: userPrompt
                )
                guard let self, self.generation == requestGeneration, !Task.isCancelled else { return }
                let result = FolderInsightsResponseParser.result(rawText: text, entries: entries)
                self.cachedSummary = summary
                self.cachedConfigurationKey = configurationKey
                self.cachedResult = result
                self.phase = .ready(result)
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

    /// Asks one grounded follow-up against the same payload and prior answer.
    /// No streaming; the answer is conversational prose (not the JSON contract).
    func ask(_ question: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              case .ready(let result) = phase,
              let payload = activePayload,
              let configuration = activeConfiguration else { return }

        followUpTask?.cancel()
        followUpGeneration += 1
        let requestGeneration = followUpGeneration
        followUpPhase = .loading
        let messages: [AIChatMessage] = [
            .system(Self.systemPrompt),
            .user(payload),
            .assistant(result.rawText),
            .user(trimmed + "\nRespond in language: \(activeLanguage). Answer in prose, not JSON."),
        ]
        let completer = self.completer
        followUpTask = Task { [weak self] in
            do {
                let text = try await completer.complete(configuration: configuration, messages: messages)
                guard let self, self.followUpGeneration == requestGeneration, !Task.isCancelled else { return }
                self.followUpPhase = .ready(text)
            } catch {
                guard let self, self.followUpGeneration == requestGeneration, !Task.isCancelled else { return }
                if let chatError = error as? AIChatError {
                    self.followUpPhase = .failed(chatError)
                } else {
                    self.followUpPhase = .failed(.transport(error.localizedDescription))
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
        followUpTask?.cancel()
        followUpTask = nil
        followUpGeneration += 1
        phase = .idle
        followUpPhase = .idle
        folderPath = ""
        activePayload = nil
        activeConfiguration = nil
        cachedSummary = nil
        cachedConfigurationKey = nil
        cachedResult = nil
    }
}
