// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CheerPlanKit",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "CheerPlanKit", targets: ["CheerPlanKit"])],
    targets: [
        .target(name: "CheerPlanKit", resources: [.copy("Example")]),
        .testTarget(name: "CheerPlanKitTests", dependencies: ["CheerPlanKit"])
    ],
    swiftLanguageModes: [.v5]
)
