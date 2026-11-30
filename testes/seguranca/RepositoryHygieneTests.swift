import Foundation
import Testing
import TestSupport

/// Static checks over the repository: no secrets, no real screen data, no personal paths.
/// The markers are built at runtime so this file does not match itself.
@Suite("Repository hygiene")
struct RepositoryHygieneTests {
    let files = RepositoryFiles.all()

    /// Fixtures (fictitious data only) may live here.
    let fixturesFolder = "testes/apoio/fixtures/"

    @Test("The file listing works")
    func listing() {
        #expect(files.contains("Package.swift"))
        #expect(files.contains("testes/seguranca/RepositoryHygieneTests.swift"))
    }

    @Test("No private key or certificate in the repository")
    func noPrivateKeys() {
        let marker = "-----BEGIN" + " "
        let suffixes = ["PRIVATE KEY-----", "RSA PRIVATE KEY-----", "EC PRIVATE KEY-----", "OPENSSH PRIVATE KEY-----"]
        let forbiddenExtensions: Set<String> = ["p12", "pfx", "pem", "key", "cer", "der", "mobileprovision", "keychain"]
        for path in files {
            #expect(!forbiddenExtensions.contains(fileExtension(path)), "Arquivo de chave/certificado: \(path)")
            guard let text = RepositoryFiles.text(path) else { continue }
            for suffix in suffixes {
                #expect(!text.contains(marker + suffix), "Chave privada em \(path)")
            }
        }
    }

    @Test("No video stream, screenshot or capture dump outside the fixtures")
    func noRealScreenData() {
        // Captures of the real screen may show code, messages or passwords.
        let mediaExtensions: Set<String> = [
            "hevc", "h265", "265", "h264", "264", "mov", "mp4", "m4v",
            "png", "jpg", "jpeg", "heic", "tiff", "tif", "bmp", "raw", "bgra", "yuv",
            "tlxv",  // the probe's own stream files
        ]
        for path in files where mediaExtensions.contains(fileExtension(path)) {
            #expect(path.hasPrefix(fixturesFolder), "Mídia fora de \(fixturesFolder): \(path)")
        }
    }

    @Test("No absolute path to a personal home folder")
    func noHomePaths() throws {
        // "/Users/<name>/" with a real name. Placeholders like /Users/<usuário>/ are fine.
        let pattern = try Regex("/" + "Users/[A-Za-z0-9._-]+/")
        for path in files {
            guard let text = RepositoryFiles.text(path) else { continue }
            #expect(text.firstMatch(of: pattern) == nil, "Caminho pessoal em \(path): use ~ ou um caminho relativo")
        }
    }

    @Test("Secrets are never interpolated into log calls")
    func noSecretsInLogs() throws {
        // A logger call that interpolates something named like a secret.
        // The pairing (#10): the key (pairKey, peer.key, the pre-shared key), the code and the shared secret.
        let pattern = try Regex(#"(logger|log|Log)\.(debug|info|notice|error|fault|warning|critical|log|trace)\(.*\\\([^)]*(psk|pairingKey|pairKey|pairingCode|preSharedKey|sharedSecret|\.key\b|secret|password|senha|privateKey)"#)
            .ignoresCase()
        for path in files where path.hasPrefix("Sources/") && path.hasSuffix(".swift") {
            guard let text = RepositoryFiles.text(path) else { continue }
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                #expect(String(line).firstMatch(of: pattern) == nil, "Segredo em log: \(path):\(number + 1)")
            }
        }
    }

    @Test(".gitignore keeps local and synced files out of Git")
    func gitignore() throws {
        let text = try #require(RepositoryFiles.text(".gitignore"))
        let lines = Set(text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
        // ".build" without the slash also matches the symbolic link that replaces the folder.
        for required in [".build", ".swiftpm/", ".vscode/", "/_lixeira/", ".claude/*", "!.claude/settings.json", "*.hevc", "*.h264", "*.tlxv"] {
            #expect(lines.contains(required), ".gitignore sem \(required)")
        }
    }

    @Test("The VS Code build folder stays out of iCloud sync")
    func buildFolderOutsideSync() {
        let problem = RepositoryFiles.buildFolderProblem()
        #expect(problem == nil, "\(problem ?? ""). Veja \"Build do VS Code\" no AGENTS.md.")
    }

    @Test("No \"name 2\" copies left by iCloud sync")
    func noSyncCopies() throws {
        // iCloud creates "file 2.swift", "main 2", etc. They go to _lixeira/ before each merge.
        let pattern = try Regex(#"(^|/)[^/]+ \d+(\.[^/]+)?$"#)
        for path in files {
            #expect(path.firstMatch(of: pattern) == nil, "Cópia da sincronização: \(path) (mova para _lixeira/)")
        }
        // Folders too: iCloud left an empty ".build 2" when .build became a link (2026-11-29).
        for path in RepositoryFiles.allFolders() {
            #expect(path.firstMatch(of: pattern) == nil, "Pasta copiada pela sincronização: \(path) (mova para _lixeira/)")
        }
    }

    @Test("The old name is left only in the certificate and in the move of the old apps")
    func oldNameGone() {
        // The app had another name until 0.5.0 (#14). The certificate kept it, and scripts/empacotar
        // still knows the old apps, to refuse while they are open and to send them to the Trash.
        let oldName = "tela" + "extra"
        let code = ["Sources/", "Resources/", "scripts/", "testes/", "Package.swift", ".gitignore"]
        for path in files where code.contains(where: { path.hasPrefix($0) }) {
            guard let text = RepositoryFiles.text(path) else { continue }
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            where line.lowercased().contains(oldName) {
                let certificate = line.contains("TelaExtra Dev")
                let oldApps = path == "scripts/empacotar" && line.contains("antig")
                #expect(certificate || oldApps, "Nome antigo em \(path):\(number + 1)")
            }
        }
    }

    private func fileExtension(_ path: String) -> String {
        (path as NSString).pathExtension.lowercased()
    }
}
