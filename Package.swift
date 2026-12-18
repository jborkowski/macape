// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "macape",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "MacapeCore", targets: ["MacapeCore"]),
        .executable(name: "Macape", targets: ["Macape"])
    ],
    targets: [
        .target(name: "MacapeCore", path: "Sources/MacapeCore"),
        .executableTarget(name: "Macape", dependencies: ["MacapeCore"], path: "Sources/Macape"),
        .testTarget(name: "MacapeCoreTests", dependencies: ["MacapeCore"], path: "Tests/MacapeCoreTests")
    ]
)
