// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "fmctl",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(name: "fmctl", targets: ["fmctl"]),
        .library(name: "FMCore", targets: ["FMCore"]),
    ],
    targets: [
        .target(
            name: "FMCore",
            path: "Sources/FMCore"
        ),
        .executableTarget(
            name: "fmctl",
            dependencies: ["FMCore"],
            path: "Sources/fmctl"
        ),
        .testTarget(
            name: "FMCoreTests",
            dependencies: ["FMCore"],
            path: "Tests/FMCoreTests"
        ),
    ]
)
