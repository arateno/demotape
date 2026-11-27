// swift-tools-version: 5.9
// Pure-Swift core of DEMOTAPE. Foundation only, so it builds and tests on
// Linux (`swift test`) as well as on iOS.
import PackageDescription

let package = Package(
    name: "DemotapeCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "DemotapeCore", targets: ["DemotapeCore"]),
    ],
    targets: [
        .target(name: "DemotapeCore"),
        .testTarget(name: "DemotapeCoreTests", dependencies: ["DemotapeCore"]),
    ]
)
