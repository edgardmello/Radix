import Foundation
import Testing

@testable import RadixCore

/// Chat completer whose responses are resolved manually by the test, so
/// state-machine transitions can be observed deterministically.
nonisolated final class ManualChatCompleter: AIChatCompleting, @unchecked Sendable {
    struct Call {
        let configuration: AIProviderConfiguration
        let system: String
        let user: String
    }

    private(set) var calls: [Call] = []
    private var continuations: [CheckedContinuation<String, Error>] = []

    func complete(configuration: AIProviderConfiguration, system: String, user: String) async throws -> String {
        calls.append(Call(configuration: configuration, system: system, user: user))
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

        #expect(model.phase == .ready("Insight body"))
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
        #expect(model.phase == .ready("fresh answer"))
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
        #expect(model.folderPath.isEmpty)
    }
}
