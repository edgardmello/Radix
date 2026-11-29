import Foundation
import Testing

@testable import RadixCore

@Suite
struct BuildArtifactScannerTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("radix-build-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ bytes: Int, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
    }

    private func marker(_ name: String, in project: URL) throws {
        try write(16, to: project.appendingPathComponent(name))
    }

    private func details(_ items: [CleanItem]) -> [String] {
        items.map { $0.detail ?? "" }.sorted()
    }

    private func projects(_ items: [CleanItem]) -> [String] {
        items.map { $0.projectRoot?.lastPathComponent ?? "" }.sorted()
    }

    @Test
    func rustTargetRequiresCargoMarker() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("crate")
        try marker("Cargo.toml", in: project)
        try write(8_192, to: project.appendingPathComponent("target/debug/app"))

        let scan = try await BuildArtifactScanner.scan(roots: [root])
        #expect(scan.output.count == 1)
        #expect(scan.output[0].name == "target")
        #expect(scan.output[0].detail == "Rust/Maven target")
        #expect(scan.output[0].category == .buildArtifacts)
        #expect(scan.output[0].projectRoot?.lastPathComponent == "crate")
        #expect(scan.output[0].allocatedSize >= 8_192)
        #expect(scan.dependencies.isEmpty)
    }

    @Test
    func targetWithoutMarkerIsIgnored() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(8_192, to: root.appendingPathComponent("loose/target/debug/app"))

        let scan = try await BuildArtifactScanner.scan(roots: [root])
        #expect(scan.output.isEmpty)
        #expect(scan.dependencies.isEmpty)
    }

    @Test
    func dependenciesAreReviewNotSafe() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let js = root.appendingPathComponent("web")
        try marker("package.json", in: js)
        try write(4_096, to: js.appendingPathComponent("node_modules/pkg/index.js"))
        try write(4_096, to: js.appendingPathComponent("dist/bundle.js"))

        let py = root.appendingPathComponent("service")
        try marker("pyproject.toml", in: py)
        try write(4_096, to: py.appendingPathComponent(".venv/lib/site.py"))

        let scan = try await BuildArtifactScanner.scan(roots: [root])
        #expect(details(scan.dependencies) == ["Python venv", "node_modules"])
        #expect(scan.dependencies.allSatisfy { $0.category == .dependencies })
        #expect(details(scan.output) == ["dist"])
        #expect(CleanCategoryID.dependencies.risk == .review)
        #expect(CleanCategoryID.buildArtifacts.risk == .safe)
    }

    @Test
    func goVendorRequiresGoModAndPodsRequirePodfile() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let go = root.appendingPathComponent("gosvc")
        try marker("go.mod", in: go)
        try write(2_048, to: go.appendingPathComponent("vendor/lib/x.go"))
        // A vendor folder without a validating marker must not match.
        try write(2_048, to: root.appendingPathComponent("phpapp/vendor/lib/x.php"))

        let ios = root.appendingPathComponent("iosapp")
        try marker("Podfile", in: ios)
        try write(2_048, to: ios.appendingPathComponent("Pods/AFNetworking/x.m"))

        let scan = try await BuildArtifactScanner.scan(roots: [root])
        #expect(details(scan.dependencies) == ["CocoaPods", "vendor"])
        #expect(projects(scan.dependencies) == ["gosvc", "iosapp"])
    }

    @Test
    func containerRootDiscoversChildProjects() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("projA")
        try marker("Cargo.toml", in: a)
        try write(2_048, to: a.appendingPathComponent("target/x"))
        let b = root.appendingPathComponent("projB")
        try marker("Package.swift", in: b)
        try write(2_048, to: b.appendingPathComponent(".build/x"))

        let scan = try await BuildArtifactScanner.scan(roots: [root])
        #expect(details(scan.output) == ["Rust/Maven target", "SwiftPM build"])
        #expect(projects(scan.output) == ["projA", "projB"])
    }

    @Test
    func cmakeBuildPrefixMatches() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("cpp")
        try marker("CMakeLists.txt", in: project)
        try write(2_048, to: project.appendingPathComponent("cmake-build-debug/obj.o"))

        let scan = try await BuildArtifactScanner.scan(roots: [root])
        #expect(details(scan.output) == ["CMake build"])
    }

    @Test
    func symlinkedArtifactIsNotFollowed() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("crate")
        try marker("Cargo.toml", in: project)
        let real = root.appendingPathComponent("elsewhere")
        try write(2_048, to: real.appendingPathComponent("x"))
        try FileManager.default.createSymbolicLink(
            at: project.appendingPathComponent("target"), withDestinationURL: real)

        let scan = try await BuildArtifactScanner.scan(roots: [root])
        #expect(scan.output.isEmpty)
    }

    @Test
    func gitTrackedOutputMovesToReview() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("crate")
        try marker("Cargo.toml", in: project)
        try write(2_048, to: project.appendingPathComponent("target/committed.o"))
        try runGit(["init", "-q"], in: project)
        try runGit(["add", "target/committed.o"], in: project)

        let scan = try await BuildArtifactScanner.scan(roots: [root])
        #expect(scan.output.isEmpty)
        #expect(scan.trackedOutput.count == 1)
        #expect(scan.trackedOutput[0].category == .trackedBuildOutput)
        #expect(CleanCategoryID.trackedBuildOutput.risk == .review)
    }

    @Test
    func runningBuildToolsAreDetectedFromInjectedProcesses() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("crate")
        try marker("Cargo.toml", in: project)
        try write(2_048, to: project.appendingPathComponent("target/x"))

        let busy = [SystemProcessInfo(pid: 1, name: "cargo", executablePath: "/usr/bin/cargo")]
        let idle = [SystemProcessInfo(pid: 2, name: "Finder", executablePath: "/System/Finder")]
        #expect(try await BuildArtifactScanner.scan(roots: [root], processes: busy).runningTools == ["cargo"])
        #expect(try await BuildArtifactScanner.scan(roots: [root], processes: idle).runningTools.isEmpty)
    }

    @Test
    func cleanScannerIntegratesBuildCategories() async throws {
        let home = try makeRoot()
        defer { try? FileManager.default.removeItem(at: home) }
        let project = home.appendingPathComponent("crate")
        try marker("Cargo.toml", in: project)
        try write(4_096, to: project.appendingPathComponent("target/x"))

        let result = try await CleanScanner.scan(home: home, devRoots: [home])
        let build = result.categories.first { $0.id == .buildArtifacts }
        #expect(build?.items.count == 1)
        #expect(build?.risk == .safe)
    }

    private func runGit(_ args: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = args
        process.currentDirectoryURL = directory
        process.environment = ["GIT_CONFIG_NOSYSTEM": "1", "HOME": directory.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}

@Suite
struct CleanDevRootsTests {
    @Test
    func normalizationExpandsTildeDedupesAndDropsRoot() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let input = ["~/Dev", "\(home)/Dev", "/", "~/Projects", " ~/Dev "]
        let normalized = CleanDevRoots.normalized(input).map(\.path)
        #expect(normalized.count == 2)
        #expect(normalized.contains("\(home)/Dev"))
        #expect(normalized.contains("\(home)/Projects"))
        #expect(!normalized.contains("/"))
    }

    @Test
    func emptyAndWhitespacePathsAreDropped() {
        #expect(CleanDevRoots.normalized(["", "   ", "\n"]).isEmpty)
    }
}
