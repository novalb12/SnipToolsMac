// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SnipToolsMac",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "SnipToolsMac",
            path: "src"
        ),
        .testTarget(
            name: "SnipToolsMacTests",
            dependencies: ["SnipToolsMac"],
            path: "tests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
