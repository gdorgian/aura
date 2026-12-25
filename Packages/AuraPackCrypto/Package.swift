// swift-tools-version: 6.0
import PackageDescription

// The encrypted pack format of Aura's downloads: each public release asset is AES-GCM in
// fixed chunks, and only a build that carries the key opens it. Format code only; the key is never here.
let package = Package(
    name: "AuraPackCrypto",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "AuraPackCrypto", targets: ["AuraPackCrypto"])],
    targets: [
        .target(name: "AuraPackCrypto"),
        .testTarget(name: "AuraPackCryptoTests", dependencies: ["AuraPackCrypto"]),
    ]
)
