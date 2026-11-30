// swift-tools-version: 6.2
// 2Displays: turns an iMac into an extended display for a MacBook.
// Swift names cannot start with a digit: the modules are TwoDisplays…; what people see says 2Displays.
// Build outside the project folder (it is synced by iCloud): see scripts/verificar.
import PackageDescription

let package = Package(
    name: "2Displays",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TwoDisplaysKit", targets: ["TwoDisplaysKit"]),
        .executable(name: "2displays-probe", targets: ["2displays-probe"]),
        .executable(name: "TwoDisplaysSender", targets: ["TwoDisplaysSender"]),
        .executable(name: "TwoDisplaysReceiver", targets: ["TwoDisplaysReceiver"]),
    ],
    targets: [
        // Shared by sender (arm64) and receiver (x86_64): protocol, transport, codec, stats.
        .target(name: "TwoDisplaysKit", path: "Sources/TwoDisplaysKit"),

        // Declarations of the private CoreGraphics virtual display API.
        .target(name: "CGVirtualDisplayPrivate", path: "Sources/CGVirtualDisplayPrivate"),

        // What touches the sender's system: virtual display and screen capture.
        .target(
            name: "TwoDisplaysSenderCore",
            dependencies: ["TwoDisplaysKit", "CGVirtualDisplayPrivate"],
            path: "Sources/TwoDisplaysSenderCore"
        ),

        // What touches the receiver's system: Metal (also off screen), the screen mode, the power
        // assertion and the receiver app's service.
        .target(
            name: "TwoDisplaysReceiverCore",
            dependencies: ["TwoDisplaysKit"],
            path: "Sources/TwoDisplaysReceiverCore"
        ),

        // Fictitious frames (code text drawn with CoreText) for the codec probe and the tests.
        // Never the real screen.
        .target(name: "SyntheticFrames", dependencies: ["TwoDisplaysKit"], path: "Sources/SyntheticFrames"),

        // Phase 0 proofs of concept, and the measurements since.
        .executableTarget(
            name: "2displays-probe",
            dependencies: ["TwoDisplaysKit", "TwoDisplaysSenderCore", "TwoDisplaysReceiverCore", "SyntheticFrames"],
            path: "Sources/2displays-probe"
        ),

        // The apps. scripts/empacotar puts each binary into its .app with Resources/<app>/Info.plist
        // and signs it: the sender for the MacBook (arm64), the receiver for the iMac (x86_64).
        .executableTarget(
            name: "TwoDisplaysSender",
            dependencies: ["TwoDisplaysKit", "TwoDisplaysSenderCore"],
            path: "Sources/TwoDisplaysSender"
        ),
        .executableTarget(
            name: "TwoDisplaysReceiver",
            dependencies: ["TwoDisplaysKit", "TwoDisplaysReceiverCore"],
            path: "Sources/TwoDisplaysReceiver"
        ),

        // Simulated services and fictitious data for the tests (never real displays, screens or networks).
        .target(name: "TestSupport", dependencies: ["TwoDisplaysKit", "SyntheticFrames"], path: "testes/apoio"),

        .testTarget(
            name: "UnitTests",
            dependencies: ["TwoDisplaysKit", "TwoDisplaysSenderCore", "TwoDisplaysReceiverCore", "SyntheticFrames", "TestSupport"],
            path: "testes/unidade"
        ),
        .testTarget(
            name: "SecurityTests",
            dependencies: ["TwoDisplaysKit", "TwoDisplaysSenderCore", "TwoDisplaysReceiverCore", "SyntheticFrames", "TestSupport"],
            path: "testes/seguranca"
        ),
        // Runs the built probe as a process: scripts/verificar builds it first, in the same scratch path.
        .testTarget(
            name: "EndToEndTests",
            dependencies: ["TwoDisplaysKit", "TwoDisplaysSenderCore", "TwoDisplaysReceiverCore", "SyntheticFrames", "TestSupport"],
            path: "testes/e2e"
        ),
    ]
)
