// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RallyCore",
    platforms: [
        // iOS 26+ / macOS 26+: ciljamo samo nove OS-ove, pa smijemo koristiti
        // moderne API-je (RotationCoordinator, Observatable, strogi concurrency).
        .macOS("26.0"),
        .iOS("26.0")
    ],
    products: [
        .library(name: "RallyCore", targets: ["RallyCore"]),
        .executable(name: "rallyctl", targets: ["rallyctl"])
    ],
    targets: [
        // Platform-neutralno jezgro: sva logika živi ovdje i testira se
        // `swift test` na macOS-u, bez uređaja i bez simulatora.
        .target(
            name: "RallyCore",
            path: "Sources/RallyCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // CLI harness: offline analiza snimke, za verifikaciju na pravim
        // klipovima bez iPhonea u ruci.
        .executableTarget(
            name: "rallyctl",
            dependencies: ["RallyCore"],
            path: "Sources/rallyctl",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "RallyCoreTests",
            dependencies: ["RallyCore"],
            path: "Tests/RallyCoreTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
