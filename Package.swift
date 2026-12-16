// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NotchBox",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "NotchBox", targets: ["NotchBox"])
    ],
    targets: [
        .executableTarget(
            name: "NotchBox",
            dependencies: ["NotchBoxCore"],
            path: "Sources/NotchBoxApp"
        ),
        .executableTarget(
            name: "NotchBoxSnap",
            dependencies: ["NotchBoxCore"],
            path: "Sources/NotchBoxSnap"
        ),
        .target(
            name: "NotchBoxCore",
            path: "Sources/NotchBoxCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVFAudio"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Vision"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Quartz"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("EventKit"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("Network"),
                .linkedFramework("Carbon"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "NotchBoxTests",
            dependencies: ["NotchBoxCore"],
            path: "Tests/NotchBoxTests"
        )
    ]
)
