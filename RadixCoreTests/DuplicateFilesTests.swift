import Foundation
import Testing

@testable import RadixCore

@Suite
struct DuplicateFilesTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("radix-dupfiles-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ byte: UInt8, count: Int, to url: URL, daysAgo: Double, now: Date) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(repeating: byte, count: count).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-daysAgo * 24 * 60 * 60)],
            ofItemAtPath: url.path
        )
    }

    private let minSize: Int64 = 8_192

    @Test
    func keepsNewestAcrossRootsAndConfirmsByContent() throws {
        let a = try makeRoot(), b = try makeRoot()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let now = Date()
        try write(0x41, count: 16_384, to: a.appendingPathComponent("old.bin"), daysAgo: 3, now: now)
        try write(0x41, count: 16_384, to: b.appendingPathComponent("new.bin"), daysAgo: 1, now: now)
        // Same size, different content: SHA-256 must not call it a duplicate.
        try write(0x42, count: 16_384, to: a.appendingPathComponent("different.bin"), daysAgo: 2, now: now)

        let items = try CleanScanner.extendedDuplicateItems(in: [a, b], minSize: minSize, tick: {})
        #expect(items.map(\.name) == ["old.bin"])
        #expect(items.allSatisfy { $0.category == .duplicateFiles })
    }

    @Test
    func ignoresFilesBelowTheSizeFloor() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        try write(0x41, count: 4_096, to: root.appendingPathComponent("a.bin"), daysAgo: 3, now: now)
        try write(0x41, count: 4_096, to: root.appendingPathComponent("b.bin"), daysAgo: 1, now: now)

        let items = try CleanScanner.extendedDuplicateItems(in: [root], minSize: minSize, tick: {})
        #expect(items.isEmpty)
    }

    @Test
    func prunesBuildAndDependencyDirectories() throws {
        let a = try makeRoot(), b = try makeRoot()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let now = Date()
        // Identical large files inside node_modules are never hashed or offered.
        try write(0x41, count: 16_384, to: a.appendingPathComponent("proj/node_modules/x.bin"), daysAgo: 3, now: now)
        try write(0x41, count: 16_384, to: b.appendingPathComponent("proj/node_modules/y.bin"), daysAgo: 1, now: now)
        // A normal duplicate pair is surfaced (older copy offered).
        try write(0x42, count: 16_384, to: a.appendingPathComponent("data/keep-old.bin"), daysAgo: 3, now: now)
        try write(0x42, count: 16_384, to: b.appendingPathComponent("data/keep-new.bin"), daysAgo: 1, now: now)

        let items = try CleanScanner.extendedDuplicateItems(in: [a, b], minSize: minSize, tick: {})
        #expect(items.map(\.name) == ["keep-old.bin"])
    }

    @Test
    func excludesFilesAlreadyOfferedElsewhere() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let older = root.appendingPathComponent("older.bin")
        try write(0x41, count: 16_384, to: older, daysAgo: 3, now: now)
        try write(0x41, count: 16_384, to: root.appendingPathComponent("newer.bin"), daysAgo: 1, now: now)

        let items = try CleanScanner.extendedDuplicateItems(
            in: [root], minSize: minSize, excluding: [older.standardizedFileURL], tick: {}
        )
        #expect(items.isEmpty)
    }

    @Test
    func scanAlwaysIncludesDuplicateFilesCategoryAsReview() async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("radix-dupfiles-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }

        let results = try await CleanScanner.scan(home: home).categories
        let dups = results.first { $0.id == .duplicateFiles }
        #expect(dups != nil)
        #expect(dups?.risk == .review)
        #expect(dups?.items.isEmpty == true)
        #expect(CleanCategoryID.duplicateFiles.isBuildCategory == false)
    }
}
