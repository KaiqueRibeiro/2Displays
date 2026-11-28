// swift-tools-version: 6.2
// TelaExtra: turns an iMac into an extended display for a MacBook.
// Build outside the project folder (it is synced by iCloud): see scripts/verificar.
import PackageDescription

let package = Package(
    name: "TelaExtra",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TelaExtraKit", targets: ["TelaExtraKit"]),
    ],
    targets: [
        // Shared by sender (arm64) and receiver (x86_64): protocol, transport, codec, stats.
        .target(name: "TelaExtraKit", path: "Sources/TelaExtraKit"),

        // Simulated services and fictitious data for the tests (never real displays, screens or networks).
        .target(name: "TestSupport", dependencies: ["TelaExtraKit"], path: "testes/apoio"),

        .testTarget(name: "UnitTests", dependencies: ["TelaExtraKit", "TestSupport"], path: "testes/unidade"),
        .testTarget(name: "SecurityTests", dependencies: ["TelaExtraKit", "TestSupport"], path: "testes/seguranca"),
    ]
)
