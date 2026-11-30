import Foundation
import Testing
import TestSupport

/// The app bundles carry nothing personal and ask for no more than they need.
@Suite("App bundles ask for nothing extra")
struct AppBundleSecurityTests {
    let templates = ["Resources/Sender/Info.plist", "Resources/Receiver/Info.plist"]

    @Test("No personal data in the Info.plist templates")
    func noPersonalData() throws {
        let email = try Regex(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)
        for path in templates {
            let text = try #require(RepositoryFiles.text(path))
            #expect(text.firstMatch(of: email) == nil, "e-mail em \(path)")
            #expect(!text.contains("/" + "Users/"), "caminho pessoal em \(path)")
        }
    }

    @Test("No entitlements: no file and no flag in the packaging script")
    func noEntitlements() throws {
        #expect(!RepositoryFiles.all().contains { $0.hasSuffix(".entitlements") })
        let script = try #require(RepositoryFiles.text("scripts/empacotar"))
        // The line that signs; `codesign -d --entitlements -` elsewhere only reads them, to check there are none.
        let signing = script.split(separator: "\n").filter { $0.contains("codesign --force") }
        #expect(signing.count == 1)
        #expect(signing.allSatisfy { !$0.contains("--entitlements") }, "o empacotar não passa entitlements ao assinar")
        #expect(!script.contains("--options runtime"), "nada de runtime endurecido por enquanto: não há o que pedir")
    }

    @Test("The packaging script signs only with TelaExtra Dev or ad hoc, and refuses the real run in tests")
    func signingIdentity() throws {
        let script = try #require(RepositoryFiles.text("scripts/empacotar"))
        let identities = script.split(separator: "\n").filter { $0.contains("identidade=") }.map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(identities.sorted() == ["identidade=\"-\"", "identidade=\"TelaExtra Dev\""], "\(identities)")
        #expect(script.contains("TWODISPLAYS_TEST"))
    }
}
