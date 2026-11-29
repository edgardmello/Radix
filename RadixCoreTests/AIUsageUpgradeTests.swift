import Foundation
import Testing

@testable import RadixCore

@Suite
struct AIUsageUpgradeTests {
    // MARK: - MCP classification

    @Test
    func detectsMCPServersByName() {
        #expect(AIUsageScanner.isMCPProcess(name: "ha-mcp", path: ""))
        #expect(AIUsageScanner.isMCPProcess(name: "ghidra-mcp", path: ""))
        #expect(AIUsageScanner.isMCPProcess(name: "ha_mcp.stdio_settings_sidecar", path: ""))
        #expect(AIUsageScanner.isMCPProcess(name: "mcp-for-blender", path: ""))
        #expect(AIUsageScanner.isMCPProcess(name: "node", path: "/opt/mcp-server-github/dist/index.js"))
        #expect(!AIUsageScanner.isMCPProcess(name: "ollama", path: "/usr/local/bin/ollama"))
        #expect(!AIUsageScanner.isMCPProcess(name: "ChatGPT", path: "/Applications/ChatGPT.app/ChatGPT"))
    }

    @Test
    func classifiesMCPProcessesSeparatelyFromTools() {
        let processes = [
            SystemProcessInfo(pid: 900_001, name: "ollama", executablePath: "/usr/local/bin/ollama"),
            SystemProcessInfo(pid: 900_002, name: "ha-mcp", executablePath: "/Users/test/.local/bin/ha-mcp"),
            SystemProcessInfo(pid: 900_003, name: "Finder", executablePath: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder")
        ]

        let result = AIUsageScanner.matchAndClassify(processes)

        #expect(result.tools["ollama"]?.count == 1)
        #expect(result.mcp.map(\.name) == ["ha-mcp"])
        #expect(result.mcp.allSatisfy { $0.kind == .mcp })
        #expect(result.tools.values.flatMap { $0 }.allSatisfy { $0.kind == .tool })
    }

    // MARK: - Snapshot aggregates

    @Test
    func aggregatesMemoryCPUPortsAndCategories() {
        let definition = AIToolCatalog.tools[0]
        let toolProcess = AIRunningProcess(
            pid: 1, name: "tool", toolID: definition.id, listeningPorts: [11_434, 8080],
            residentBytes: 500, cpuTimeNanos: 10, cpuPercent: 2.5
        )
        let mcpProcess = AIRunningProcess(
            pid: 2, name: "mcp", toolID: "mcp", listeningPorts: [8080],
            residentBytes: 300, cpuTimeNanos: 5, cpuPercent: 1.5, kind: .mcp
        )
        let usage = AIToolUsage(
            definition: definition,
            locations: [
                AIUsageLocation(toolID: definition.id, url: URL(fileURLWithPath: "/tmp/models"), category: .models, allocatedSize: 1_000, fileCount: 2),
                AIUsageLocation(toolID: definition.id, url: URL(fileURLWithPath: "/tmp/cache"), category: .caches, allocatedSize: 200, fileCount: 5)
            ],
            processes: [toolProcess]
        )
        let snapshot = AIUsageSnapshot(tools: [usage], scannedAt: Date(), mcpProcesses: [mcpProcess])

        #expect(snapshot.totalResidentBytes == 800)
        #expect(snapshot.totalCPUPercent == 4.0)
        #expect(snapshot.aiListeningPortCount == 2) // 8080 shared, counted once
        #expect(snapshot.runningProcesses.count == 2)
        #expect(snapshot.totalSize(ofCategory: .models) == 1_000)
        #expect(snapshot.totalSize(ofCategory: .caches) == 200)
        #expect(snapshot.totalSize(ofCategory: .appData) == 0)
    }

    @Test
    func mergePreservesDiskDataAndAttachesCPU() {
        let definition = AIToolCatalog.tools[0]
        let location = AIUsageLocation(
            toolID: definition.id, url: URL(fileURLWithPath: "/tmp/data"),
            category: .appData, allocatedSize: 42, fileCount: 1
        )
        let model = AIModelEntry(name: "gemma:e2b", allocatedSize: 99, modifiedAt: nil)
        let original = AIUsageSnapshot(
            tools: [AIToolUsage(definition: definition, locations: [location], processes: [], models: [model])],
            scannedAt: Date()
        )
        let fresh = AIRunningProcess(
            pid: 7, name: "runner", toolID: definition.id, listeningPorts: [],
            residentBytes: 123, cpuTimeNanos: 50
        )
        let mcp = AIRunningProcess(pid: 8, name: "ha-mcp", toolID: "mcp", listeningPorts: [], kind: .mcp)

        let merged = AIUsageModel.merging(
            tools: [definition.id: [fresh]],
            mcp: [mcp],
            cpuPercents: [7: 12.5],
            into: original
        )

        #expect(merged.tools[0].locations == [location])
        #expect(merged.tools[0].models == [model])
        #expect(merged.tools[0].processes.first?.cpuPercent == 12.5)
        #expect(merged.tools[0].processes.first?.residentBytes == 123)
        #expect(merged.mcpProcesses.map(\.name) == ["ha-mcp"])
        #expect(merged.scannedAt == original.scannedAt)
    }

    // MARK: - Ollama models

    @Test
    func readsOllamaManifestsWithBlobSizes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("radix-ollama-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifests = root.appendingPathComponent("manifests/registry.ollama.ai/library/gemma", isDirectory: true)
        try FileManager.default.createDirectory(at: manifests, withIntermediateDirectories: true)
        let blobs = root.appendingPathComponent("blobs", isDirectory: true)
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)

        try Data(count: 4_000).write(to: blobs.appendingPathComponent("sha256-config"))
        try Data(count: 6_000).write(to: blobs.appendingPathComponent("sha256-weights"))
        let manifest: [String: Any] = [
            "config": ["digest": "sha256:config"],
            "layers": [
                ["digest": "sha256:weights"],
                ["digest": "sha256:weights"] // duplicate blob counts once per model
            ]
        ]
        try JSONSerialization.data(withJSONObject: manifest)
            .write(to: manifests.appendingPathComponent("e2b"))

        let models = OllamaModelScanner.models(modelsDirectory: root)

        #expect(models.count == 1)
        #expect(models[0].name == "gemma:e2b")
        #expect(models[0].allocatedSize == 10_000)
    }

    @Test
    func keepsNamespaceForNonLibraryModels() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("radix-ollama-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifests = root.appendingPathComponent("manifests/registry.ollama.ai/myorg/mymodel", isDirectory: true)
        try FileManager.default.createDirectory(at: manifests, withIntermediateDirectories: true)
        let blobs = root.appendingPathComponent("blobs", isDirectory: true)
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        try Data(count: 1_000).write(to: blobs.appendingPathComponent("sha256-a"))
        try JSONSerialization.data(withJSONObject: ["layers": [["digest": "sha256:a"]]])
            .write(to: manifests.appendingPathComponent("latest"))

        let models = OllamaModelScanner.models(modelsDirectory: root)

        #expect(models.map(\.name) == ["myorg/mymodel:latest"])
    }

    @Test
    func missingModelsDirectoryReturnsEmpty() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("radix-ollama-missing-\(UUID().uuidString)", isDirectory: true)
        #expect(OllamaModelScanner.models(modelsDirectory: missing).isEmpty)
    }
}