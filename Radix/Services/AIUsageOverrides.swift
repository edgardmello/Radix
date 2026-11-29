import Foundation

/// Resolves user-configured model-storage overrides. GUI apps do not inherit
/// shell exports, so the live reader also consults `launchctl getenv`, which is
/// where users typically set OLLAMA_MODELS / HF_HOME for desktop tools.
nonisolated enum AIUsageOverrides {
    /// Environment keys that can relocate a tool's model storage.
    nonisolated static let overrideKeys = ["OLLAMA_MODELS", "HF_HOME"]

    /// Returns the override-aware models directory for a tool, or nil when no
    /// override applies (callers fall back to the catalog's default location).
    nonisolated static func modelsDirectory(
        toolID: String,
        home: URL,
        environment: [String: String]
    ) -> URL? {
        switch toolID {
        case "ollama":
            return directory(fromEnvironmentKey: "OLLAMA_MODELS", environment: environment)
        case "huggingface":
            // HF_HOME relocates the whole cache; downloaded models live in hub/.
            return directory(fromEnvironmentKey: "HF_HOME", environment: environment)?
                .appendingPathComponent("hub", isDirectory: true)
        default:
            return nil
        }
    }

    nonisolated static func directory(
        fromEnvironmentKey key: String,
        environment: [String: String]
    ) -> URL? {
        guard let raw = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else { return nil }
        let expanded = (raw as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
    }

    /// Process environment overlaid with `launchctl getenv` values so overrides
    /// set for GUI apps are honored. Safe to call off the main actor.
    nonisolated static func liveEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in overrideKeys {
            if let value = launchctlGetenv(key), !value.isEmpty {
                environment[key] = value
            }
        }
        return environment
    }

    nonisolated static func launchctlGetenv(_ key: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["getenv", key]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let value = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }
}