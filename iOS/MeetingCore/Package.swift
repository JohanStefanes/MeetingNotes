// swift-tools-version:6.2
import PackageDescription

// Pure logic of the iPhone app (no models, no UI), so it builds and tests anywhere: `swift test`.
let package = Package(
    name: "MeetingCore",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [.library(name: "MeetingCore", targets: ["MeetingCore"])],
    targets: [
        .target(name: "MeetingCore"),
        .testTarget(name: "MeetingCoreTests", dependencies: ["MeetingCore"]),
    ]
)
