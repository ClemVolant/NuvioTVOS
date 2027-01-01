// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RenewalAgent",
    platforms: [.macOS(.v14)],
    products: [.library(name: "RenewalAgent", targets: ["RenewalAgent"])],
    targets: [
        .target(name: "RenewalAgent"),
        .testTarget(name: "RenewalAgentTests", dependencies: ["RenewalAgent"]),
    ]
)
