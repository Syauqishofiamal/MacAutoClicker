// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacAutoClicker",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "MacAutoClicker", targets: ["MacAutoClicker"])
    ],
    targets: [
        .executableTarget(
            name: "MacAutoClicker",
            path: "Sources/MacAutoClicker",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
