// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "QuotaPulse",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "QuotaPulseCore", targets: ["QuotaPulseCore"]),
        .executable(name: "QuotaPulse", targets: ["QuotaPulseApp"])
    ],
    targets: [
        .target(
            name: "QuotaPulseCore",
            path: "Sources/QuotaPulseCore"
        ),
        .executableTarget(
            name: "QuotaPulseApp",
            dependencies: ["QuotaPulseCore"],
            path: "Sources/QuotaPulseApp"
        ),
        .testTarget(
            name: "QuotaPulseCoreTests",
            dependencies: ["QuotaPulseCore"],
            path: "Tests/QuotaPulseCoreTests"
        )
    ]
)
