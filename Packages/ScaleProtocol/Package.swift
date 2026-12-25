// swift-tools-version: 6.0
import PackageDescription

// Smart-scale BLE and body-composition package. Mirrors Packages/PolarProtocol: a pure value-type
// library (zero CoreBluetooth) plus a test target. The live CoreBluetooth listener that feeds it is an
// app-target follow-up, so this builds and tests with no scale.
let package = Package(
    name: "ScaleProtocol",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "ScaleProtocol", targets: ["ScaleProtocol"]),
    ],
    targets: [
        .target(
            name: "ScaleProtocol"
        ),
        .testTarget(
            name: "ScaleProtocolTests",
            dependencies: ["ScaleProtocol"],
            resources: [.copy("Vectors")]
        ),
    ]
)
