// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BarZen",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/thezensuite/zen-kit.git", exact: "0.2.0")
    ],
    targets: [
        .target(name: "Policy", path: "Sources/Core"),
        .executableTarget(
            name: "BarZen",
            dependencies: [
                "Policy",
                .product(name: "ZenCompatibility", package: "zen-kit"),
                .product(name: "ZenSystem", package: "zen-kit"),
                .product(name: "ZenUI", package: "zen-kit")
            ],
            path: "Sources", exclude: ["Core"], sources: ["App", "Features", "Platform"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "PolicyTests", dependencies: ["Policy"], path: "Tests/CoreTests"),
        .testTarget(name: "SettingsTests", dependencies: [
            "BarZen",
            .product(name: "ZenCompatibility", package: "zen-kit"),
            .product(name: "ZenSnapshots", package: "zen-kit"),
            .product(name: "ZenSystem", package: "zen-kit"),
            .product(name: "ZenUI", package: "zen-kit")
        ])
    ]
)
