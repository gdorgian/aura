// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StrandAnalytics",
    platforms: [.macOS(.v13), .iOS(.v16), .watchOS(.v10)],
    products: [.library(name: "StrandAnalytics", targets: ["StrandAnalytics"])],
    dependencies: [
        .package(path: "../WhoopProtocol"),
        .package(path: "../WhoopStore"),
    ],
    targets: [
        .target(name: "StrandAnalytics", dependencies: [
            "WhoopProtocol", "WhoopStore",
        ], resources: [
            // The trained weights of `SleepStagerNet`, unchanged from the source (docs/aura/NOTICE-sleep-stage-net.md).
            .process("Resources/SleepStagerNetModel.json"),
            .copy("Resources/ThirdPartyNotices.txt"),
        ]),
        // WhoopStore is declared on the TEST target as well as the library: the Oura respiration
        // scoring-exclusion tests assert on `OuraRespScale` (the seam that keeps the ring's 0x6A rows
        // out of the stager), and a transitively-visible module is not something a test should rely on.
        .testTarget(name: "StrandAnalyticsTests", dependencies: ["StrandAnalytics", "WhoopStore"],
                    resources: [.copy("Resources/sleep-stage-net-parity.json")]),
    ]
)
