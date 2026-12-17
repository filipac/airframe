// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "aerospace-companion",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../packages/AirframeProtocol")],
    targets: [
        .executableTarget(
            name: "aerospace-companion",
            dependencies: [.product(name: "AirframeProtocol", package: "AirframeProtocol")],
            path: "Sources/AerospaceCompanion"
        ),
        .testTarget(
            name: "CompanionTests",
            dependencies: ["aerospace-companion", .product(name: "AirframeProtocol", package: "AirframeProtocol")]
        )
    ]
)
