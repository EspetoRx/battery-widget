// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BatteryWidget",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "BatteryWidget", targets: ["BatteryWidget"]),
        .library(name: "BatteryWidgetCore", targets: ["BatteryWidgetCore"])
    ],
    targets: [
        .target(
            name: "BatteryWidgetCore"
        ),
        .executableTarget(
            name: "BatteryWidget",
            dependencies: ["BatteryWidgetCore"]
        ),
        .testTarget(
            name: "BatteryWidgetCoreTests",
            dependencies: ["BatteryWidgetCore"]
        )
    ]
)
