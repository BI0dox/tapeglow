// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "VHSDigitalisierer",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        .target(name: "VHSKern"),
        .executableTarget(name: "VHSDigitalisierer", dependencies: ["VHSKern", .product(name: "Sparkle", package: "Sparkle")]),
        .testTarget(name: "VHSKernTests", dependencies: ["VHSKern"]),
        .testTarget(name: "AppTests", dependencies: ["VHSDigitalisierer", "VHSKern"]),
    ]
)
