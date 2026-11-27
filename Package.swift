// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Timewick",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "Timewick", targets: ["Timewick"])],
    targets: [
        .target(name: "TimewickCore"),
        .executableTarget(name: "Timewick", dependencies: ["TimewickCore"]),
        .testTarget(name: "TimewickCoreTests", dependencies: ["TimewickCore"]),
        .testTarget(name: "TimewickAppTests", dependencies: ["Timewick", "TimewickCore"])
    ]
)
