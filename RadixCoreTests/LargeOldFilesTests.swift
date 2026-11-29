import Foundation
import Testing

@testable import RadixCore

@Suite
struct LargeOldFilesTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("radix-largeold-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ bytes: Int, to url: URL, daysAgo: Double, now: Date) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(repeating: 0x41, count: bytes).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-daysAgo * 24 * 60 * 60)],
            ofItemAtPath: url.path
        )
    }

    // Small injectable thresholds so tests never need 100 MB files.
    private let minSize: Int64 = 8_192
    private let maxAge: TimeInterval = 10 * 24 * 60 * 60

    @Test
    func requiresBothSizeAndAge() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        try write(16_384, to: root.appendingPathComponent("big-old.bin"), daysAgo: 20, now: now)
        try write(4_096, to: root.appendingPathComponent("small-old.bin"), daysAgo: 20, now: now)
        try write(16_384, to: root.appendingPathComponent("big-new.bin"), daysAgo: 2, now: now)

        let items = try CleanScanner.largeOldItems(
            in: [root], now: now, minSize: minSize, maxAge: maxAge, tick: {}
        )
        #expect(items.map(\.name) == ["big-old.bin"])
        #expect(items.allSatisfy { $0.category == .largeOldFiles })
    }

    @Test
    func prunesBuildAndDependencyDirectories() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        // A normal large old file is surfaced.
        try write(16_384, to: root.appendingPathComponent("data/keep.bin"), daysAgo: 20, now: now)
        // Regenerable trees are pruned even when their files are large and old.
        try write(16_384, to: root.appendingPathComponent("proj/node_modules/dep.bin"), daysAgo: 20, now: now)
        try write(16_384, to: root.appendingPathComponent("crate/target/rust.bin"), daysAgo: 20, now: now)
        try write(16_384, to: root.appendingPathComponent("cmake/cmake-build-debug/obj.bin"), daysAgo: 20, now: now)

        let items = try CleanScanner.largeOldItems(
            in: [root], now: now, minSize: minSize, maxAge: maxAge, tick: {}
        )
        #expect(items.map(\.name) == ["keep.bin"])
    }

    @Test
    func excludesFilesAlreadyOfferedElsewhere() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let offered = root.appendingPathComponent("offered.bin")
        try write(16_384, to: offered, daysAgo: 20, now: now)
        try write(16_384, to: root.appendingPathComponent("fresh.bin"), daysAgo: 20, now: now)

        let items = try CleanScanner.largeOldItems(
            in: [root], now: now, minSize: minSize, maxAge: maxAge,
            excluding: [offered.standardizedFileURL], tick: {}
        )
        #expect(items.map(\.name) == ["fresh.bin"])
    }

    @Test
    func deduplicatesOverlappingRoots() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        try write(16_384, to: root.appendingPathComponent("nested/only.bin"), daysAgo: 20, now: now)

        let items = try CleanScanner.largeOldItems(
            in: [root, root.appendingPathComponent("nested")], now: now,
            minSize: minSize, maxAge: maxAge, tick: {}
        )
        #expect(items.map(\.name) == ["only.bin"])
    }

    @Test
    func artifactDirectoryNameMatchesRulesRegardlessOfMarkers() {
        #expect(BuildArtifactScanner.isArtifactDirectoryName("node_modules"))
        #expect(BuildArtifactScanner.isArtifactDirectoryName("target"))
        #expect(BuildArtifactScanner.isArtifactDirectoryName("cmake-build-release"))
        #expect(!BuildArtifactScanner.isArtifactDirectoryName("documents"))
    }

    @Test
    func scanAlwaysIncludesLargeOldCategoryAsReview() async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("radix-largeold-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }

        let results = try await CleanScanner.scan(home: home).categories
        let largeOld = results.first { $0.id == .largeOldFiles }
        #expect(largeOld != nil)
        #expect(largeOld?.risk == .review)
        #expect(largeOld?.items.isEmpty == true)
        #expect(CleanCategoryID.largeOldFiles.isBuildCategory == false)
    }
}
