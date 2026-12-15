// swift-tools-version: 6.4
import PackageDescription

// The engine (CopyFileListKit) has no interface code. AppModels holds what the app's windows show
// and decide, without the windows themselves, so it can be tested from the command line.
let package = Package(
    name: "CopyFileListKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CopyFileListKit", targets: ["CopyFileListKit"]),
        .library(name: "AppModels", targets: ["AppModels"]),
    ],
    targets: [
        .target(
            name: "CopyFileListKit",
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
        ),
        .target(
            name: "AppModels",
            dependencies: ["CopyFileListKit"],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
                .defaultIsolation(MainActor.self),
            ],
        ),
        .testTarget(
            name: "CopyFileListKitTests",
            dependencies: ["CopyFileListKit"],
            // Small videos in formats macOS can read but not write
            resources: [.copy("Fixtures")],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
        ),
        .testTarget(
            name: "AppModelsTests",
            dependencies: ["AppModels", "CopyFileListKit"],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
                .defaultIsolation(MainActor.self),
            ],
        ),
    ]
)
