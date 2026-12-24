// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "snip",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../notch-kit")
    ],
    targets: [
        .executableTarget(
            name: "snip",
            dependencies: [
                .product(name: "NotchKit", package: "notch-kit")
            ],
            path: ".",
            exclude: [
                "AppIcon.icns",
                "LICENSE",
                "README.md",
                "assets",
                "build",
                "build.sh",
                "entitlements.plist",
                "icon.svg",
                "make-icon.swift",
                "tests"
            ],
            sources: ["main.swift"]
        )
    ]
)
