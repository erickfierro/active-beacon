// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "active-beacon",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "BeaconCore", targets: ["BeaconCore"]),
        .executable(name: "ActiveBeaconApp", targets: ["ActiveBeaconApp"]),
        .executable(name: "active-beacon", targets: ["ActiveBeaconCLI"])
    ],
    targets: [
        .target(
            name: "BeaconCore",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "ActiveBeaconApp",
            dependencies: ["BeaconCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "ActiveBeaconCLI",
            dependencies: ["BeaconCore"]
        ),
        .testTarget(
            name: "BeaconCoreTests",
            dependencies: ["BeaconCore"]
        )
    ]
)
