// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacAppShell",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "MacAppShellCore",
            targets: ["MacAppShellCore"]
        ),
        .library(
            name: "MacAppShell",
            targets: ["MacAppShell"]
        )
    ],
    targets: [
        .target(
            name: "MacAppShellCore",
            path: "Sources/MacAppShellCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "MacAppShell",
            dependencies: ["MacAppShellCore"],
            path: "Sources/MacAppShell",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "MacAppShellTests",
            dependencies: ["MacAppShellCore", "MacAppShell"],
            path: "Tests/MacAppShellTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
