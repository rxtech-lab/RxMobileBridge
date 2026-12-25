// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RxMobileBridgeExamples",
    platforms: [
        .macOS(.v26),
        .iOS(.v26),
    ],
    products: [
        .library(name: "RxMobileBridgeExamples", targets: ["RxMobileBridgeExamples"]),
    ],
    dependencies: [
        .package(path: ".."),
    ],
    targets: [
        .target(
            name: "RxMobileBridgeExamples",
            dependencies: [
                .product(name: "RxMobileBridge", package: "RxMobileBridge"),
            ],
            path: "Sources/RxMobileBridgeExamples"
        ),
    ]
)
