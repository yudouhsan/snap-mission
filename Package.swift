// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SnapMission",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "SnapMission",
            path: "Sources/SnapMission",
            linkerSettings: [
                .linkedFramework("Carbon")
            ]
        )
    ]
)
