// swift-tools-version: 6.0
// Only for `swift test`: the app's logic, without the app. The app itself is Cue.xcodeproj.
import PackageDescription

let package = Package(
    name: "Core",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Core", path: "Shared/Core"),
        .testTarget(name: "CoreTests", dependencies: ["Core"], path: "Tests/CoreTests"),
    ]
)
