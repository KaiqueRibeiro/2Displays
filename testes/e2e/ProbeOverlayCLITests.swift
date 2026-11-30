import Foundation
import ImageIO
import Testing
import TestSupport

/// `overlay-preview` runs as a process, marked as a test: the iMac's overlay (#11) with fictitious
/// numbers, drawn off screen and saved as PNG in a temporary folder. Nothing is shown on the screen.
@Suite("2displays-probe overlay-preview (CLI)", .serialized)
struct ProbeOverlayCLITests {
    func probe() throws -> URL {
        try #require(
            BuildProducts.executable("2displays-probe"),
            "2displays-probe não foi encontrado ao lado dos testes: rode scripts/verificar, que compila antes"
        )
    }

    @Test("The preview is a PNG of the frame with the overlay, with and without numbers", arguments: [[String](), ["--empty"]])
    func preview(_ extra: [String]) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("2displays-overlay-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("overlay.png")

        let run = try ProcessRunner.run(probe(), ["overlay-preview", "--out", file.path] + extra, timeout: 60)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 1800 && image.height == 700)
    }

    @Test("Without --out, or not a PNG, or an unknown option: usage errors", arguments: [
        ["overlay-preview"],
        ["overlay-preview", "--out"],
        ["overlay-preview", "--out", "overlay.jpg"],
        ["overlay-preview", "--out", "overlay.png", "--desconhecida"],
    ])
    func invalid(_ arguments: [String]) throws {
        let run = try ProcessRunner.run(probe(), arguments, timeout: 30)
        #expect(run.exitCode == 2, "\(arguments): stderr \(run.standardError)")
    }
}
