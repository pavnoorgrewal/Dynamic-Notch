// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DynamicNotch",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "DynamicNotch", targets: ["Cove"])],
    targets: [
        .executableTarget(name: "Cove"),
        .testTarget(name: "CoveTests", dependencies: ["Cove"])
    ]
)
