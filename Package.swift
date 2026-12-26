// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RESTMac",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "RESTCore"),
        .executableTarget(name: "RESTMac", dependencies: ["RESTCore"]),
        .executableTarget(name: "restcheck", dependencies: ["RESTCore"]),
    ]
)
