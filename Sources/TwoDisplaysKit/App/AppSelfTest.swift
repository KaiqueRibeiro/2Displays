import Foundation

/// The two apps and what their bundle must say.
public enum AppKind: String, Codable, Sendable, CaseIterable {
    case sender
    case receiver

    public var bundleIdentifier: String { "\(Log.subsystemPrefix).\(rawValue)" }

    /// The name of the binary inside `Contents/MacOS`.
    public var executable: String {
        switch self {
        case .sender: "2Displays"
        case .receiver: "2DisplaysReceptor"
        }
    }

    /// The `.app` folder name.
    public var bundleName: String {
        switch self {
        case .sender: "2Displays.app"
        case .receiver: "2Displays Receptor.app"
        }
    }

    /// The architecture each app is built for: the sender runs on the M2, the receiver on the iMac.
    public var architecture: String {
        switch self {
        case .sender: "arm64"
        case .receiver: "x86_64"
        }
    }
}

/// `--self-test`: the app checks its own Info.plist and exits. Used by the tests and by
/// `scripts/empacotar` after installing.
public struct AppSelfTestReport: Codable, Equatable, Sendable {
    public var app: AppKind
    public var bundleIdentifier: String?
    public var version: String?
    public var expectedVersion: String
    public var problems: [String]

    public var passed: Bool { problems.isEmpty }
}

public enum AppSelfTest {
    public static let bonjourService = TransportPolicy.serviceType
    public static let minimumSystemVersion = "26.0"

    /// What is wrong with an app's Info.plist (empty when nothing).
    public static func problems(info: [String: Any], app: AppKind, version: String = TwoDisplays.version) -> [String] {
        var problems: [String] = []
        func expect(_ key: String, _ value: String) {
            let found = info[key] as? String
            if found != value { problems.append("\(key) é \(found.map { "\"\($0)\"" } ?? "ausente"), esperado \"\(value)\"") }
        }
        expect("CFBundleIdentifier", app.bundleIdentifier)
        expect("CFBundleExecutable", app.executable)
        expect("CFBundlePackageType", "APPL")
        expect("CFBundleShortVersionString", version)
        expect("LSMinimumSystemVersion", minimumSystemVersion)
        expect("NSPrincipalClass", "NSApplication")
        if (info["CFBundleVersion"] as? String)?.isEmpty ?? true {
            problems.append("CFBundleVersion ausente")
        }
        if info["NSHighResolutionCapable"] as? Bool != true {
            problems.append("NSHighResolutionCapable precisa ser verdadeiro (o receptor desenha pixel a pixel)")
        }
        let network = info["NSLocalNetworkUsageDescription"] as? String ?? ""
        if !network.contains("rede local") {
            problems.append("NSLocalNetworkUsageDescription ausente ou fora do português")
        }
        let services = info["NSBonjourServices"] as? [String] ?? []
        if !services.contains(bonjourService) {
            problems.append("NSBonjourServices sem \(bonjourService)")
        }
        return problems
    }

    /// The report for the running app (from `Bundle.main`).
    public static func run(app: AppKind, bundle: Bundle = .main) -> AppSelfTestReport {
        let info = bundle.infoDictionary ?? [:]
        var problems = problems(info: info, app: app)
        if bundle.bundleURL.pathExtension != "app" {
            problems.insert("não está rodando de dentro de um .app (\(bundle.bundleURL.lastPathComponent))", at: 0)
        }
        return AppSelfTestReport(
            app: app,
            bundleIdentifier: bundle.bundleIdentifier,
            version: info["CFBundleShortVersionString"] as? String,
            expectedVersion: TwoDisplays.version,
            problems: problems
        )
    }
}
