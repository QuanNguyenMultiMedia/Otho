// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Tonal",
    platforms: [.macOS(.v15)],
    targets: [.executableTarget(name: "Tonal", path: "Sources/Tonal")],
    swiftLanguageModes: [.v5]
)
