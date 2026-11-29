// swift-tools-version: 6.2
// TelaExtra: turns an iMac into an extended display for a MacBook.
// Build outside the project folder (it is synced by iCloud): see scripts/verificar.
import PackageDescription

let package = Package(
    name: "TelaExtra",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TelaExtraKit", targets: ["TelaExtraKit"]),
        .executable(name: "telaextra-probe", targets: ["telaextra-probe"]),
    ],
    targets: [
        // Shared by sender (arm64) and receiver (x86_64): protocol, transport, codec, stats.
        .target(name: "TelaExtraKit", path: "Sources/TelaExtraKit"),

        // Declarations of the private CoreGraphics virtual display API.
        .target(name: "CGVirtualDisplayPrivate", path: "Sources/CGVirtualDisplayPrivate"),

        // What touches the sender's system: virtual display (and, in Phase 1, screen capture).
        .target(
            name: "TelaExtraSenderCore",
            dependencies: ["TelaExtraKit", "CGVirtualDisplayPrivate"],
            path: "Sources/TelaExtraSenderCore"
        ),

        // Phase 0 proofs of concept.
        .executableTarget(
            name: "telaextra-probe",
            dependencies: ["TelaExtraKit", "TelaExtraSenderCore"],
            path: "Sources/telaextra-probe"
        ),

        // Simulated services and fictitious data for the tests (never real displays, screens or networks).
        .target(name: "TestSupport", dependencies: ["TelaExtraKit"], path: "testes/apoio"),

        .testTarget(
            name: "UnitTests",
            dependencies: ["TelaExtraKit", "TelaExtraSenderCore", "TestSupport"],
            path: "testes/unidade"
        ),
        .testTarget(
            name: "SecurityTests",
            dependencies: ["TelaExtraKit", "TelaExtraSenderCore", "TestSupport"],
            path: "testes/seguranca"
        ),
        // Runs the built probe as a process: scripts/verificar builds it first, in the same scratch path.
        .testTarget(
            name: "EndToEndTests",
            dependencies: ["TelaExtraKit", "TelaExtraSenderCore", "TestSupport"],
            path: "testes/e2e"
        ),
    ]
)
