import Foundation
import Testing

@testable import RadixCore

@Suite("AI Usage cleanup policy")
struct AIUsageCleanupTests {
    private func location(_ category: AIUsageCategory, size: Int64) -> AIUsageLocation {
        AIUsageLocation(
            toolID: "ollama",
            url: URL(filePath: "/Users/t/.ollama/\(category.rawValue)-\(size)"),
            category: category,
            allocatedSize: size,
            fileCount: 1
        )
    }

    private func snapshot() -> AIUsageSnapshot {
        let definition = AIToolCatalog.tool(id: "ollama")!
        let usage = AIToolUsage(
            definition: definition,
            locations: [location(.caches, size: 100), location(.models, size: 200), location(.appData, size: 300)],
            processes: []
        )
        return AIUsageSnapshot(tools: [usage], scannedAt: Date())
    }

    @Test
    func testOnlyCachesAndModelsAreCleanable() {
        #expect(AIUsageCleanup.isCleanable(.caches))
        #expect(AIUsageCleanup.isCleanable(.models))
        #expect(!AIUsageCleanup.isCleanable(.appData))
    }

    @Test
    func testModelsBlockWhileRunningButCachesDoNot() {
        #expect(AIUsageCleanup.blocksWhileRunning(.models))
        #expect(!AIUsageCleanup.blocksWhileRunning(.caches))
        #expect(!AIUsageCleanup.blocksWhileRunning(.appData))
    }

    @Test
    func testCanTrashRespectsCategoryAndRunningState() {
        let caches = location(.caches, size: 100)
        let models = location(.models, size: 200)
        let appData = location(.appData, size: 300)
        // Caches are regenerable: allowed even while the tool runs.
        #expect(AIUsageCleanup.canTrash(caches, toolRunning: true))
        #expect(AIUsageCleanup.canTrash(caches, toolRunning: false))
        // Models are blocked while running, allowed once stopped.
        #expect(!AIUsageCleanup.canTrash(models, toolRunning: true))
        #expect(AIUsageCleanup.canTrash(models, toolRunning: false))
        // Application data is never cleanable.
        #expect(!AIUsageCleanup.canTrash(appData, toolRunning: false))
    }

    @Test
    func testReclaimableSizeExcludesAppData() {
        let snap = snapshot()
        #expect(AIUsageCleanup.reclaimableSize(of: snap) == 300)
        #expect(AIUsageCleanup.reclaimableLocations(of: snap).count == 2)
        #expect(AIUsageCleanup.reclaimableSize(of: AIUsageSnapshot(tools: [], scannedAt: Date())) == 0)
    }
}
