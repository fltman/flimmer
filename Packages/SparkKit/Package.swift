// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "SparkKit",
    // Swedish is the source language of the string catalog (Resources/Localizable.xcstrings); English beside it.
    defaultLocalization: "sv",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "SparkKit", targets: ["SparkKit"]),
    ],
    targets: [
        .target(
            name: "SparkKit",
            resources: [.process("Resources")],
            swiftSettings: [.defaultIsolation(nil)]
        ),
        // The tests' main watchdog (Tests/MainWatchdog/MainWatchdog.c): off unless
        // FLIMMER_MAIN_WATCHDOG=1, then it logs every stretch the main thread does not answer.
        // Its constructor also runs the test host's warm-up (TestHostWarmUp.c), always.
        .target(name: "MainWatchdog", path: "Tests/MainWatchdog"),
        .testTarget(
            name: "SparkKitTests",
            dependencies: ["SparkKit", "MainWatchdog"],
            // Shared with the server's tests (videoproducer server/test/fixtures).
            resources: [.copy("Fixtures")]
        ),
    ]
)
