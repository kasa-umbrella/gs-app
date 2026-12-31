// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "GSKit",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "GSModel", targets: ["GSModel"]),
        .library(name: "GSCapture", targets: ["GSCapture"]),
        .library(name: "GSTraining", targets: ["GSTraining"]),
        .library(name: "GSViewer", targets: ["GSViewer"]),
    ],
    dependencies: [
        .package(url: "https://github.com/scier/MetalSplatter", revision: "464eb37c55d90d7362a79120fdf8b50d4ae03296"),
    ],
    targets: [
        .binaryTarget(
            name: "MsplatCore",
            path: "Frameworks/MsplatCore.xcframework"
        ),
        .target(
            name: "MsplatBridge",
            dependencies: ["MsplatCore"],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("MetalPerformanceShaders"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreGraphics"),
                .linkedLibrary("c++"),
            ]
        ),
        .target(name: "GSModel"),
        .target(name: "GSCapture", dependencies: ["GSModel"]),
        .target(
            name: "GSTraining",
            dependencies: ["GSModel", "GSCapture", "GSViewer", "MsplatBridge"],
            resources: [.copy("Metal")]
        ),
        .target(
            name: "GSViewer",
            dependencies: [
                "GSModel",
                .product(name: "MetalSplatter", package: "MetalSplatter"),
                .product(name: "SplatIO", package: "MetalSplatter"),
            ]
        ),
        .testTarget(name: "GSModelTests", dependencies: ["GSModel"]),
        .testTarget(name: "GSCaptureTests", dependencies: ["GSCapture"]),
        .testTarget(name: "GSViewerTests", dependencies: [
            "GSViewer", "GSCapture", "GSModel",
            .product(name: "MetalSplatter", package: "MetalSplatter"),
            .product(name: "SplatIO", package: "MetalSplatter"),
        ]),
        .testTarget(name: "GSTrainingTests", dependencies: [
            "GSTraining", "GSCapture", "GSModel", "GSViewer",
            .product(name: "SplatIO", package: "MetalSplatter"),
        ]),
    ],
    swiftLanguageModes: [.v6]
)
