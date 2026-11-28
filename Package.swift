// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacMiddle",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(
            name: "MacMiddle",
            path: "Sources/MacMiddle"
        )
    ]
)
