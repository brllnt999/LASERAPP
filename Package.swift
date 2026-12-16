// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "LaserDa",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "LaserDa",
            path: "Sources/LaserDa"
        )
    ]
)
