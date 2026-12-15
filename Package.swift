// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "SwiftEdgeTTS",
    platforms: [
        .macOS(.v12),
        .iOS(.v15)
    ],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(
            name: "SwiftEdgeTTS",
            targets: ["SwiftEdgeTTS"]),
        .executable(name: "edge-speak", targets: ["EdgeSpeak"]),
    ],
    dependencies: [
        // Dependencies declare other packages that this package depends on.
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "SwiftEdgeTTS",
            dependencies: []),
        .executableTarget(name: "EdgeSpeak", dependencies: ["SwiftEdgeTTS"]),
        .testTarget(name: "EdgeSpeakTests", dependencies: ["EdgeSpeak"], resources: [.copy("Fixtures")]),
        .testTarget(
            name: "SwiftEdgeTTSTests",
            dependencies: ["SwiftEdgeTTS"]
        ),
    ]
)

