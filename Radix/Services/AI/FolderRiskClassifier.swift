import Foundation

/// What a folder entry fundamentally is, for grounding AI explanations.
/// The app computes this deterministically; the AI only explains it.
nonisolated enum FolderInsightKind: String, CaseIterable, Sendable {
    case buildArtifact   // regenerable build output
    case dependency      // installed deps / environment
    case cache           // regenerable cache / logs / temp
    case model           // AI model weights (re-downloadable, costly)
    case personal        // user data — cannot be recreated by the app
    case unknown
}

/// Deterministic safety classification for one scanned folder entry.
///
/// The verdict here is authoritative: the AI explanation must never override
/// it. Build output and caches are regenerable (`safe`); dependencies and
/// model weights are reinstallable but costly (`review`); everything else is
/// personal data the app cannot recreate (`care`). Build/dependency names are
/// only trusted when a project marker validates them, mirroring
/// `BuildArtifactScanner`, so a personal folder named `build` is not mislabeled.
nonisolated enum FolderRiskClassifier {
    /// Directory names that are universally regenerable regardless of markers.
    nonisolated static let cacheDirectoryNames: Set<String> = [
        "cache", "caches", "gpucache", "code cache", "cacheddata",
        ".cache", ".parcel-cache", ".turbo", "tmp", "temp", "logs",
    ]

    nonisolated struct Verdict: Equatable, Sendable {
        let kind: FolderInsightKind
        let risk: CleanRisk
        /// Short technical label (e.g. "Rust/Maven target", "Cache").
        let detail: String?
    }

    /// Classifies an entry. `parentMarkers` are the project marker file names
    /// present alongside the entry (computed from the in-memory scan tree, so
    /// this never touches the disk). `ageDays` is the whole-day age, if known.
    nonisolated static func classify(
        name: String,
        isDirectory: Bool,
        fileExtension: String,
        parentMarkers: Set<String>,
        ageDays: Int?
    ) -> Verdict {
        let lowered = name.lowercased()

        if isDirectory, let rule = BuildArtifactScanner.rule(forName: name, markers: parentMarkers) {
            return Verdict(
                kind: rule.kind == .output ? .buildArtifact : .dependency,
                risk: rule.kind == .output ? .safe : .review,
                detail: rule.label
            )
        }

        if isDirectory, cacheDirectoryNames.contains(lowered) {
            return Verdict(kind: .cache, risk: .safe, detail: "Cache")
        }

        if fileExtension.lowercased() == "gguf" {
            return Verdict(kind: .model, risk: .review, detail: "AI model weights")
        }

        // Unrecognized directories and all files are personal data: the app
        // cannot recreate them, so they deserve the highest caution.
        return Verdict(kind: .personal, risk: .care, detail: nil)
    }
}
