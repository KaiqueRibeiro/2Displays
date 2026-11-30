import Foundation
import Testing
import TestSupport

/// The listing used by the hygiene checks, on a throwaway folder in the temporary directory.
@Suite("Repository listing")
struct RepositoryFilesTests {
    @Test("Folders are listed even when empty, and skipped folders stay out")
    func folders() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("2displays-lista-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: root) }
        for folder in ["Sources/App", ".build 2", "_lixeira/raiz/.build 2", ".git/objects"] {
            try manager.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data("fictício".utf8).write(to: root.appendingPathComponent("Sources/App/main.swift"))

        #expect(RepositoryFiles.allFolders(root: root) == [".build 2", "Sources", "Sources/App"])
        #expect(RepositoryFiles.all(root: root) == ["Sources/App/main.swift"])
    }
}
