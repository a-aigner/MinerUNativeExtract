// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MinerUNativeExtract",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MinerUNativeExtractCore",
            targets: ["MinerUNativeExtractCore"]
        ),
        .executable(
            name: "mineru-native-extract",
            targets: ["mineru-native-extract"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/microsoft/onnxruntime-swift-package-manager", from: "1.24.2")
    ],
    targets: [
        .target(
            name: "MinerUNativeExtractCore",
            dependencies: [
                .product(name: "onnxruntime", package: "onnxruntime-swift-package-manager")
            ]
        ),
        .executableTarget(
            name: "mineru-native-extract",
            dependencies: ["MinerUNativeExtractCore"]
        ),
        .testTarget(
            name: "MinerUNativeExtractCoreTests",
            dependencies: ["MinerUNativeExtractCore"]
        )
    ]
)
