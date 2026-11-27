// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WhisperFlow",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "WhisperFlow", targets: ["WhisperFlow"])
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "0.18.0")
    ],
    targets: [
        .target(
            name: "WhisperFlowCore",
            dependencies: [
                "WhisperKit"
            ],
            path: "Sources/WhisperFlow",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "WhisperFlow",
            dependencies: [
                "WhisperFlowCore"
            ],
            path: "Sources/WhisperFlowApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "WhisperFlowSelfTest",
            dependencies: [
                "WhisperFlowCore"
            ],
            path: "Sources/WhisperFlowSelfTest",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
