// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Faro",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "Faro", targets: ["Faro"])
    ],
    targets: [
        .executableTarget(
            name: "Faro",
            path: "Sources/Faro"
        ),
        .testTarget(
            name: "FaroTests",
            dependencies: ["Faro"],
            path: "Tests/FaroTests"
        )
    ],
    // Swift 6 tools for the macOS 15 platform; the code still builds in
    // Swift 5 mode.
    swiftLanguageModes: [.v5]
)

