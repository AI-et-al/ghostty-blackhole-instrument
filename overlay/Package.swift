// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BlackholeOverlay",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "BlackholeOverlay",
            path: "Sources/BlackholeOverlay",
            // OpenGL is deprecated on macOS; every call would warn.
            swiftSettings: [.unsafeFlags(["-suppress-warnings"])]
        )
    ]
)
