// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "LumiLite",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "LumiLiteCore", targets: ["LumiLiteCore"]),
        .executable(name: "LumiLite", targets: ["LumiLite"])
    ],
    targets: [
        .target(
            name: "LumiLiteCore",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("IOKit"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Security"),
                .linkedFramework("WebKit"),
                .linkedFramework("AVFoundation")
            ]
        ),
        .executableTarget(
            name: "LumiLite",
            dependencies: ["LumiLiteCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Security")
            ]
        ),
        .testTarget(
            name: "LumiLiteTests",
            dependencies: ["LumiLiteCore"]
        )
    ]
)
