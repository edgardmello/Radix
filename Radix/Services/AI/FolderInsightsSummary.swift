import Foundation

/// A compact, read-only digest of a scanned folder used as the factual payload
/// for AI folder explanations. Built entirely from the in-memory scan tree —
/// it never touches the disk and never includes file contents.
nonisolated struct FolderInsightsSummary: Equatable, Sendable {
    nonisolated struct Entry: Equatable, Sendable {
        /// Stable identifier the AI must echo back (standardized path).
        let id: String
        let name: String
        let path: String
        let bytes: Int64
        let isDirectory: Bool
        let descendantFileCount: Int
        let lastModified: Date?
        let kind: FolderInsightKind
        let risk: CleanRisk
        let detail: String?
        let ageDays: Int?
    }

    nonisolated struct ExtensionStat: Equatable, Sendable {
        let fileExtension: String
        let fileCount: Int
        let bytes: Int64
    }

    let folderPath: String
    let totalBytes: Int64
    let fileCount: Int
    let largestSubfolders: [Entry]
    let largestFiles: [Entry]
    let extensionStats: [ExtensionStat]
    let oldestFileModification: Date?
    let newestFileModification: Date?
    let containsInaccessibleContent: Bool
    let containsSummarizedContent: Bool

    /// The notable entries the AI explains, in display order (folders first).
    nonisolated var notableItems: [Entry] { largestSubfolders + largestFiles }

    /// Walks the scanned subtree of `nodeID` and ranks its contents.
    /// Returns nil for unknown nodes, files, and synthetic storage.
    static func make(
        store: FileTreeStore,
        nodeID: String,
        maxSubfolders: Int = 10,
        maxFiles: Int = 10,
        maxExtensions: Int = 10
    ) -> FolderInsightsSummary? {
        guard let node = store.node(id: nodeID),
              node.isDirectory,
              !node.isSynthetic,
              !node.isSymbolicLink else { return nil }

        var subfolders: [Entry] = []
        var files: [Entry] = []
        var extensions: [String: (fileCount: Int, bytes: Int64)] = [:]
        var oldest: Date?
        var newest: Date?
        var inaccessible = node.isAccessible == false
        var summarized = false
        var markersByParent: [String: Set<String>] = [:]

        func markers(for parentID: String) -> Set<String> {
            if let cached = markersByParent[parentID] { return cached }
            let set = Set(store.children(of: parentID).map(\.name)
                .filter { BuildArtifactScanner.markerFiles.contains($0) })
            markersByParent[parentID] = set
            return set
        }

        func ageDays(_ date: Date?) -> Int? {
            guard let date else { return nil }
            return max(0, Int(Date().timeIntervalSince(date) / 86_400))
        }

        var stack = [node.id]
        while let parentID = stack.popLast() {
            for child in store.children(of: parentID) {
                if child.isSymbolicLink || child.isSynthetic { continue }
                if !child.isAccessible { inaccessible = true }

                let age = ageDays(child.lastModified)
                let verdict = FolderRiskClassifier.classify(
                    name: child.name,
                    isDirectory: child.isDirectory,
                    fileExtension: (child.name as NSString).pathExtension,
                    parentMarkers: markers(for: parentID),
                    ageDays: age
                )
                let entry = Entry(
                    id: child.url.standardizedFileURL.path,
                    name: child.name,
                    path: child.url.path,
                    bytes: child.allocatedSize,
                    isDirectory: child.isDirectory,
                    descendantFileCount: child.descendantFileCount,
                    lastModified: child.lastModified,
                    kind: verdict.kind,
                    risk: verdict.risk,
                    detail: verdict.detail,
                    ageDays: age
                )
                if child.isDirectory {
                    insertBounded(entry, into: &subfolders, limit: maxSubfolders)
                    if child.isAutoSummarized {
                        summarized = true
                    } else {
                        stack.append(child.id)
                    }
                } else {
                    insertBounded(entry, into: &files, limit: maxFiles)
                    let ext = (child.name as NSString).pathExtension.lowercased()
                    var stat = extensions[ext] ?? (0, 0)
                    stat.fileCount += 1
                    stat.bytes = ScanIntegerMath.saturatingAdd(stat.bytes, child.allocatedSize)
                    extensions[ext] = stat
                    if let modified = child.lastModified {
                        if oldest == nil || modified < oldest! { oldest = modified }
                        if newest == nil || modified > newest! { newest = modified }
                    }
                }
            }
        }

        let extensionStats = extensions
            .map { ExtensionStat(fileExtension: $0.key, fileCount: $0.value.fileCount, bytes: $0.value.bytes) }
            .sorted { ($0.bytes, $1.fileExtension) > ($1.bytes, $0.fileExtension) }
            .prefix(max(0, maxExtensions))

        return FolderInsightsSummary(
            folderPath: node.url.path,
            totalBytes: node.allocatedSize,
            fileCount: node.descendantFileCount,
            largestSubfolders: subfolders,
            largestFiles: files,
            extensionStats: Array(extensionStats),
            oldestFileModification: oldest,
            newestFileModification: newest,
            containsInaccessibleContent: inaccessible,
            containsSummarizedContent: summarized
        )
    }

    /// Keeps a small descending-by-size list without retaining every candidate.
    private static func insertBounded(_ entry: Entry, into array: inout [Entry], limit: Int) {
        guard limit > 0 else { return }
        if array.count >= limit {
            guard let last = array.last,
                  (entry.bytes, entry.name) > (last.bytes, last.name) else { return }
            array.removeLast()
        }
        let position = array.firstIndex { (entry.bytes, entry.name) > ($0.bytes, $0.name) } ?? array.count
        array.insert(entry, at: position)
    }

    private static func iso(_ date: Date?) -> String {
        guard let date else { return "unknown" }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    /// Deterministic, locale-independent facts for the AI prompt. Raw byte
    /// counts and ISO dates avoid formatter ambiguity across providers.
    var promptPayload: String {
        var lines: [String] = [
            "Folder: \(folderPath)",
            "Total allocated bytes: \(totalBytes)",
            "Total files: \(fileCount)",
            "Largest subfolders:",
        ]
        if largestSubfolders.isEmpty {
            lines.append("- (none)")
        }
        for entry in largestSubfolders {
            lines.append("- \(entry.name) | \(entry.bytes) bytes | \(entry.descendantFileCount) files | \(entry.path)")
        }
        lines.append("Largest files:")
        if largestFiles.isEmpty {
            lines.append("- (none)")
        }
        for entry in largestFiles {
            lines.append("- \(entry.name) | \(entry.bytes) bytes | modified \(Self.iso(entry.lastModified)) | \(entry.path)")
        }
        lines.append("File types:")
        if extensionStats.isEmpty {
            lines.append("- (none)")
        }
        for stat in extensionStats {
            let label = stat.fileExtension.isEmpty ? "(no extension)" : stat.fileExtension
            lines.append("- \(label) | \(stat.fileCount) files | \(stat.bytes) bytes")
        }
        lines.append("Oldest file modification: \(Self.iso(oldestFileModification))")
        lines.append("Newest file modification: \(Self.iso(newestFileModification))")
        lines.append("Contains inaccessible content: \(containsInaccessibleContent ? "yes" : "no")")
        lines.append("Contains summarized subtrees (contents not individually indexed): \(containsSummarizedContent ? "yes" : "no")")
        let items = notableItems
        if !items.isEmpty {
            lines.append("Items (authoritative app safety verdicts; reference each by id):")
            for item in items {
                var parts = [
                    "id=\(item.id)",
                    "risk=\(item.risk.rawValue)",
                    "kind=\(item.kind.rawValue)",
                    "bytes=\(item.bytes)",
                ]
                if let age = item.ageDays { parts.append("ageDays=\(age)") }
                if let detail = item.detail { parts.append("detail=\(detail)") }
                parts.append(item.isDirectory ? "directory" : "file")
                lines.append("- " + parts.joined(separator: " | "))
            }
        }
        return lines.joined(separator: "\n")
    }
}
