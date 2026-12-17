// swift-tools-version: 6.2.3
import PackageDescription

let package = Package(
    name: "AirframeMCP",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "airframe-mcp", targets: ["AirframeMCP"])],
    dependencies: [
        .package(path: "../../packages/AirframeProtocol"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "1.0.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.65.0"),
    ],
    targets: [
        .executableTarget(name: "AirframeMCP", dependencies: [
            .product(name: "AirframeProtocol", package: "AirframeProtocol"),
            .product(name: "MCP", package: "swift-sdk"),
            .product(name: "NIOCore", package: "swift-nio"),
            .product(name: "NIOPosix", package: "swift-nio"),
            .product(name: "NIOHTTP1", package: "swift-nio"),
        ]),
        .testTarget(name: "AirframeMCPTests", dependencies: [
            "AirframeMCP",
            .product(name: "MCP", package: "swift-sdk"),
            .product(name: "AirframeProtocol", package: "AirframeProtocol"),
        ]),
    ]
)
