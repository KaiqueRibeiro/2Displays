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
        .executable(name: "TelaExtraSender", targets: ["TelaExtraSender"]),
        .executable(name: "TelaExtraReceiver", targets: ["TelaExtraReceiver"]),
    ],
    targets: [
        // Shared by sender (arm64) and receiver (x86_64): protocol, transport, codec, stats.
        .target(name: "TelaExtraKit", path: "Sources/TelaExtraKit"),

        // Declarations of the private CoreGraphics virtual display API.
        .target(name: "CGVirtualDisplayPrivate", path: "Sources/CGVirtualDisplayPrivate"),

        // What touches the sender's system: virtual display and screen capture.
        .target(
            name: "TelaExtraSenderCore",
            dependencies: ["TelaExtraKit", "CGVirtualDisplayPrivate"],
            path: "Sources/TelaExtraSenderCore"
        ),

        // What touches the receiver's system: Metal (also off screen), the screen mode, the power assertion.
        .target(
            name: "TelaExtraReceiverCore",
            dependencies: ["TelaExtraKit"],
            path: "Sources/TelaExtraReceiverCore"
        ),

        // Fictitious frames (code text drawn with CoreText) for the codec probe and the tests.
        // Never the real screen.
        .target(name: "SyntheticFrames", dependencies: ["TelaExtraKit"], path: "Sources/SyntheticFrames"),

        // Phase 0 proofs of concept.
        .executableTarget(
            name: "telaextra-probe",
            dependencies: ["TelaExtraKit", "TelaExtraSenderCore", "TelaExtraReceiverCore", "SyntheticFrames"],
            path: "Sources/telaextra-probe"
        ),

        // The apps. scripts/empacotar puts each binary into its .app with Resources/<app>/Info.plist
        // and signs it: the sender for the MacBook (arm64), the receiver for the iMac (x86_64).
        .executableTarget(
            name: "TelaExtraSender",
            dependencies: ["TelaExtraKit", "TelaExtraSenderCore"],
            path: "Sources/TelaExtraSender"
        ),
        .executableTarget(
            name: "TelaExtraReceiver",
            dependencies: ["TelaExtraKit", "TelaExtraReceiverCore"],
            path: "Sources/TelaExtraReceiver"
        ),

        // Simulated services and fictitious data for the tests (never real displays, screens or networks).
        .target(name: "TestSupport", dependencies: ["TelaExtraKit", "SyntheticFrames"], path: "testes/apoio"),

        .testTarget(
            name: "UnitTests",
            dependencies: ["TelaExtraKit", "TelaExtraSenderCore", "TelaExtraReceiverCore", "SyntheticFrames", "TestSupport"],
            path: "testes/unidade"
        ),
        .testTarget(
            name: "SecurityTests",
            dependencies: ["TelaExtraKit", "TelaExtraSenderCore", "TelaExtraReceiverCore", "SyntheticFrames", "TestSupport"],
            path: "testes/seguranca"
        ),
        // Runs the built probe as a process: scripts/verificar builds it first, in the same scratch path.
        .testTarget(
            name: "EndToEndTests",
            dependencies: ["TelaExtraKit", "TelaExtraSenderCore", "TelaExtraReceiverCore", "SyntheticFrames", "TestSupport"],
            path: "testes/e2e"
        ),
    ]
)
