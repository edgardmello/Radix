import Foundation

/// Reads model-storage locations from tool config files, beyond environment
/// variables. Currently LM Studio's `downloadsFolder` in `~/.lmstudio/settings.json`,
/// which users can point at any folder. Env overrides take precedence; this is
/// the fallback when no environment override applies.
nonisolated enum AIUsageConfigOverrides {
    /// Returns the config-derived models directory for a tool, or nil. Reads
    /// only under `home`, so temporary-home tests never touch the real machine.
    nonisolated static func modelsDirectory(toolID: String, home: URL) -> URL? {
        switch toolID {
        case "lmstudio":
            let settings = home.appendingPathComponent(".lmstudio/settings.json")
            guard let data = try? Data(contentsOf: settings) else { return nil }
            return lmStudioModelsDirectory(settings: data)
        default:
            return nil
        }
    }

    /// Parses LM Studio's `settings.json` `downloadsFolder` value, expanding a
    /// leading tilde. Returns nil for missing/empty/non-string values.
    nonisolated static func lmStudioModelsDirectory(settings data: Data) -> URL? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = object["downloadsFolder"] as? String
        else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
    }
}