// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OpenPasteMacOS",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "OpenPaste", targets: ["OpenPaste"])
    ],
    dependencies: [
        .package(path: "../OpenPasteCore")
    ],
    targets: [
        .executableTarget(
            name: "OpenPaste",
            dependencies: ["OpenPasteCore"],
            path: "OpenPaste/Sources"
        ),
        .testTarget(
            name: "OpenPasteTests",
            dependencies: ["OpenPaste"],
            path: "OpenPaste/Tests"
        )
    ]
)
