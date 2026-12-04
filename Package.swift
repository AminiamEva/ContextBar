// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ContextBar",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ContextBar", targets: ["ContextBar"])],
    targets: [
        .target(name: "Geometry", path: "Sources/Geometry"),
        .target(name: "TrackpadInput"),
        .executableTarget(name: "ContextBar", dependencies: ["Geometry", "TrackpadInput"], path: "Sources/App"),
        .testTarget(name: "GeometryTests", dependencies: ["Geometry"]),
        .testTarget(name: "TrackpadInputTests", dependencies: ["TrackpadInput"])
    ]
)
