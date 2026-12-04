// swift-tools-version: 5.10
import PackageDescription

let strictConcurrencySettings: [SwiftSetting] = [
    .enableUpcomingFeature("StrictConcurrency")
]

let package = Package(
    name: "QuickRoute",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "QuickRouteCore", targets: ["QuickRouteCore"]),
        .library(name: "QuickRouteCapture", targets: ["QuickRouteCapture"]),
        .library(name: "QuickRouteAdapters", targets: ["QuickRouteAdapters"]),
        .executable(name: "QuickRouteApp", targets: ["QuickRouteApp"]),
        .executable(name: "dandrift", targets: ["QuickRouteCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", exact: "1.15.0")
    ],
    targets: [
        .target(
            name: "QuickRouteCore",
            dependencies: [],
            swiftSettings: strictConcurrencySettings
        ),
        .target(
            name: "QuickRouteCapture",
            dependencies: ["QuickRouteCore"],
            swiftSettings: strictConcurrencySettings
        ),
        .target(
            name: "QuickRouteAdapters",
            dependencies: ["QuickRouteCore"],
            swiftSettings: strictConcurrencySettings
        ),
        .executableTarget(
            name: "QuickRouteApp",
            dependencies: [
                "QuickRouteCore",
                "QuickRouteCapture",
                "QuickRouteAdapters",
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts")
            ],
            swiftSettings: strictConcurrencySettings
        ),
        .executableTarget(
            name: "QuickRouteCLI",
            dependencies: [
                "QuickRouteCore"
            ],
            swiftSettings: strictConcurrencySettings
        ),
        .testTarget(
            name: "QuickRouteTests",
            dependencies: [
                "QuickRouteCore",
                "QuickRouteCapture",
                "QuickRouteAdapters"
            ],
            swiftSettings: strictConcurrencySettings
        )
    ]
)
