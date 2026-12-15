// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "CopyFileListKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CopyFileListKit", targets: ["CopyFileListKit"]),
    ],
    targets: [
        .target(
            name: "CopyFileListKit",
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
        ),
        .testTarget(
            name: "CopyFileListKitTests",
            dependencies: ["CopyFileListKit"],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
        ),
    ]
)
