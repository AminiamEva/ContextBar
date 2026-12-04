// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ContextBar",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ContextBar", targets: ["ContextBar"])],
    targets: [
        .target(name: "Geometry", path: "Sources/Geometry"),
        .executableTarget(name: "ContextBar", dependencies: ["Geometry"], path: "Sources/App"),
        .testTarget(name: "GeometryTests", dependencies: ["Geometry"])
    ]
)
