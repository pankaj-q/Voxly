// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Voxly",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "Voxly", targets: ["Voxly"])
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "0.18.0"),
        .package(url: "https://github.com/PostHog/posthog-ios.git", from: "4.0.0")
    ],
    targets: [
        .target(
            name: "VoxlyCore",
            dependencies: [
                "WhisperKit",
                .product(name: "PostHog", package: "posthog-ios")
            ],
            path: "Sources/Voxly",
            resources: [
                .copy("Resources")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "Voxly",
            dependencies: [
                "VoxlyCore"
            ],
            path: "Sources/VoxlyApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "VoxlySelfTest",
            dependencies: [
                "VoxlyCore"
            ],
            path: "Sources/VoxlySelfTest",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
