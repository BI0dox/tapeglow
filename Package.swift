// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "VHSDigitalisierer",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "VHSKern"),
        .executableTarget(name: "VHSDigitalisierer", dependencies: ["VHSKern"]),
        .testTarget(name: "VHSKernTests", dependencies: ["VHSKern"]),
        .testTarget(name: "AppTests", dependencies: ["VHSDigitalisierer", "VHSKern"]),
    ]
)
