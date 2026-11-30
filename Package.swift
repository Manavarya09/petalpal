// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Petalpal",
    platforms: [.macOS("26.0")],
    targets: [
        // Vendored from github.com/Jakubantalik/Libraries.dev @4eb9191 (MIT), patched to build on macOS.
        .target(name: "BotAvatarsKit", path: "Sources/BotAvatarsKit", exclude: ["LICENSE"],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Petalpal", dependencies: ["BotAvatarsKit"], path: "Sources/Petalpal",
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "PetalpalTests", dependencies: ["Petalpal"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
