import Foundation

nonisolated struct AIModelEntry: Equatable, Identifiable, Sendable {
    let name: String
    let allocatedSize: Int64
    let modifiedAt: Date?

    nonisolated init(name: String, allocatedSize: Int64, modifiedAt: Date?) {
        self.name = name
        self.allocatedSize = allocatedSize
        self.modifiedAt = modifiedAt
    }

    nonisolated var id: String { name }
}

/// Reads Ollama's manifest tree to report each installed model with the
/// allocated size of the blobs it references.
nonisolated enum OllamaModelScanner {
    nonisolated static func models(modelsDirectory: URL) -> [AIModelEntry] {
        let manifestsRoot = modelsDirectory.appendingPathComponent("manifests", isDirectory: true)
        let blobsRoot = modelsDirectory.appendingPathComponent("blobs", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: manifestsRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return [] }

        var entries: [AIModelEntry] = []
        while let fileURL = enumerator.nextObject() as? URL {
            guard let values = try? fileURL.resourceValues(
                forKeys: [.isRegularFileKey, .contentModificationDateKey]
            ), values.isRegularFile == true else { continue }
            // Expected layout: manifests/<registry>/<namespace>/<model>/<tag>
            let components = fileURL.pathComponents
            guard components.count >= 4 else { continue }
            let tag = components[components.count - 1]
            let model = components[components.count - 2]
            let namespace = components[components.count - 3]
            guard let data = try? Data(contentsOf: fileURL),
                  let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }

            var digests: Set<String> = []
            if let config = manifest["config"] as? [String: Any],
               let digest = config["digest"] as? String {
                digests.insert(digest)
            }
            if let layers = manifest["layers"] as? [[String: Any]] {
                for layer in layers {
                    if let digest = layer["digest"] as? String {
                        digests.insert(digest)
                    }
                }
            }
            guard !digests.isEmpty else { continue }

            var size: Int64 = 0
            for digest in digests {
                let blobName = digest.replacingOccurrences(of: ":", with: "-")
                let blobURL = blobsRoot.appendingPathComponent(blobName)
                if let attributes = try? FileManager.default.attributesOfItem(atPath: blobURL.path),
                   let fileSize = attributes[.size] as? Int64 {
                    size += fileSize
                }
            }
            let name = namespace == "library" ? "\(model):\(tag)" : "\(namespace)/\(model):\(tag)"
            entries.append(
                AIModelEntry(name: name, allocatedSize: size, modifiedAt: values.contentModificationDate)
            )
        }
        entries.sort { $0.allocatedSize > $1.allocatedSize }
        return entries
    }
}