// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "telltale",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "telltale", targets: ["telltale"])],
    targets: [
        // Logic the tests can reach: raw events -> ledger, ledger -> overlay.ass, the audio append, timers. No capture.
        .target(name: "TelltaleCore"),
        // CLI: `telltale record` and `telltale overlay`.
        .executableTarget(name: "telltale", dependencies: ["TelltaleCore"]),
        // Test fixtures for the M1 overlay check; not part of the product.
        .executableTarget(name: "synth", dependencies: ["TelltaleCore"]),
        .executableTarget(name: "overlaycheck"),
        // Times the accessibility reads against an unseen window of its own; not part of the product.
        .executableTarget(name: "axprobe", dependencies: ["TelltaleCore"]),
        // Drives Calculator for the target test session; not part of the product.
        .executableTarget(name: "axsession", dependencies: ["TelltaleCore"]),
        .testTarget(name: "TelltaleCoreTests", dependencies: ["TelltaleCore"]),
    ],
    swiftLanguageModes: [.v5]
)
