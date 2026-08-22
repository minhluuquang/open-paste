// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OpenPasteCore",
    platforms: [
        .macOS(.v15),
        .iOS(.v17)
    ],
    products: [
        .library(name: "OpenPasteCore", targets: ["OpenPasteCore"])
    ],
    targets: [
        .target(name: "OpenPasteCore"),
        .testTarget(
            name: "OpenPasteCoreTests",
            dependencies: ["OpenPasteCore"]
        )
    ]
)
