import Combine
import Foundation

/// Owns the AI usage snapshot. Full scans measure disk usage off the main
/// actor; live updates only re-check running processes, memory, CPU share and
/// listening ports, which is cheap enough to repeat while the tool is visible.
@MainActor
final class AIUsageModel: ObservableObject {
    @Published private(set) var snapshot: AIUsageSnapshot?
    @Published private(set) var isScanning = false
    @Published private(set) var isRefreshingProcesses = false
    @Published private(set) var systemListeningCount: Int?
    @Published private(set) var gpuUsage: Double?

    let liveUpdateInterval: Duration
    private var scanTask: Task<Void, Never>?
    private var liveUpdateTask: Task<Void, Never>?
    /// Previous cumulative CPU time per pid, for percent-of-one-core deltas.
    private var cpuSamples: [Int32: (nanos: UInt64, date: Date)] = [:]

    init(liveUpdateInterval: Duration = .seconds(10)) {
        self.liveUpdateInterval = liveUpdateInterval
    }

    deinit {
        scanTask?.cancel()
        liveUpdateTask?.cancel()
    }

    /// Measures AI tool storage and running state. Replaces any in-flight scan.
    func refresh() {
        scanTask?.cancel()
        isScanning = true
        scanTask = Task { [weak self] in
            let result = try? await AIUsageScanner.scan()
            let extras = await Self.sampleSystemExtras()
            guard let self, !Task.isCancelled else { return }
            if let result {
                self.snapshot = result
                self.cpuSamples = Self.samples(from: result.runningProcesses)
            }
            self.systemListeningCount = extras.listening
            self.gpuUsage = extras.gpu
            self.isScanning = false
        }
    }

    /// Re-checks running processes and ports without re-measuring disk usage.
    func refreshRunningState() async {
        guard snapshot != nil, !isRefreshingProcesses else { return }
        isRefreshingProcesses = true
        defer { isRefreshingProcesses = false }
        let previousSamples = cpuSamples
        let update = await Task.detached(priority: .utility) {
            let classified = AIUsageScanner.matchAndClassify(SystemProcessList.allProcesses())
            let now = Date()
            var percents: [Int32: Double] = [:]
            var samples: [Int32: (nanos: UInt64, date: Date)] = [:]
            for process in classified.tools.values.flatMap({ $0 }) + classified.mcp {
                samples[process.pid] = (process.cpuTimeNanos, now)
                if let previous = previousSamples[process.pid] {
                    let wallNanos = now.timeIntervalSince(previous.date) * 1_000_000_000
                    if wallNanos > 0, process.cpuTimeNanos >= previous.nanos {
                        percents[process.pid] =
                            Double(process.cpuTimeNanos - previous.nanos) / wallNanos * 100
                    }
                }
            }
            let extras = await Self.sampleSystemExtras()
            return (classified, percents, samples, extras)
        }.value
        guard !Task.isCancelled, let current = snapshot else { return }
        snapshot = Self.merging(
            tools: update.0.tools,
            mcp: update.0.mcp,
            cpuPercents: update.1,
            into: current
        )
        cpuSamples = update.2
        systemListeningCount = update.3.listening
        gpuUsage = update.3.gpu
    }

    func startLiveUpdates() {
        guard liveUpdateTask == nil else { return }
        liveUpdateTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: self?.liveUpdateInterval ?? .seconds(10))
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                await self.refreshRunningState()
            }
        }
    }

    func stopLiveUpdates() {
        liveUpdateTask?.cancel()
        liveUpdateTask = nil
    }

    /// Updates process lists in place and adds tools that are running but have
    /// no measured storage yet. Disk measurements are preserved.
    nonisolated static func mergingProcesses(
        _ matches: [String: [AIRunningProcess]],
        into snapshot: AIUsageSnapshot
    ) -> AIUsageSnapshot {
        merging(tools: matches, mcp: [], cpuPercents: [:], into: snapshot)
    }

    /// Like `mergingProcesses`, but also carries MCP servers and per-process
    /// CPU percentages computed from cumulative-time deltas.
    nonisolated static func merging(
        tools: [String: [AIRunningProcess]],
        mcp: [AIRunningProcess],
        cpuPercents: [Int32: Double],
        into snapshot: AIUsageSnapshot
    ) -> AIUsageSnapshot {
        func withCPU(_ process: AIRunningProcess) -> AIRunningProcess {
            AIRunningProcess(
                pid: process.pid,
                name: process.name,
                toolID: process.toolID,
                listeningPorts: process.listeningPorts,
                residentBytes: process.residentBytes,
                cpuTimeNanos: process.cpuTimeNanos,
                cpuPercent: cpuPercents[process.pid],
                kind: process.kind
            )
        }
        var merged = snapshot.tools.map { usage in
            AIToolUsage(
                definition: usage.definition,
                locations: usage.locations,
                processes: (tools[usage.definition.id] ?? []).map(withCPU),
                models: usage.models
            )
        }
        let knownIDs = Set(merged.map(\.id))
        for (toolID, processes) in tools where !knownIDs.contains(toolID) {
            guard let definition = AIToolCatalog.tool(id: toolID) else { continue }
            merged.append(
                AIToolUsage(definition: definition, locations: [], processes: processes.map(withCPU))
            )
        }
        merged.sort { $0.totalAllocatedSize > $1.totalAllocatedSize }
        return AIUsageSnapshot(
            tools: merged,
            scannedAt: snapshot.scannedAt,
            mcpProcesses: mcp.map(withCPU)
        )
    }

    private nonisolated static func sampleSystemExtras() async -> (listening: Int?, gpu: Double?) {
        await Task.detached(priority: .utility) {
            (SystemProcessList.systemListeningTCPCount(), SystemMonitorSampler.sampleGPUUsage())
        }.value
    }

    private nonisolated static func samples(
        from processes: [AIRunningProcess]
    ) -> [Int32: (nanos: UInt64, date: Date)] {
        let now = Date()
        var samples: [Int32: (nanos: UInt64, date: Date)] = [:]
        for process in processes {
            samples[process.pid] = (process.cpuTimeNanos, now)
        }
        return samples
    }
}