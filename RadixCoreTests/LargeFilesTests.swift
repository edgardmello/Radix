import Foundation
import Testing

@testable import RadixCore

@Suite
struct LargeFilesScannerTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("radix-large-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ bytes: Int, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(count: bytes).write(to: url)
    }

    @Test
    func findsFilesAboveThresholdSortedBySize() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(3_000_000, to: root.appendingPathComponent("big.bin"))
        try write(1_500_000, to: root.appendingPathComponent("medium.bin"))
        try write(10_000, to: root.appendingPathComponent("small.bin"))

        let entries = try await LargeFilesScanner.scan(roots: [root], minimumSize: 1_000_000)

        #expect(entries.map(\.name) == ["big.bin", "medium.bin"])
        #expect(entries[0].allocatedSize >= 3_000_000)
        #expect(entries[0].allocatedSize >= entries[1].allocatedSize)
    }

    @Test
    func traversesSubdirectoriesAndPackages() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(2_000_000, to: root.appendingPathComponent("nested/deep/image.img"))
        try write(2_000_000, to: root.appendingPathComponent("bundle.bundle/Contents/disk.img"))

        let entries = try await LargeFilesScanner.scan(roots: [root], minimumSize: 1_000_000)

        #expect(entries.count == 2)
        #expect(entries.contains { $0.url.lastPathComponent == "image.img" })
        #expect(entries.contains { $0.url.lastPathComponent == "disk.img" })
    }

    @Test
    func skipsHiddenFiles() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(2_000_000, to: root.appendingPathComponent(".hidden/huge.bin"))
        try write(2_000_000, to: root.appendingPathComponent("visible.bin"))

        let entries = try await LargeFilesScanner.scan(roots: [root], minimumSize: 1_000_000)

        #expect(entries.map(\.name) == ["visible.bin"])
    }

    @Test
    func doesNotFollowSymlinks() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("real.bin")
        try write(2_000_000, to: target)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("link.bin"),
            withDestinationURL: target
        )

        let entries = try await LargeFilesScanner.scan(roots: [root], minimumSize: 1_000_000)

        #expect(entries.map(\.name) == ["real.bin"])
    }

    @Test
    func deduplicatesOverlappingRoots() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(2_000_000, to: root.appendingPathComponent("only.bin"))

        let entries = try await LargeFilesScanner.scan(
            roots: [root, root],
            minimumSize: 1_000_000
        )

        #expect(entries.count == 1)
    }

    @Test
    func reportsProgress() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(2_000_000, to: root.appendingPathComponent("a.bin"))

        let counter = ProgressCounter()
        _ = try await LargeFilesScanner.scan(roots: [root], minimumSize: 1_000_000) { count in
            counter.record(count)
        }

        #expect(counter.lastValue > 0)
    }
}

private final class ProgressCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var lastValue: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func record(_ count: Int) {
        lock.lock()
        value = count
        lock.unlock()
    }
}