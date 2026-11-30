import Foundation
import Testing

@testable import RadixCore

@Suite
struct FolderInsightsResponseTests {
    private func entry(_ id: String, name: String, bytes: Int64, risk: CleanRisk = .care) -> FolderInsightsSummary.Entry {
        FolderInsightsSummary.Entry(
            id: id, name: name, path: id, bytes: bytes, isDirectory: false,
            descendantFileCount: 1, lastModified: nil,
            kind: .personal, risk: risk, detail: nil, ageDays: nil
        )
    }

    @Test
    func validJSONMergesWhyAndPriorityByID() {
        let entries = [entry("/a", name: "a", bytes: 100), entry("/b", name: "b", bytes: 200)]
        let raw = #"{"summary":"Two files.","items":[{"id":"/b","why":"Large video.","priority":1},{"id":"/a","why":"Old doc.","priority":2}]}"#
        let result = FolderInsightsResponseParser.result(rawText: raw, entries: entries)
        #expect(!result.usedFallback)
        #expect(result.summary == "Two files.")
        #expect(result.cards.map(\.entry.id) == ["/b", "/a"]) // priority order
        #expect(result.cards.first?.why == "Large video.")
        #expect(result.cards.first?.priority == 1)
    }

    @Test
    func jsonInsideCodeFenceIsParsed() {
        let entries = [entry("/a", name: "a", bytes: 100)]
        let raw = "Here you go:\n```json\n{\"summary\":\"S\",\"items\":[{\"id\":\"/a\",\"why\":\"W\",\"priority\":1}]}\n```"
        let result = FolderInsightsResponseParser.result(rawText: raw, entries: entries)
        #expect(!result.usedFallback)
        #expect(result.cards.first?.why == "W")
    }

    @Test
    func invalidJSONFallsBackToRawTextWithBareCards() {
        let entries = [entry("/a", name: "a", bytes: 100)]
        let raw = "Just a plain markdown explanation with no JSON."
        let result = FolderInsightsResponseParser.result(rawText: raw, entries: entries)
        #expect(result.usedFallback)
        #expect(result.summary == raw)
        #expect(result.cards.count == 1)
        #expect(result.cards.first?.why == nil)
        #expect(result.cards.first?.entry.risk == .care)
    }

    @Test
    func unmatchedIDsAreIgnored() {
        let entries = [entry("/a", name: "a", bytes: 100)]
        let raw = #"{"summary":"S","items":[{"id":"/ghost","why":"X","priority":1}]}"#
        let result = FolderInsightsResponseParser.result(rawText: raw, entries: entries)
        #expect(!result.usedFallback)
        #expect(result.cards.first?.why == nil)
    }

    @Test
    func missingSummaryUsesRawText() {
        let entries = [entry("/a", name: "a", bytes: 100)]
        let raw = #"{"items":[{"id":"/a","why":"W","priority":1}]}"#
        let result = FolderInsightsResponseParser.result(rawText: raw, entries: entries)
        #expect(!result.usedFallback)
        #expect(result.summary == raw)
    }

    @Test
    func validJSONWithoutItemsStillShowsCards() {
        let entries = [entry("/a", name: "a", bytes: 100), entry("/b", name: "b", bytes: 50)]
        let raw = #"{"summary":"Only a summary."}"#
        let result = FolderInsightsResponseParser.result(rawText: raw, entries: entries)
        #expect(!result.usedFallback)
        #expect(result.cards.count == 2)
        #expect(result.cards.allSatisfy { $0.why == nil })
    }

    @Test
    func malformedJSONFallsBack() {
        let entries = [entry("/a", name: "a", bytes: 100)]
        let raw = #"{"summary":"S","items":[{"id":"/a","why":"W","priority":}"# // broken
        let result = FolderInsightsResponseParser.result(rawText: raw, entries: entries)
        #expect(result.usedFallback)
        #expect(result.summary == raw)
    }
}
