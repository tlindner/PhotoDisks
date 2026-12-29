// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PhotoDisks",
    platforms: [.macOS(.v14)],
    products: [.library(name: "PhotoDisksCore", targets: ["PhotoDisksCore"])],
    targets: [
        .target(name: "PhotoDisksCore"),
        .executableTarget(name: "PhotoDisks", dependencies: ["PhotoDisksCore"]),
        .testTarget(name: "PhotoDisksCoreTests", dependencies: ["PhotoDisksCore"],
                    resources: [.copy("Fixtures")]),
    ]
)
