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

    /// Relative paths of every folder under the root (empty ones included), sorted.
    public static func allFolders(root: URL = root()) -> [String] {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: []) else { return [] }
        var folders: [String] = []
        let rootPath = root.standardizedFileURL.path
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            if skippedFolders.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(rootPath + "/") else { continue }
            folders.append(String(path.dropFirst(rootPath.count + 1)))
        }
        return folders.sorted()
    }

    /// Contents as text, or nil for binary files.
    public static func text(_ relativePath: String, root: URL = root()) -> String? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(relativePath)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// What is wrong with `<root>/.build`, or nil when it is fine.
    ///
    /// The Swift extension for VS Code builds in `.build`, and iCloud syncs the project folder.
    /// So `.build` is either absent or a symbolic link to an existing folder outside the project.
    public static func buildFolderProblem(root: URL = root()) -> String? {
        let manager = FileManager.default
        let link = root.appendingPathComponent(".build").path

        // attributesOfItem does not follow the link: it describes .build itself.
        guard let type = (try? manager.attributesOfItem(atPath: link))?[.type] as? FileAttributeType else {
            return nil
        }
        guard type == .typeSymbolicLink else {
            return ".build é uma pasta dentro do projeto, e o iCloud sincroniza a pasta do projeto"
        }

        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: link, isDirectory: &isDirectory), isDirectory.boolValue else {
            return ".build é um atalho quebrado: o destino não existe ou não é uma pasta"
        }

        let target = URL(fileURLWithPath: link).resolvingSymlinksInPath().path
        let base = root.resolvingSymlinksInPath().path
        if target == base || target.hasPrefix(base + "/") {
            return ".build é um atalho para uma pasta dentro do projeto, que o iCloud sincroniza"
        }
        return nil
    }
}
