// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "mTaskManager",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "ProcMetrics"),
        .target(name: "TaskCore", dependencies: ["ProcMetrics"]),
        .executableTarget(name: "mTaskManager", dependencies: ["TaskCore"]),
        .testTarget(name: "TaskCoreTests", dependencies: ["TaskCore"]),
        .testTarget(name: "mTaskManagerTests", dependencies: ["mTaskManager"])
    ]
)
