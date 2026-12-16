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
        .testTarget(name: "TelltaleCoreTests", dependencies: ["TelltaleCore"]),
    ],
    swiftLanguageModes: [.v5]
)
