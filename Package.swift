// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ContextBar",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ContextBar", targets: ["ContextBar"])],
    targets: [.executableTarget(name: "ContextBar", path: "Sources/App")]
)
