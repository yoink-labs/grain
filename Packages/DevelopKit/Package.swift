// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DevelopKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "DevelopCore", targets: ["DevelopCore"]),
        .library(name: "DevelopKit", targets: ["DevelopKit"]),
        .library(name: "CaptureKit", targets: ["CaptureKit"]),
        .executable(name: "look-render", targets: ["look-render"]),
    ],
    targets: [
        // Pure Swift colour science, looks, recipes and cube baking. No Core Image.
        .target(name: "DevelopCore"),
        // Core Image development pipeline shared by the app, extensions and the CLI harness.
        .target(name: "DevelopKit", dependencies: ["DevelopCore"]),
        // Capture abstraction (real + mock sources) and the on-device photo library.
        .target(name: "CaptureKit", dependencies: ["DevelopCore", "DevelopKit"]),
        // macOS harness: render looks on fixtures, contact sheets, regression checks.
        .executableTarget(name: "look-render", dependencies: ["DevelopCore", "DevelopKit"]),
        .testTarget(name: "DevelopCoreTests", dependencies: ["DevelopCore"]),
        .testTarget(name: "DevelopKitTests", dependencies: ["DevelopKit", "CaptureKit"]),
    ],
    swiftLanguageModes: [.v6]
)
