import Foundation
import Testing

@testable import RadixCore

@Suite
struct FolderInsightsSummaryTests {
    // Fixture: /media
    //   projects/ (a.txt 100, b.txt 200)
    //   videos/ (clip.MP4 5000, raw/ (raw.mov 3000))
    //   notes.txt 50
    private func makeMediaStore() -> FileTreeStore {
        let a = makeTestFileNode(
            id: "/media/projects/a.txt", name: "a.txt", size: 100,
            lastModified: Date(timeIntervalSince1970: 1_546_300_800) // 2019-01-01
        )
        let b = makeTestFileNode(id: "/media/projects/b.txt", name: "b.txt", size: 200)
        let projects = makeTestDirectoryNode(
            id: "/media/projects", name: "projects", children: [a, b]
        )
        let clip = makeTestFileNode(
            id: "/media/videos/clip.MP4", name: "clip.MP4", size: 5000,
            lastModified: Date(timeIntervalSince1970: 1_704_067_200) // 2024-01-01
        )
        let rawFile = makeTestFileNode(id: "/media/videos/raw/raw.mov", name: "raw.mov", size: 3000)
        let raw = makeTestDirectoryNode(id: "/media/videos/raw", name: "raw", children: [rawFile])
        let videos = makeTestDirectoryNode(id: "/media/videos", name: "videos", children: [clip, raw])
        let notes = makeTestFileNode(id: "/media/notes.txt", name: "notes.txt", size: 50)
        let root = makeTestDirectoryNode(id: "/media", name: "media", children: [projects, videos, notes])
        return FileTreeStore(root: root, childrenByID: [
            root.id: [projects, videos, notes],
            projects.id: [a, b],
            videos.id: [clip, raw],
            raw.id: [rawFile],
        ])
    }

    @Test
    func unknownOrFileNodeReturnsNil() {
        let store = makeMediaStore()
        #expect(FolderInsightsSummary.make(store: store, nodeID: "/missing") == nil)
        #expect(FolderInsightsSummary.make(store: store, nodeID: "/media/notes.txt") == nil)
    }

    @Test
    func totalsComeFromSelectedNode() throws {
        let summary = try #require(FolderInsightsSummary.make(store: makeMediaStore(), nodeID: "/media"))
        #expect(summary.folderPath == "/media")
        #expect(summary.totalBytes == 8350)
        #expect(summary.fileCount == 5)
    }

    @Test
    func ranksSubfoldersBySizeDescendingWithLimit() throws {
        let summary = try #require(
            FolderInsightsSummary.make(store: makeMediaStore(), nodeID: "/media", maxSubfolders: 2)
        )
        #expect(summary.largestSubfolders.map(\.name) == ["videos", "raw"])
        #expect(summary.largestSubfolders.map(\.bytes) == [8000, 3000])
        #expect(summary.largestSubfolders.allSatisfy { $0.isDirectory })
    }

    @Test
    func ranksFilesBySizeDescendingWithLimit() throws {
        let summary = try #require(
            FolderInsightsSummary.make(store: makeMediaStore(), nodeID: "/media", maxFiles: 2)
        )
        #expect(summary.largestFiles.map(\.name) == ["clip.MP4", "raw.mov"])
        #expect(summary.largestFiles.map(\.bytes) == [5000, 3000])
        #expect(summary.largestFiles.allSatisfy { !$0.isDirectory })
    }

    @Test
    func aggregatesExtensionsAcrossNestedFiles() throws {
        let summary = try #require(FolderInsightsSummary.make(store: makeMediaStore(), nodeID: "/media"))
        #expect(summary.extensionStats.map(\.fileExtension) == ["mp4", "mov", "txt"])
        #expect(summary.extensionStats.map(\.bytes) == [5000, 3000, 350])
        #expect(summary.extensionStats.map(\.fileCount) == [1, 1, 3])
    }

    @Test
    func skipsSymlinksAndSyntheticNodes() throws {
        let link = makeTestFileNode(id: "/media/link", name: "link", size: 999_999, isSymbolicLink: true)
        let synthetic = makeTestFileNode(id: "/media/sys", name: "sys", size: 999_999, isSynthetic: true)
        let real = makeTestFileNode(id: "/media/real.bin", name: "real.bin", size: 10)
        let root = makeTestDirectoryNode(id: "/media", name: "media", children: [link, synthetic, real])
        let store = FileTreeStore(root: root, childrenByID: [root.id: [link, synthetic, real]])
        let summary = try #require(FolderInsightsSummary.make(store: store, nodeID: "/media"))
        #expect(summary.largestFiles.map(\.name) == ["real.bin"])
        #expect(summary.extensionStats.map(\.fileExtension) == ["bin"])
    }

    @Test
    func summarizedDirectoriesAreLeavesAndFlagged() throws {
        let cache = makeTestSummarizedDirectoryNode(
            id: "/media/cache", name: "cache", size: 7000, descendantFileCount: 100
        )
        let file = makeTestFileNode(id: "/media/f.txt", name: "f.txt", size: 1)
        let root = makeTestDirectoryNode(id: "/media", name: "media", children: [cache, file])
        let store = FileTreeStore(root: root, childrenByID: [root.id: [cache, file]])
        let summary = try #require(FolderInsightsSummary.make(store: store, nodeID: "/media"))
        #expect(summary.containsSummarizedContent)
        #expect(summary.largestSubfolders.map(\.name) == ["cache"])
        #expect(summary.largestSubfolders.first?.bytes == 7000)
        #expect(summary.extensionStats.map(\.fileExtension) == ["txt"])
    }

    @Test
    func inaccessibleContentIsFlagged() throws {
        let blocked = makeTestFileNode(id: "/media/blocked", name: "blocked", size: 5, isAccessible: false)
        let root = makeTestDirectoryNode(id: "/media", name: "media", children: [blocked], isAccessible: false)
        let store = FileTreeStore(root: root, childrenByID: [root.id: [blocked]])
        let summary = try #require(FolderInsightsSummary.make(store: store, nodeID: "/media"))
        #expect(summary.containsInaccessibleContent)
    }

    @Test
    func tracksOldestAndNewestFileDates() throws {
        let summary = try #require(FolderInsightsSummary.make(store: makeMediaStore(), nodeID: "/media"))
        #expect(summary.oldestFileModification == Date(timeIntervalSince1970: 1_546_300_800))
        #expect(summary.newestFileModification == Date(timeIntervalSince1970: 1_704_067_200))
    }

    @Test
    func promptPayloadContainsKeyFacts() throws {
        let summary = try #require(FolderInsightsSummary.make(store: makeMediaStore(), nodeID: "/media"))
        let payload = summary.promptPayload
        #expect(payload.contains("/media"))
        #expect(payload.contains("8350"))
        #expect(payload.contains("clip.MP4"))
        #expect(payload.contains("videos"))
        #expect(payload.contains("mp4"))
        #expect(payload.contains("2019-01-01"))
        #expect(payload.contains("2024-01-01"))
    }
}
