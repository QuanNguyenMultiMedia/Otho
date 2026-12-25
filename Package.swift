// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Tonal",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Otho", targets: ["Tonal"])],
    targets: [
        .target(name: "TonalCore", path: "Sources/TonalCore"),
        // Apart from TonalCore, which the iPhone app compiles whole.
        .target(name: "MicCore", dependencies: ["TonalCore"], path: "Sources/MicCore"),
        .executableTarget(name: "Tonal", dependencies: ["TonalCore", "MicCore"], path: "Sources/Tonal", exclude: ["Face/Form.metal"]),
        .testTarget(name: "TonalCoreTests", dependencies: ["TonalCore"], path: "Tests/TonalCoreTests"),
        .testTarget(name: "MicCoreTests", dependencies: ["MicCore"], path: "Tests/MicCoreTests"),
    ],
    swiftLanguageModes: [.v5]
)
