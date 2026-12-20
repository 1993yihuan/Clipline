// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Tendedero",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Tendedero", targets: ["Tendedero"])
    ],
    targets: [
        // Resources holds the translations. scripts/build-app.sh copies them
        // into the app, so SwiftPM leaves them alone.
        .target(
            name: "TendederoCore",
            path: "Sources/Tendedero",
            exclude: ["Resources"]
        ),
        .executableTarget(
            name: "Tendedero",
            dependencies: ["TendederoCore"],
            path: "Sources/TendederoApp"
        ),
        .executableTarget(
            name: "InboxChecks",
            dependencies: ["TendederoCore"],
            path: "Tests/InboxSettings"
        ),
        .executableTarget(
            name: "RevealChecks",
            dependencies: ["TendederoCore"],
            path: "Tests/RevealArea"
        ),
        .executableTarget(
            name: "SelectionChecks",
            dependencies: ["TendederoCore"],
            path: "Tests/Selection"
        ),
        .executableTarget(
            name: "SettingsChecks",
            dependencies: ["TendederoCore"],
            path: "Tests/Settings"
        ),
        .executableTarget(
            name: "UpdateChecks",
            dependencies: ["TendederoCore"],
            path: "Tests/Update"
        ),
        .executableTarget(
            name: "ReorderChecks",
            dependencies: ["TendederoCore"],
            path: "Tests/Reorder"
        ),
        .executableTarget(
            name: "MotionChecks",
            dependencies: ["TendederoCore"],
            path: "Tests/Motion"
        ),
        .executableTarget(
            name: "InstallChecks",
            dependencies: ["TendederoCore"],
            path: "Tests/Install"
        ),
        .executableTarget(
            name: "ClipboardChecks",
            dependencies: ["TendederoCore"],
            path: "Tests/Clipboard"
        ),
        .executableTarget(
            name: "FileChecks",
            dependencies: ["TendederoCore"],
            path: "Tests/Files"
        ),
        .executableTarget(
            name: "DropChecks",
            dependencies: ["TendederoCore"],
            path: "Tests/Drop"
        ),
        .executableTarget(
            name: "PerfBench",
            dependencies: ["TendederoCore"],
            path: "Tests/PerfBench"
        ),
    ]
)
