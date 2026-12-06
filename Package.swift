// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LidAwake",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .target(
            name: "LidAwakeShared",
            path: "Sources/LidAwakeShared"
        ),
        .target(
            name: "LidAwakeCore",
            dependencies: ["LidAwakeShared"],
            path: "Sources/LidAwakeCore"
        ),
        .target(
            name: "LidAwakeHelperKit",
            dependencies: ["LidAwakeShared"],
            path: "Sources/LidAwakeHelperKit"
        ),
        .executableTarget(
            name: "LidAwake",
            dependencies: ["LidAwakeCore", "LidAwakeShared"],
            path: "Sources/LidAwake"
        ),
        .executableTarget(
            name: "LidAwakeHelper",
            dependencies: ["LidAwakeHelperKit", "LidAwakeShared"],
            path: "Sources/LidAwakeHelper"
        ),
        // The root tool, installed by the setup step and run through sudo.
        .executableTarget(
            name: "LidAwakePower",
            dependencies: ["LidAwakeShared"],
            path: "Sources/LidAwakePower"
        ),
        .target(
            name: "LidAwakeCLIKit",
            dependencies: ["LidAwakeShared"],
            path: "Sources/LidAwakeCLIKit"
        ),
        // The dead-awake command line tool, which talks to the running app.
        .executableTarget(
            name: "LidAwakeCLI",
            dependencies: ["LidAwakeCLIKit"],
            path: "Sources/LidAwakeCLI"
        ),
        .testTarget(
            name: "LidAwakeCoreTests",
            dependencies: ["LidAwakeCore"],
            path: "Tests/LidAwakeCoreTests"
        ),
        .testTarget(
            name: "LidAwakeHelperKitTests",
            dependencies: ["LidAwakeHelperKit"],
            path: "Tests/LidAwakeHelperKitTests"
        ),
        .testTarget(
            name: "LidAwakeCLIKitTests",
            dependencies: ["LidAwakeCLIKit", "LidAwakeShared"],
            path: "Tests/LidAwakeCLIKitTests"
        ),
        .testTarget(
            name: "LidAwakeSharedTests",
            dependencies: ["LidAwakeShared"],
            path: "Tests/LidAwakeSharedTests"
        )
    ]
)
