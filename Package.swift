// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "musicvis",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MusicvisCore", targets: ["MusicvisCore"]),
        .executable(name: "musicvis", targets: ["musicvis"])
    ],
    dependencies: [
        .package(
            url: "https://github.com/ejbills/mediaremote-adapter.git",
            revision: "cf30c4f1af29b5829d859f088f8dbdf12611a046"
        )
    ],
    targets: [
        .target(
            name: "MusicvisCore",
            path: "Sources/MusicvisCore"
        ),
        .executableTarget(
            name: "musicvis",
            dependencies: [
                "MusicvisCore",
                .product(name: "MediaRemoteAdapter", package: "mediaremote-adapter")
            ],
            path: "Sources/MusicvisApp"
        ),
        .testTarget(
            name: "MusicvisCoreTests",
            dependencies: ["MusicvisCore"],
            path: "Tests/MusicvisCoreTests"
        )
    ]
)
