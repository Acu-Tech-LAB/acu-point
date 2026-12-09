// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AcuEchoKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "AcuEchoKit", targets: ["AcuEchoKit"])],
    targets: [
        .target(name: "AcuEchoKit"),
        .testTarget(name: "AcuEchoKitTests", dependencies: ["AcuEchoKit"])
    ]
)
