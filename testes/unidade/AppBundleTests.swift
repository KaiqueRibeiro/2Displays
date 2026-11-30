import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

@Suite("App bundles and self-test")
struct AppBundleTests {
    /// A complete, fictitious Info.plist for an app.
    func info(_ app: AppKind) -> [String: Any] {
        [
            "CFBundleIdentifier": app.bundleIdentifier,
            "CFBundleExecutable": app.executable,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": TwoDisplays.version,
            "CFBundleVersion": "1",
            "LSMinimumSystemVersion": "26.0",
            "NSPrincipalClass": "NSApplication",
            "NSHighResolutionCapable": true,
            "NSLocalNetworkUsageDescription": "Usa a rede local para um teste fictício.",
            "NSBonjourServices": ["_2displays._tcp"],
        ]
    }

    /// The template from Resources/, filled the way scripts/empacotar fills it.
    func template(_ folder: String) throws -> [String: Any] {
        let text = try #require(RepositoryFiles.text("Resources/\(folder)/Info.plist"))
        let filled = text
            .replacingOccurrences(of: "<string>__VERSION__</string>", with: "<string>\(TwoDisplays.version)</string>")
            .replacingOccurrences(of: "<string>__BUILD__</string>", with: "<string>42</string>")
        let plist = try PropertyListSerialization.propertyList(from: Data(filled.utf8), format: nil)
        return try #require(plist as? [String: Any])
    }

    @Test("The identifiers, binaries and architectures of the two apps")
    func kinds() {
        #expect(AppKind.sender.bundleIdentifier == "local.2displays.sender")
        #expect(AppKind.receiver.bundleIdentifier == "local.2displays.receiver")
        #expect(AppKind.sender.architecture == "arm64")
        #expect(AppKind.receiver.architecture == "x86_64")
        #expect(AppKind.sender.bundleName == "2Displays.app")
        #expect(AppKind.receiver.bundleName == "2Displays Receptor.app")
        #expect(AppKind.sender.executable == "2Displays")
        #expect(AppKind.receiver.executable == "2DisplaysReceptor")
    }

    @Test("A complete Info.plist passes", arguments: AppKind.allCases)
    func complete(app: AppKind) {
        #expect(AppSelfTest.problems(info: info(app), app: app) == [])
    }

    @Test("Each missing or wrong key is reported")
    func problems() {
        var wrong = info(.sender)
        wrong["CFBundleIdentifier"] = "com.exemplo.outro"
        wrong["CFBundleShortVersionString"] = "9.9.9"
        wrong.removeValue(forKey: "NSBonjourServices")
        wrong["NSLocalNetworkUsageDescription"] = "Uses the local network."
        wrong["NSHighResolutionCapable"] = false
        let problems = AppSelfTest.problems(info: wrong, app: .sender)
        #expect(problems.count == 5, "\(problems)")
        #expect(problems.contains { $0.contains("CFBundleIdentifier") })
        #expect(problems.contains { $0.contains("9.9.9") })
        #expect(problems.contains { $0.contains("NSBonjourServices") })
        #expect(problems.contains { $0.contains("português") })
        #expect(AppSelfTest.problems(info: [:], app: .receiver).count == 10)
    }

    @Test("The Info.plist templates in Resources/ pass once filled")
    func templates() throws {
        #expect(AppSelfTest.problems(info: try template("Sender"), app: .sender) == [])
        #expect(AppSelfTest.problems(info: try template("Receiver"), app: .receiver) == [])
    }

    @Test("The version lives in one place: the templates only have the placeholder")
    func versionPlaceholder() throws {
        for folder in ["Sender", "Receiver"] {
            let text = try #require(RepositoryFiles.text("Resources/\(folder)/Info.plist"))
            #expect(text.contains("<string>__VERSION__</string>"))
            #expect(text.contains("<string>__BUILD__</string>"))
            #expect(!text.contains("<string>\(TwoDisplays.version)</string>"), "versão escrita à mão em \(folder)")
        }
        // scripts/empacotar reads this exact line.
        let source = try #require(RepositoryFiles.text("Sources/TwoDisplaysKit/Version.swift"))
        #expect(source.contains("static let version = \"\(TwoDisplays.version)\""))
        #expect(TwoDisplays.version.split(separator: ".").count == 3)
    }

    @Test("The real install refuses while either app is open, before compiling anything", arguments: AppKind.allCases)
    func refusesOpenApps(_ app: AppKind) throws {
        let script = try #require(RepositoryFiles.text("scripts/empacotar"))
        let check = try #require(script.range(of: "pgrep -x \(app.executable) "), "o empacotar não procura o \(app.executable) aberto")
        let build = try #require(script.range(of: "compilar --scratch-path"))
        #expect(check.lowerBound < build.lowerBound, "a conferência vem depois do build")
        #expect(script.contains("exit 5"))
    }

    @Test("--self-test runs the check; inside the tests the app never opens windows")
    func launch() {
        #expect(AppLaunch.decide(arguments: ["app", "--self-test"], isTesting: true) == .selfTest)
        #expect(AppLaunch.decide(arguments: ["app", "--self-test"], isTesting: false) == .selfTest)
        #expect(AppLaunch.decide(arguments: ["app"], isTesting: true) == .refuseInTests)
        #expect(AppLaunch.decide(arguments: ["app"], isTesting: false) == .run)
    }
}
