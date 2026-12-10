// swift-tools-version: 6.0
import Foundation
import PackageDescription

let cliPlist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Support/CLI-Info.plist").path

let package = Package(
    name: "VivoTWS",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "VivoTWSCLI", targets: ["VivoTWSCLI"]),
        .executable(name: "VivoTWSMenu", targets: ["VivoTWSMenu"]),
        .executable(name: "VivoTWSWidget", targets: ["VivoTWSWidget"]),
    ],
    targets: [
        .target(name: "VivoTWSCore"),
        .executableTarget(
            name: "VivoTWSCLI",
            dependencies: ["VivoTWSCore"],
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                "-Xlinker", "__info_plist", "-Xlinker", cliPlist,
            ])]
        ),
        .target(name: "VivoTWSWidgetData"),
        .executableTarget(name: "VivoTWSMenu", dependencies: ["VivoTWSCore", "VivoTWSWidgetData"]),
        .executableTarget(
            name: "VivoTWSWidget",
            dependencies: ["VivoTWSWidgetData"],
            swiftSettings: [.unsafeFlags(["-application-extension"])],
            // macOS launches WidgetKit extensions through Foundation’s XPC entry point.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]
        ),
        .testTarget(name: "VivoTWSCoreTests", dependencies: ["VivoTWSCore"]),
    ]
)
