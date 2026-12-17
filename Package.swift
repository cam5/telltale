// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "telltale",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "telltale", targets: ["telltale"])],
    dependencies: [
        // Apache-2.0. Runs Parakeet TDT 0.6B v3 from a model folder on disk (TEL-22).
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.5"),
    ],
    targets: [
        // Logic the tests can reach: raw events -> ledger, ledger -> overlay.ass, the audio append, timers. No capture.
        .target(name: "TelltaleCore"),
        // The recorder, its clock and its manifest: one copy, used by the CLI and by Telltale.app.
        .target(name: "TelltaleRecorder", dependencies: ["TelltaleCore"]),
        // Parakeet v3 from a model folder, through FluidAudio. Kept apart so TelltaleCore does not link it.
        .target(name: "TelltaleParakeet", dependencies: ["TelltaleCore", .product(name: "FluidAudio", package: "FluidAudio")]),
        // CLI: `telltale record` and `telltale overlay`.
        .executableTarget(name: "telltale", dependencies: ["TelltaleCore", "TelltaleRecorder", "TelltaleParakeet"]),
        // Telltale.app: assembled and signed by scripts/build-app.sh. Shows the four permissions, and the menu bar recording controls.
        .executableTarget(name: "TelltaleApp", dependencies: ["TelltaleCore", "TelltaleRecorder", "TelltaleParakeet"]),
        // Test fixtures for the M1 overlay check; not part of the product.
        .executableTarget(name: "synth", dependencies: ["TelltaleCore"]),
        .executableTarget(name: "overlaycheck"),
        // Times the accessibility reads against an unseen window of its own; not part of the product.
        .executableTarget(name: "axprobe", dependencies: ["TelltaleCore"]),
        // Drives Calculator for the target test session; not part of the product.
        .executableTarget(name: "axsession", dependencies: ["TelltaleCore"]),
        .testTarget(name: "TelltaleCoreTests", dependencies: ["TelltaleCore", "TelltaleRecorder", "TelltaleParakeet"]),
    ],
    swiftLanguageModes: [.v5]
)
