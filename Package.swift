// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Equalizer",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Equalizer"),
        .testTarget(name: "EqualizerTests", dependencies: ["Equalizer"]),
    ],
    swiftLanguageModes: [.v5]
)
