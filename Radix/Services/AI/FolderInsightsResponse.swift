import Foundation

/// One authoritative folder entry enriched with the AI's explanation.
/// The risk/kind/size come from the app; `why`/`priority` come from the AI
/// and may be absent (fallback). The AI never changes the verdict.
nonisolated struct FolderInsightCard: Equatable, Identifiable, Sendable {
    let entry: FolderInsightsSummary.Entry
    let why: String?
    let priority: Int?

    nonisolated var id: String { entry.id }
}

/// Structured folder explanation: a Markdown summary plus per-item cards.
/// `usedFallback` is true when the model did not return parseable JSON, so
/// the UI renders `rawText` as Markdown and shows cards without rationale.
nonisolated struct FolderInsightsResult: Equatable, Sendable {
    let summary: String
    let cards: [FolderInsightCard]
    let rawText: String
    let usedFallback: Bool
}

/// Defensive parser for the model's strict-JSON contract. Small local models
/// often wrap JSON in prose or code fences, or omit fields; this never throws
/// and always produces a usable result backed by the app's authoritative items.
nonisolated enum FolderInsightsResponseParser {
    private struct AIItem: Decodable {
        let id: String
        let why: String?
        let priority: Int?
    }

    private struct AIResponse: Decodable {
        let summary: String?
        let items: [AIItem]?
    }

    /// Builds a result by merging the model output with the authoritative
    /// entries. On any parse failure, falls back to the raw text + bare cards.
    nonisolated static func result(
        rawText: String,
        entries: [FolderInsightsSummary.Entry]
    ) -> FolderInsightsResult {
        if let json = extractJSONObject(rawText),
           let parsed = try? JSONDecoder().decode(AIResponse.self, from: Data(json.utf8)) {
            var byID: [String: AIItem] = [:]
            for item in parsed.items ?? [] where byID[item.id] == nil {
                byID[item.id] = item
            }
            var cards = entries.map { entry in
                FolderInsightCard(entry: entry, why: byID[entry.id]?.why, priority: byID[entry.id]?.priority)
            }
            // Highest impact first (priority 1), unknown priority last, ties by size.
            cards.sort { lhs, rhs in
                let lp = lhs.priority ?? Int.max
                let rp = rhs.priority ?? Int.max
                if lp != rp { return lp < rp }
                return lhs.entry.bytes > rhs.entry.bytes
            }
            let summary = (parsed.summary?.isEmpty == false) ? parsed.summary! : rawText
            return FolderInsightsResult(summary: summary, cards: cards, rawText: rawText, usedFallback: false)
        }

        let cards = entries.map { FolderInsightCard(entry: $0, why: nil, priority: nil) }
        return FolderInsightsResult(summary: rawText, cards: cards, rawText: rawText, usedFallback: true)
    }

    /// Extracts the outermost JSON object, tolerating code fences and prose.
    nonisolated static func extractJSONObject(_ text: String) -> String? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end else { return nil }
        return String(text[start...end])
    }
}
