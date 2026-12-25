// swift-tools-version: 6.0
import PackageDescription

// Biscuit, the companion character: a vector/timeline engine over the authored noop-aura data.
// Original artwork for Aura; see THIRD_PARTY_NOTICES.md.
let package = Package(
    name: "Biscuit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "Biscuit", targets: ["Biscuit"])],
    targets: [
        .target(name: "Biscuit", resources: [.process("Resources")]),
        .testTarget(name: "BiscuitTests", dependencies: ["Biscuit"])
    ]
)
