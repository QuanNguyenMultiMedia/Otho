// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Tonal",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Otho", targets: ["Tonal"])],
    targets: [
        .target(name: "TonalCore", path: "Sources/TonalCore"),
        .executableTarget(name: "Tonal", dependencies: ["TonalCore"], path: "Sources/Tonal", exclude: ["Face/Form.metal"]),
        .testTarget(name: "TonalCoreTests", dependencies: ["TonalCore"], path: "Tests/TonalCoreTests"),
    ],
    swiftLanguageModes: [.v5]
)
