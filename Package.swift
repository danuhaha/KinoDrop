// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "KinoDrop",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "KinoDrop", targets: ["KinoDrop"])
    ],
    targets: [
        .executableTarget(
            name: "KinoDrop",
            path: "Sources/KinoDrop"
        )
    ]
)
