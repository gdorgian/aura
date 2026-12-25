// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StrandTraining",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "StrandTraining", targets: ["StrandTraining"])],
    targets: [
        .target(
            name: "StrandTraining",
            // The shipped offline exercise catalogue (MIT data, no media — see BundledExerciseCatalog).
            resources: [.process("Resources")],
            swiftSettings: [.unsafeFlags(["-O"])]),
        .testTarget(name: "StrandTrainingTests", dependencies: ["StrandTraining"]),
    ]
)
