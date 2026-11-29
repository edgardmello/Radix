import Combine
import Foundation

/// Owns the clean-by-risk results. One scan groups candidates into categories;
/// selection is per item and every removal goes through the Trash.
@MainActor
final class CleanModel: ObservableObject {
    @Published private(set) var categories: [CleanCategoryResult] = []
    @Published private(set) var isScanning = false
    @Published private(set) var scannedAt: Date?
    @Published private(set) var examinedItemCount = 0
    @Published var selectedIDs: Set<URL> = []
    @Published var expandedCategory: CleanCategoryID?

    private var scanTask: Task<Void, Never>?

    deinit {
        scanTask?.cancel()
    }

    var totalCleanableSize: Int64 {
        categories.reduce(0) { $0 + $1.totalSize }
    }

    func size(for risk: CleanRisk) -> Int64 {
        categories.filter { $0.risk == risk }.reduce(0) { $0 + $1.totalSize }
    }

    func items(for risk: CleanRisk) -> [CleanCategoryResult] {
        categories.filter { $0.risk == risk && !$0.items.isEmpty }
    }

    var selectedItems: [CleanItem] {
        categories.flatMap(\.items).filter { selectedIDs.contains($0.url) }
    }

    var selectedSize: Int64 {
        selectedItems.reduce(0) { $0 + $1.allocatedSize }
    }

    /// Runs a full clean scan. Replaces any in-flight scan; keeps previous
    /// results visible meanwhile.
    func refresh() {
        scanTask?.cancel()
        isScanning = true
        scanTask = Task { [weak self] in
            let model = self
            let result = try? await CleanScanner.scan { count in
                Task { @MainActor in
                    model?.examinedItemCount = count
                }
            }
            guard let self, !Task.isCancelled else { return }
            if let result {
                self.categories = result
                self.scannedAt = Date()
                let live = Set(result.flatMap(\.items).map(\.url))
                self.selectedIDs.formIntersection(live)
            }
            self.isScanning = false
        }
    }

    func toggleSelection(_ url: URL) {
        if selectedIDs.contains(url) {
            selectedIDs.remove(url)
        } else {
            selectedIDs.insert(url)
        }
    }

    func selectAll(in category: CleanCategoryID) {
        guard let result = categories.first(where: { $0.id == category }) else { return }
        selectedIDs.formUnion(result.items.map(\.url))
    }

    func clearSelection(in category: CleanCategoryID) {
        guard let result = categories.first(where: { $0.id == category }) else { return }
        selectedIDs.subtract(result.items.map(\.url))
    }

    func clearSelection() {
        selectedIDs = []
    }

    /// Drops items that were successfully moved to the Trash, across every
    /// category (an old download can also be a duplicate download).
    func removeItems(_ urls: [URL]) {
        let removed = Set(urls)
        categories = categories.map { result in
            CleanCategoryResult(id: result.id, items: result.items.filter { !removed.contains($0.url) })
        }
        selectedIDs.subtract(removed)
    }
}