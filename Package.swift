// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "MyBat",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MyBat", targets: ["MyBat"])
    ],
    targets: [
        .target(
            name: "MyBatCore",
            path: "Sources/MyBatCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "MyBat",
            dependencies: ["MyBatCore"],
            path: "Sources/MyBat",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "MyBatVerify",
            dependencies: ["MyBatCore"],
            path: "Sources/MyBatVerify"
        )
    ]
)
