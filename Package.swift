// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TelemetryCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "TelemetryCore", targets: ["TelemetryCore"]),
        .executable(name: "pc2replay", targets: ["pc2replay"]),
    ],
    targets: [
        .target(name: "TelemetryCore"),
        .executableTarget(
            name: "pc2replay",
            dependencies: ["TelemetryCore"]
        ),
        .testTarget(
            name: "TelemetryCoreTests",
            dependencies: ["TelemetryCore"],
            resources: [
                .copy("Fixtures"),
            ]
        ),
    ]
)
