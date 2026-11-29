import Foundation

/// Reports each installed model in a tree of `.gguf` weight files (commonly
/// `<publisher>/<repo>/<file>.gguf`). Used by LM Studio, Jan, GPT4All,
/// llama.cpp and AnythingLLM, which all store GGUF weights on disk.
nonisolated enum GGUFModelScanner {
    nonisolated static func models(modelsDirectory: URL) -> [AIModelEntry] {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .contentModificationDateKey
        ]
        guard let enumerator = FileManager.default.enumerator(
            at: modelsDirectory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return [] }

        let rootPath = modelsDirectory.standardizedFileURL.path
        var entries: [AIModelEntry] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "gguf",
                  let values = try? fileURL.resourceValues(forKeys: keys),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true
            else { continue }
            let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            // Present the path relative to the models root so publisher/repo
            // context is kept (for example "lmstudio-community/Meta-Llama-3…").
            let fullPath = fileURL.standardizedFileURL.path
            let name = fullPath.hasPrefix(rootPath + "/")
                ? String(fullPath.dropFirst(rootPath.count + 1))
                : fileURL.lastPathComponent
            entries.append(
                AIModelEntry(name: name, allocatedSize: size, modifiedAt: values.contentModificationDate)
            )
        }
        entries.sort { $0.allocatedSize > $1.allocatedSize }
        return entries
    }
}

/// Dispatches a per-model breakdown to the scanner for the tool's layout.
nonisolated enum AIModelScanner {
    nonisolated static func models(layout: AIModelLayout, modelsDirectory: URL) -> [AIModelEntry] {
        switch layout {
        case .ollamaManifests:
            return OllamaModelScanner.models(modelsDirectory: modelsDirectory)
        case .ggufTree:
            return GGUFModelScanner.models(modelsDirectory: modelsDirectory)
        }
    }
}