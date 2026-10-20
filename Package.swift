// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Glass",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "GlassCore"),
        .executableTarget(
            name: "Glass",
            dependencies: ["GlassCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "GlassCoreTests", dependencies: ["GlassCore"], resources: [.copy("Fixtures")]),
    ]
)
