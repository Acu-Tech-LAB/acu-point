// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AcuPointKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "AcuPointKit", targets: ["AcuPointKit"])],
    targets: [
        .target(name: "AcuPointKit"),
        .testTarget(name: "AcuPointKitTests", dependencies: ["AcuPointKit"])
    ]
)
