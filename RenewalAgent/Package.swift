// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RenewalAgent",
    platforms: [.macOS(.v14)],
    products: [.library(name: "RenewalAgent", targets: ["RenewalAgent"])],
    targets: [
        .systemLibrary(name: "CSQLite", pkgConfig: "sqlite3"),
        .target(name: "RenewalAgent", dependencies: ["CSQLite"]),
        .testTarget(name: "RenewalAgentTests", dependencies: ["RenewalAgent"]),
    ]
)
