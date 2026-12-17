// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AirframeProtocol",
    platforms: [.macOS(.v14)],
    products: [.library(name: "AirframeProtocol", targets: ["AirframeProtocol"])],
    targets: [
        .target(name: "AirframeProtocol"),
        .testTarget(name: "AirframeProtocolTests", dependencies: ["AirframeProtocol"]),
    ]
)
