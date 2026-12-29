// swift-tools-version:6.2
import PackageDescription

// Speech models of the iPhone app. Also builds on macOS, so `engine-check` can measure quality on a Mac.
let package = Package(
    name: "MeetingEngine",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [.library(name: "MeetingEngine", targets: ["MeetingEngine"])],
    dependencies: [
        .package(path: "../MeetingCore"),
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.2.0"),
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.3", traits: ["Diarizer"]),   // same version as the Mac app
    ],
    targets: [
        .target(name: "MeetingEngine", dependencies: [
            "MeetingCore",
            .product(name: "WhisperKit", package: "argmax-oss-swift"),
            .product(name: "FluidAudio", package: "FluidAudio"),
        ]),
        .executableTarget(name: "engine-check", dependencies: ["MeetingEngine", "MeetingCore"]),
    ],
    swiftLanguageModes: [.v5]
)
