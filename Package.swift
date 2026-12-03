// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Anvil",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Anvil", targets: ["Anvil"])
    ],
    targets: [
        .executableTarget(
            name: "Anvil",
            path: "Sources/Anvil",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
