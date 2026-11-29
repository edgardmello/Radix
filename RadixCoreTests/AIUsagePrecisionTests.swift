import Foundation
import Testing

@testable import RadixCore

@Suite("AI Usage precision")
struct AIUsagePrecisionTests {
    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-precision-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func lmStudioEnumeratesGGUFFilesWithRelativeNames() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("publisher/repo", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let big = nested.appendingPathComponent("big.gguf")
        let small = root.appendingPathComponent("small.gguf")
        let ignored = root.appendingPathComponent("notes.txt")
        try Data(repeating: 0x41, count: 4096).write(to: big)
        try Data(repeating: 0x42, count: 1024).write(to: small)
        try Data("ignore".utf8).write(to: ignored)

        let entries = LMStudioModelScanner.models(modelsDirectory: root)
        #expect(entries.count == 2)
        #expect(entries.first?.name == "publisher/repo/big.gguf")
        #expect(entries.first?.allocatedSize ?? 0 >= 4096)
        #expect(entries.contains { $0.name == "small.gguf" })
        #expect(!entries.contains { $0.name.hasSuffix(".txt") })
    }

    @Test func overridesResolveOllamaAndHuggingFace() throws {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        let ollama = AIUsageOverrides.modelsDirectory(
            toolID: "ollama", home: home, environment: ["OLLAMA_MODELS": "/Volumes/ext/ollama"]
        )
        #expect(ollama?.path == "/Volumes/ext/ollama")

        let hf = AIUsageOverrides.modelsDirectory(
            toolID: "huggingface", home: home, environment: ["HF_HOME": "/Volumes/ext/hf"]
        )
        #expect(hf?.path == "/Volumes/ext/hf/hub")

        // Tilde is expanded; blank values and unknown tools yield no override.
        let tilde = AIUsageOverrides.modelsDirectory(
            toolID: "ollama", home: home, environment: ["OLLAMA_MODELS": "~/models"]
        )
        #expect(tilde?.path.hasSuffix("/models") == true)
        #expect(tilde?.path.hasPrefix("~") == false)
        #expect(AIUsageOverrides.modelsDirectory(toolID: "ollama", home: home, environment: ["OLLAMA_MODELS": "  "]) == nil)
        #expect(AIUsageOverrides.modelsDirectory(toolID: "ollama", home: home, environment: [:]) == nil)
        #expect(AIUsageOverrides.modelsDirectory(toolID: "cursor", home: home, environment: ["OLLAMA_MODELS": "/x"]) == nil)
    }

    @Test func modelScannerDispatchesByLayout() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(repeating: 0x43, count: 2048).write(to: root.appendingPathComponent("m.gguf"))
        let lm = AIModelScanner.models(layout: .lmstudioGGUF, modelsDirectory: root)
        #expect(lm.count == 1)
        // Ollama layout on a directory without manifests yields nothing.
        #expect(AIModelScanner.models(layout: .ollamaManifests, modelsDirectory: root).isEmpty)
    }

    @Test func scanHonorsOllamaModelsOverride() async throws {
        let home = try makeTempDir()
        let models = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: models)
        }
        // Build a minimal Ollama manifest + referenced blobs.
        let manifestDir = models.appendingPathComponent("manifests/registry.ollama.ai/library/testmodel", isDirectory: true)
        try FileManager.default.createDirectory(at: manifestDir, withIntermediateDirectories: true)
        let manifest = #"{"config":{"digest":"sha256:aaa"},"layers":[{"digest":"sha256:bbb"}]}"#
        try Data(manifest.utf8).write(to: manifestDir.appendingPathComponent("latest"))
        let blobs = models.appendingPathComponent("blobs", isDirectory: true)
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        try Data(repeating: 0x44, count: 1000).write(to: blobs.appendingPathComponent("sha256-aaa"))
        try Data(repeating: 0x45, count: 2000).write(to: blobs.appendingPathComponent("sha256-bbb"))

        let snapshot = try await AIUsageScanner.scan(
            home: home,
            processes: [],
            environment: ["OLLAMA_MODELS": models.path]
        )
        let ollama = try #require(snapshot.tools.first { $0.id == "ollama" })
        #expect(ollama.models.contains { $0.name == "testmodel:latest" && $0.allocatedSize == 3000 })
        // The measured models location points at the override, not ~/.ollama/models.
        #expect(ollama.locations.contains { $0.category == .models && $0.url.path == models.standardizedFileURL.path })
    }
}