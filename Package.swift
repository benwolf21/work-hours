// swift-tools-version: 5.9
import PackageDescription

let base = "Wolf Harvest/Life, Tools and World Pages"
let package = Package(
    name: "WorkHours", platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "WorkHours", path: "Standalone"),
        .testTarget(name: "WorkHoursTests", dependencies: ["WorkHours"], path: base + "/Tests")
    ]
)
