import Foundation
import Testing
import TestSupport

/// The `.build` check, run on throwaway folders in the temporary directory, never on the project.
@Suite("VS Code build folder check")
struct BuildFolderCheckTests {
    let manager = FileManager.default

    /// A fresh folder standing in for the project root, removed by the caller.
    private func makeFolder(_ name: String) throws -> URL {
        let folder = manager.temporaryDirectory.appendingPathComponent("2displays-\(name)-\(UUID().uuidString)")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("No .build is fine")
    func absent() throws {
        let root = try makeFolder("raiz")
        defer { try? manager.removeItem(at: root) }
        #expect(RepositoryFiles.buildFolderProblem(root: root) == nil)
    }

    @Test("A link to an existing folder outside the project is fine")
    func linkOutside() throws {
        let root = try makeFolder("raiz")
        let outside = try makeFolder("fora")
        defer {
            try? manager.removeItem(at: root)
            try? manager.removeItem(at: outside)
        }
        try manager.createSymbolicLink(atPath: root.appendingPathComponent(".build").path, withDestinationPath: outside.path)
        #expect(RepositoryFiles.buildFolderProblem(root: root) == nil)
    }

    @Test("A real .build folder is a problem")
    func realFolder() throws {
        let root = try makeFolder("raiz")
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: root.appendingPathComponent(".build"), withIntermediateDirectories: false)
        let problem = try #require(RepositoryFiles.buildFolderProblem(root: root))
        #expect(problem.contains("pasta dentro do projeto"))
    }

    @Test("A link to a folder inside the project is a problem")
    func linkInside() throws {
        let root = try makeFolder("raiz")
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: root.appendingPathComponent(".build.nosync"), withIntermediateDirectories: false)
        try manager.createSymbolicLink(atPath: root.appendingPathComponent(".build").path, withDestinationPath: ".build.nosync")
        let problem = try #require(RepositoryFiles.buildFolderProblem(root: root))
        #expect(problem.contains("atalho para uma pasta dentro do projeto"))
    }

    @Test("A broken link is a problem")
    func brokenLink() throws {
        let root = try makeFolder("raiz")
        let outside = try makeFolder("fora")
        defer { try? manager.removeItem(at: root) }
        try manager.createSymbolicLink(atPath: root.appendingPathComponent(".build").path, withDestinationPath: outside.path)
        try manager.removeItem(at: outside)
        let problem = try #require(RepositoryFiles.buildFolderProblem(root: root))
        #expect(problem.contains("atalho quebrado"))
    }

    @Test("A link to a file instead of a folder is a problem")
    func linkToFile() throws {
        let root = try makeFolder("raiz")
        let outside = try makeFolder("fora")
        defer {
            try? manager.removeItem(at: root)
            try? manager.removeItem(at: outside)
        }
        let file = outside.appendingPathComponent("arquivo.txt")
        try Data("texto fictício".utf8).write(to: file)
        try manager.createSymbolicLink(atPath: root.appendingPathComponent(".build").path, withDestinationPath: file.path)
        let problem = try #require(RepositoryFiles.buildFolderProblem(root: root))
        #expect(problem.contains("atalho quebrado"))
    }
}
