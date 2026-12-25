// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Brightop",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "BrightopCore"),
        .executableTarget(name: "Brightop", dependencies: ["BrightopCore"]),
        .executableTarget(name: "BrightopFanHelper", dependencies: ["BrightopCore"]),
        // A plain program, because XCTest does not come with the Command Line Tools.
        .executableTarget(name: "BrightopChecks", dependencies: ["BrightopCore"]),
    ]
)
