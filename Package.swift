// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Calibrador",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "Calibrador", path: "Sources/Calibrador")
    ]
)
