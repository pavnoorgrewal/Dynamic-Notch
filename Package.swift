// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Dynamic-Notch",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "DynamicNotch", targets: ["DynamicNotch"])],
    targets: [
        .executableTarget(name: "DynamicNotch", path: "Sources/Dynamic-Notch"),
        .testTarget(name: "DynamicNotchTests", dependencies: ["DynamicNotch"], path: "Tests/Dynamic-NotchTests")
    ]
)
