import Foundation

/// Lists the project's own files for the static checks, skipping what never goes to Git.
public enum RepositoryFiles {
    /// Folders skipped at any depth.
    public static let skippedFolders: Set<String> = [".git", ".build", ".swiftpm", "_lixeira", "node_modules"]

    /// The project root, found from this source file's location (testes/apoio/RepositoryFiles.swift).
    public static func root(filePath: String = #filePath) -> URL {
        URL(fileURLWithPath: filePath)
            .deletingLastPathComponent()  // apoio
            .deletingLastPathComponent()  // testes
            .deletingLastPathComponent()  // root
    }

    /// Relative paths of every file under the root, sorted.
    public static func all(root: URL = root()) -> [String] {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else { return [] }

        var files: [String] = []
        let rootPath = root.standardizedFileURL.path
        for case let url as URL in enumerator {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDirectory {
                if skippedFolders.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(rootPath + "/") else { continue }
            files.append(String(path.dropFirst(rootPath.count + 1)))
        }
        return files.sorted()
    }

    /// Contents as text, or nil for binary files.
    public static func text(_ relativePath: String, root: URL = root()) -> String? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(relativePath)) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
