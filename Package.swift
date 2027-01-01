// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Polykit",
    platforms: [.macOS("15.4")],
    targets: [.executableTarget(name: "Polykit")]
)
