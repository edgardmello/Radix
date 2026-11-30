import Foundation
import Testing

@testable import RadixCore

@Suite
struct FolderRiskClassifierTests {
    @Test
    func buildOutputWithMarkerIsSafe() {
        let verdict = FolderRiskClassifier.classify(
            name: "target", isDirectory: true, fileExtension: "",
            parentMarkers: ["Cargo.toml"], ageDays: 10
        )
        #expect(verdict.kind == .buildArtifact)
        #expect(verdict.risk == .safe)
        #expect(verdict.detail == "Rust/Maven target")
    }

    @Test
    func ambiguousBuildNameWithoutMarkerIsPersonalCare() {
        // A personal folder named "build" with no project marker must NOT be
        // labeled safe regenerable output.
        let verdict = FolderRiskClassifier.classify(
            name: "build", isDirectory: true, fileExtension: "",
            parentMarkers: [], ageDays: 400
        )
        #expect(verdict.kind == .personal)
        #expect(verdict.risk == .care)
    }

    @Test
    func dependencyWithMarkerIsReview() {
        let verdict = FolderRiskClassifier.classify(
            name: "node_modules", isDirectory: true, fileExtension: "",
            parentMarkers: ["package.json"], ageDays: 5
        )
        #expect(verdict.kind == .dependency)
        #expect(verdict.risk == .review)
    }

    @Test
    func cacheDirectoryIsSafeWithoutMarkers() {
        for name in ["Caches", "GPUCache", ".cache", "logs"] {
            let verdict = FolderRiskClassifier.classify(
                name: name, isDirectory: true, fileExtension: "",
                parentMarkers: [], ageDays: 1
            )
            #expect(verdict.kind == .cache)
            #expect(verdict.risk == .safe)
        }
    }

    @Test
    func ggufFileIsModelReview() {
        let verdict = FolderRiskClassifier.classify(
            name: "model.gguf", isDirectory: false, fileExtension: "gguf",
            parentMarkers: [], ageDays: 30
        )
        #expect(verdict.kind == .model)
        #expect(verdict.risk == .review)
    }

    @Test
    func personalFileIsCare() {
        let verdict = FolderRiskClassifier.classify(
            name: "thesis.pdf", isDirectory: false, fileExtension: "pdf",
            parentMarkers: [], ageDays: 900
        )
        #expect(verdict.kind == .personal)
        #expect(verdict.risk == .care)
        #expect(verdict.detail == nil)
    }

    @Test
    func personalDirectoryIsCare() {
        let verdict = FolderRiskClassifier.classify(
            name: "Photos", isDirectory: true, fileExtension: "",
            parentMarkers: [], ageDays: 200
        )
        #expect(verdict.kind == .personal)
        #expect(verdict.risk == .care)
    }
}
