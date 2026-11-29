import Foundation

/// User-added model folders included in AI Usage beyond the curated catalog.
/// Covers portable tools (ComfyUI, text-generation-webui, …) whose install path
/// is chosen by the user. Persisted as standardized paths in UserDefaults.
nonisolated enum AIUsageCustomPaths {
    /// Deduplicates by case-insensitive standardized path and drops empty/root
    /// entries, preserving first-seen order.
    nonisolated static func normalized(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for url in urls {
            let standardized = url.standardizedFileURL
            let path = standardized.path
            guard !path.isEmpty, path != "/" else { continue }
            if seen.insert(path.lowercased()).inserted {
                result.append(standardized)
            }
        }
        return result
    }
}

/// Loads and saves the custom model folders. Shares the UserDefaults key with
/// the AI Usage scanner, so changes are picked up on the next refresh.
nonisolated final class UserDefaultsAIUsageCustomPathsStore {
    private let defaults: UserDefaults
    private let key = "aiUsageCustomModelPaths"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [URL] {
        let paths = defaults.stringArray(forKey: key) ?? []
        return AIUsageCustomPaths.normalized(paths.map { URL(fileURLWithPath: $0, isDirectory: true) })
    }

    func save(_ urls: [URL]) {
        defaults.set(AIUsageCustomPaths.normalized(urls).map(\.path), forKey: key)
    }
}