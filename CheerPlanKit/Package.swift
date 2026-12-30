// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CheerPlanKit",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "CheerPlanKit", targets: ["CheerPlanKit"])],
    targets: [
        // The system library that opens .gz files. It is part of iOS.
        .systemLibrary(name: "CZlib"),
        .target(name: "CheerPlanKit", dependencies: ["CZlib"], resources: [.copy("Example"), .copy("Races")]),
        // Runs on the Mac: makes the file of one race for the race list. See its main.swift.
        .executableTarget(name: "PrepareRace", dependencies: ["CheerPlanKit"]),
        .testTarget(name: "CheerPlanKitTests", dependencies: ["CheerPlanKit"])
    ],
    swiftLanguageModes: [.v5]
)
