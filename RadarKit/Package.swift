// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RadarKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "RadarKit", targets: ["RadarKit"])],
    targets: [
        .target(name: "RadarKit", resources: [.copy("Resources/Emotes.json")]),
        .executableTarget(name: "radar-probe", dependencies: ["RadarKit"]),
        .testTarget(name: "RadarKitTests", dependencies: ["RadarKit"]),
    ]
)
