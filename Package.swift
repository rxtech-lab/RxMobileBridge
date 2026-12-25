// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RxMobileBridge",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v26),
        .iOS(.v26),
    ],
    products: [
        .library(name: "RxMobileBridge", targets: ["RxMobileBridge"]),
        .library(name: "RxMobilePairing", targets: ["RxMobilePairing"]),
        .library(name: "RxMobilePairingUI", targets: ["RxMobilePairingUI"]),
        .library(name: "RxMobileAgentChat", targets: ["RxMobileAgentChat"]),
        .library(name: "RxMobileAgentChatUI", targets: ["RxMobileAgentChatUI"]),
        .library(name: "RxMobileVoice", targets: ["RxMobileVoice"]),
        .library(name: "RxMobileVoiceUI", targets: ["RxMobileVoiceUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/stasel/WebRTC", exact: "156.0.0"),
    ],
    targets: [
        .target(
            name: "RxMobilePairing",
            path: "Sources/RxMobilePairing"
        ),
        .target(
            name: "RxMobilePairingUI",
            dependencies: ["RxMobilePairing"],
            path: "Sources/RxMobilePairingUI"
        ),
        .target(
            name: "RxMobileAgentChat",
            dependencies: ["RxMobilePairing"],
            path: "Sources/RxMobileAgentChat"
        ),
        .target(
            name: "RxMobileAgentChatUI",
            dependencies: ["RxMobileAgentChat", "RxMobilePairingUI"],
            path: "Sources/RxMobileAgentChatUI"
        ),
        .target(
            name: "RxMobileVoiceAudioDevice",
            dependencies: [
                .product(name: "WebRTC", package: "WebRTC"),
            ],
            path: "Sources/RxMobileVoiceAudioDevice",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreAudio", .when(platforms: [.macOS])),
                .linkedFramework("AudioToolbox", .when(platforms: [.macOS])),
            ]
        ),
        .target(
            name: "RxMobileVoice",
            dependencies: [
                "RxMobilePairing",
                "RxMobileVoiceAudioDevice",
                .product(name: "WebRTC", package: "WebRTC"),
            ],
            path: "Sources/RxMobileVoice"
        ),
        .target(
            name: "RxMobileVoiceUI",
            dependencies: ["RxMobileVoice"],
            path: "Sources/RxMobileVoiceUI"
        ),
        .target(
            name: "RxMobileBridge",
            dependencies: [
                "RxMobilePairing",
                "RxMobilePairingUI",
                "RxMobileAgentChat",
                "RxMobileAgentChatUI",
                "RxMobileVoice",
                "RxMobileVoiceUI",
            ],
            path: "Sources/RxMobileBridge"
        ),
        .testTarget(
            name: "RxMobilePairingTests",
            dependencies: ["RxMobilePairing"],
            path: "Tests/RxMobilePairingTests"
        ),
        .testTarget(
            name: "RxMobileAgentChatTests",
            dependencies: ["RxMobileAgentChat", "RxMobilePairing"],
            path: "Tests/RxMobileAgentChatTests"
        ),
        .testTarget(
            name: "RxMobileVoiceTests",
            dependencies: ["RxMobileVoice", "RxMobileVoiceUI", "RxMobilePairing"],
            path: "Tests/RxMobileVoiceTests"
        ),
    ]
)
