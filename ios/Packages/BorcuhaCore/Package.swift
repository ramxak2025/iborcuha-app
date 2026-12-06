// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BorcuhaCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "BorcuhaCore", targets: ["BorcuhaCore"])],
    targets: [
        .target(name: "BorcuhaCore"),
        .testTarget(name: "BorcuhaCoreTests", dependencies: ["BorcuhaCore"]),
    ]
)
