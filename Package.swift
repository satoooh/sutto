// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sutto",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SuttoCore", targets: ["SuttoCore"]),
        .executable(name: "Sutto", targets: ["SuttoApp"]),
        .executable(name: "SuttoQuickLook", targets: ["SuttoQuickLook"]),
        .executable(name: "SuttoBench", targets: ["SuttoBench"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: [
        .target(
            name: "CMD4C",
            path: "Sources/CMD4C",
            sources: [
                "md4c.c",
                "entity.c",
                "sutto_md4c.c"
            ],
            publicHeadersPath: "include",
            cSettings: [
                .define("MD4C_USE_UTF8")
            ]
        ),
        .target(
            name: "SuttoCore",
            dependencies: ["CMD4C"],
            path: "Sources/SuttoCore"
        ),
        .executableTarget(
            name: "SuttoApp",
            dependencies: [
                "SuttoCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/SuttoApp"
        ),
        .executableTarget(
            name: "SuttoQuickLook",
            dependencies: ["SuttoCore"],
            path: "Sources/SuttoQuickLook",
            swiftSettings: [
                .unsafeFlags(["-application-extension"])
            ],
            linkerSettings: [
                .linkedFramework("QuickLookUI"),
                .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])
            ]
        ),
        .executableTarget(
            name: "SuttoBench",
            dependencies: ["SuttoCore", "CMD4C"],
            path: "Sources/SuttoBench"
        ),
        .testTarget(
            name: "SuttoCoreTests",
            dependencies: ["SuttoCore"],
            path: "Tests/SuttoCoreTests"
        )
    ]
)
