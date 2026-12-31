// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacFinder",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacFinder", targets: ["MacFinder"])],
    targets: [
        .target(name: "FinderCore"),
        .executableTarget(name: "MacFinder", dependencies: ["FinderCore"]),
        .testTarget(name: "FinderCoreTests", dependencies: ["FinderCore"])
    ]
)
