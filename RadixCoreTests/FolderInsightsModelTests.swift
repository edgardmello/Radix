import Foundation
import Testing

@testable import RadixCore

/// Chat completer whose responses are resolved manually by the test, so
/// state-machine transitions can be observed deterministically.
nonisolated final class ManualChatCompleter: AIChatCompleting, @unchecked Sendable {
    struct Call {
        let configuration: AIProviderConfiguration
        let messages: [AIChatMessage]
        var system: String { messages.first { $0.role == .system }?.content ?? "" }
        var user: String { messages.first { $0.role == .user }?.content ?? "" }
    }

    private(set) var calls: [Call] = []
    private var continuations: [CheckedContinuation<String, Error>] = []

    func complete(configuration: AIProviderConfiguration, messages: [AIChatMessage]) async throws -> String {
        calls.append(Call(configuration: configuration, messages: messages))
        return try await withCheckedThrowingContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func resolve(_ index: Int, with result: Result<String, Error>) {
        continuations[index].resume(with: result)
    }
}

@Suite
@MainActor
struct FolderInsightsModelTests {
    // Fixture: /data (docs/ (guide.pdf 4000), readme.txt 100)
    private func makeStore() -> FileTreeStore {
        let guide = makeTestFileNode(id: "/data/docs/guide.pdf", name: "guide.pdf", size: 4000)
        let docs = makeTestDirectoryNode(id: "/data/docs", name: "docs", children: [guide])
        let readme = makeTestFileNode(id: "/data/readme.txt", name: "readme.txt", size: 100)
        let root = makeTestDirectoryNode(id: "/data", name: "data", children: [docs, readme])
        return FileTreeStore(root: root, childrenByID: [
            root.id: [docs, readme],
            docs.id: [guide],
        ])
    }

    private func makeModel(
        provider: AIProvider = .ollama,
        model: String = "llama3.2",
        apiKey: String = "",
        completer: ManualChatCompleter
    ) -> FolderInsightsModel {
        let defaults = UserDefaults(suiteName: "FolderInsightsModelTests-\(UUID().uuidString)")!
        let settingsStore = UserDefaultsAISettingsStore(defaults: defaults, keychain: InMemoryAIKeychain())
        settingsStore.saveSettings(AISettings(provider: provider, model: model, baseURL: nil))
        if !apiKey.isEmpty {
            settingsStore.saveAPIKey(apiKey, for: provider)
        }
        return FolderInsightsModel(settingsStore: settingsStore, completer: completer)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<2000 {
            if condition() { return }
            await Task.yield()
        }
    }

    private func settle() async {
        for _ in 0..<100 { await Task.yield() }
    }

    private func readyResult(_ model: FolderInsightsModel) -> FolderInsightsResult? {
        if case .ready(let result) = model.phase { return result }
        return nil
    }

    @Test
    func structuredJSONMergesIntoCards() async {
        let completer = ManualChatCompleter()
        let model = makeModel(completer: completer)
        model.explain(nodeID: "/data", in: makeStore())
        await waitUntil { completer.calls.count == 1 }
        let json = #"{"summary":"Docs dominate.","items":[{"id":"/data/docs","why":"Project folder","priority":1},{"id":"/data/readme.txt","why":"Personal text","priority":2}]}"#
        completer.resolve(0, with: .success(json))
        await waitUntil { model.phase != .loading }

        let result = readyResult(model)
        #expect(result?.usedFallback == false)
        #expect(result?.summary == "Docs dominate.")
        #expect(result?.cards.first?.entry.id == "/data/docs")
        #expect(result?.cards.first?.why == "Project folder")
    }

    @Test
    func identicalFactsHitTheCacheWithoutASecondRequest() async {
        let completer = ManualChatCompleter()
        let model = makeModel(completer: completer)
        model.explain(nodeID: "/data", in: makeStore())
        await waitUntil { completer.calls.count == 1 }
        completer.resolve(0, with: .success("Insight body"))
        await waitUntil { model.phase != .loading }

        model.explain(nodeID: "/data", in: makeStore())   // same facts + provider + locale
        #expect(completer.calls.count == 1)
        #expect(readyResult(model)?.summary == "Insight body")
    }

    @Test
    func followUpSendsThePriorAnswerAsAnAssistantTurn() async {
        let completer = ManualChatCompleter()
        let model = makeModel(completer: completer)
        model.explain(nodeID: "/data", in: makeStore())
        await waitUntil { completer.calls.count == 1 }
        completer.resolve(0, with: .success("Insight body"))
        await waitUntil { model.phase != .loading }

        model.ask("Posso remover a pasta docs?")
        #expect(model.followUpPhase == .loading)
        await waitUntil { completer.calls.count == 2 }
        let followUp = completer.calls[1]
        #expect(followUp.messages.contains { $0.role == .assistant && $0.content == "Insight body" })
        #expect(followUp.messages.last?.content.contains("Posso remover a pasta docs?") == true)

        completer.resolve(1, with: .success("Não — é pessoal."))
        await waitUntil { model.followUpPhase != .loading }
        #expect(model.followUpPhase == .ready("Não — é pessoal."))
    }

    @Test
    func explainLoadsThenShowsCompletion() async {
        let completer = ManualChatCompleter()
        let model = makeModel(completer: completer)
        model.explain(nodeID: "/data", in: makeStore())
        #expect(model.phase == .loading)
        #expect(model.folderPath == "/data")

        await waitUntil { completer.calls.count == 1 }
        completer.resolve(0, with: .success("Insight body"))
        await waitUntil { model.phase != .loading }

        let result = readyResult(model)
        #expect(result?.summary == "Insight body")
        #expect(result?.usedFallback == true)
        #expect(result?.cards.count == 3)   // notable items, app-authoritative
        let call = completer.calls[0]
        #expect(call.configuration.model == "llama3.2")
        #expect(call.user.contains("Folder: /data"))
        #expect(!call.system.isEmpty)
    }

    @Test
    func unavailableForFilesAndUnknownNodes() {
        let completer = ManualChatCompleter()
        let model = makeModel(completer: completer)
        model.explain(nodeID: "/data/readme.txt", in: makeStore())
        #expect(model.phase == .unavailable)
        model.explain(nodeID: "/missing", in: makeStore())
        #expect(model.phase == .unavailable)
        #expect(completer.calls.isEmpty)
    }

    @Test
    func missingModelFailsWithoutRequest() {
        let completer = ManualChatCompleter()
        let model = makeModel(model: "", completer: completer)
        model.explain(nodeID: "/data", in: makeStore())
        #expect(model.phase == .failed(.missingModel))
        #expect(completer.calls.isEmpty)
    }

    @Test
    func missingAPIKeyFailsWithoutRequest() {
        let completer = ManualChatCompleter()
        let model = makeModel(provider: .deepSeek, model: "deepseek-chat", completer: completer)
        model.explain(nodeID: "/data", in: makeStore())
        #expect(model.phase == .failed(.missingAPIKey))
        #expect(completer.calls.isEmpty)
    }

    @Test
    func providerErrorSurfaces() async {
        let completer = ManualChatCompleter()
        let model = makeModel(completer: completer)
        model.explain(nodeID: "/data", in: makeStore())
        await waitUntil { completer.calls.count == 1 }
        completer.resolve(0, with: .failure(AIChatError.rateLimited))
        await waitUntil { model.phase != .loading }
        #expect(model.phase == .failed(.rateLimited))
    }

    @Test
    func unexpectedErrorMapsToTransport() async {
        let completer = ManualChatCompleter()
        let model = makeModel(completer: completer)
        model.explain(nodeID: "/data", in: makeStore())
        await waitUntil { completer.calls.count == 1 }
        completer.resolve(0, with: .failure(URLError(.cannotConnectToHost)))
        await waitUntil { model.phase != .loading }
        guard case .failed(.transport(let detail)) = model.phase else {
            Issue.record("Expected transport failure, got \(model.phase)")
            return
        }
        #expect(!detail.isEmpty)
    }

    @Test
    func cancelRestoresIdleAndIgnoresLateCompletion() async {
        let completer = ManualChatCompleter()
        let model = makeModel(completer: completer)
        model.explain(nodeID: "/data", in: makeStore())
        await waitUntil { completer.calls.count == 1 }
        model.cancel()
        #expect(model.phase == .idle)

        completer.resolve(0, with: .success("late answer"))
        await settle()
        #expect(model.phase == .idle)
    }

    @Test
    func newExplainSupersedesPendingRequest() async {
        let completer = ManualChatCompleter()
        let model = makeModel(completer: completer)
        model.explain(nodeID: "/data", in: makeStore())
        await waitUntil { completer.calls.count == 1 }
        model.explain(nodeID: "/data/docs", in: makeStore())
        await waitUntil { completer.calls.count == 2 }
        #expect(model.folderPath == "/data/docs")

        completer.resolve(0, with: .success("stale answer"))
        await settle()
        #expect(model.phase == .loading)

        completer.resolve(1, with: .success("fresh answer"))
        await waitUntil { model.phase != .loading }
        #expect(readyResult(model)?.summary == "fresh answer")
    }

    @Test
    func resetClearsState() async {
        let completer = ManualChatCompleter()
        let model = makeModel(completer: completer)
        model.explain(nodeID: "/data", in: makeStore())
        await waitUntil { completer.calls.count == 1 }
        completer.resolve(0, with: .success("answer"))
        await waitUntil { model.phase != .loading }
        model.reset()
        #expect(model.phase == .idle)
        #expect(model.followUpPhase == .idle)
        #expect(model.folderPath.isEmpty)
    }
}
