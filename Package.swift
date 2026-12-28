// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "QuietWrite",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "QuietWriteCore", targets: ["QuietWriteCore"]),
        .executable(name: "QuietWrite", targets: ["QuietWrite"]),
    ],
    targets: [
        .target(
            name: "QuietWriteCore",
            path: "Sources/QuietWriteCore"
        ),
        .executableTarget(
            name: "QuietWrite",
            dependencies: ["QuietWriteCore"],
            path: "Sources/QuietWrite"
        ),
        .testTarget(
            name: "QuietWriteCoreTests",
            dependencies: ["QuietWriteCore"],
            path: "Tests/QuietWriteCoreTests"
        ),
        .testTarget(
            name: "QuietWriteAppTests",
            dependencies: ["QuietWrite", "QuietWriteCore"],
            path: "Tests/QuietWriteAppTests"
        ),
    ]
)
