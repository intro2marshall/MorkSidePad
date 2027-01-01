// swift-tools-version:5.9
// MacExtend host. No dependencies: Apple SDKs only.
import PackageDescription

let package = Package(
    name: "MacExtend",
    platforms: [.macOS(.v14)],
    targets: [
        // Declarations for the private CGVirtualDisplay classes (CoreGraphics). Nothing else.
        .target(name: "CGVirtualDisplayPrivate", path: "Sources/CGVirtualDisplayPrivate"),
        .executableTarget(
            name: "macextend",
            dependencies: ["CGVirtualDisplayPrivate"],
            path: "Sources/MacExtend",
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("ApplicationServices"),
            ]
        ),
    ]
)
