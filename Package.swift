// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "snip",
    platforms: [.macOS(.v14)],
    dependencies: [
        // shortcut: local sibling notch-kit path breaks standalone CI, switch to a git URL once notch-kit has a remote
        .package(path: "../notch-kit")
    ],
    targets: [
        .target(
            name: "SnipCore",
            dependencies: [
                .product(name: "NotchKit", package: "notch-kit")
            ],
            path: "Sources/SnipCore"
        ),
        .executableTarget(
            name: "snip",
            dependencies: [
                "SnipCore",
                .product(name: "NotchKit", package: "notch-kit")
            ],
            path: "Sources/SnipApp"
        ),
        .testTarget(
            name: "SnipTests",
            dependencies: [
                "SnipCore",
                .product(name: "NotchKit", package: "notch-kit")
            ],
            path: "tests/SnipTests"
        )
    ]
)
