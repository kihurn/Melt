// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Melt",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "MeltCore"),
        .executableTarget(name: "MeltApp", dependencies: ["MeltCore"]),
        .testTarget(name: "MeltCoreTests", dependencies: ["MeltCore"]),
        .testTarget(name: "MeltAppTests", dependencies: ["MeltApp"])
    ],
    swiftLanguageModes: [.v5]
)
