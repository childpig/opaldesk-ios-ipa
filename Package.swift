// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpalDeskIOS",
    platforms: [
        .iOS(.v16)
    ],
    products: [
        // xtool requires exactly one library product representing the main app.
        .library(name: "OpalDeskIOSApp", targets: ["OpalDeskIOSApp"])
    ],
    targets: [
        .target(
            name: "OpalDeskCore",
            path: "Sources/OpalDeskCore",
            linkerSettings: [
                .linkedFramework("Network"),
                .linkedFramework("Security"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ImageIO"),
                .linkedLibrary("z")
            ]
        ),
        .target(
            name: "OpalDeskIOSApp",
            dependencies: ["OpalDeskCore"],
            path: "Sources/OpalDeskIOSApp"
        ),
        .testTarget(
            name: "OpalDeskCoreIOSTests",
            dependencies: ["OpalDeskCore"],
            path: "Tests/OpalDeskCoreIOSTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
