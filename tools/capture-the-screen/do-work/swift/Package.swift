// swift-tools-version: 6.0
// capture-the-screen, Swift half: the cheap change detection for screen frames (a luma grid per frame).
// Pure Foundation and CoreGraphics; builds with Command Line Tools only.
import PackageDescription

let package = Package(
    name: "CaptureTheScreen",
    platforms: [.macOS(.v14)],
    products: [.library(name: "CaptureTheScreen", targets: ["CaptureTheScreen"])],
    targets: [
        .target(name: "CaptureTheScreen", swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
