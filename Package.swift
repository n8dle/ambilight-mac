// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Ambilight",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Ambilight",
            path: "Sources/Ambilight"
        )
    ]
)
