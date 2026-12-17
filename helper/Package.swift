// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Sparkle (in-app updates) is linked from the pinned, hash-checked tree that
// scripts/bundle.sh extracts to helper/.sparkle (see scripts/sparkle.sh). Without that
// tree the app builds without an updater (`#if canImport(Sparkle)`), so `swift test`
// and quick builds need no download.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let sparkleDir = root + "/.sparkle"
let hasSparkle = FileManager.default.fileExists(atPath: sparkleDir + "/Sparkle.framework")

let package = Package(
    name: "KiroMeter",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "KiroMeter", targets: ["KiroMeter"]),
    ],
    targets: [
        .target(name: "KiroMeterCore"),
        .executableTarget(
            name: "KiroMeter",
            dependencies: ["KiroMeterCore"],
            swiftSettings: hasSparkle ? [.unsafeFlags(["-F", sparkleDir])] : [],
            linkerSettings: hasSparkle
                ? [
                    .unsafeFlags([
                        "-F", sparkleDir, "-framework", "Sparkle",
                        // Found at run time in the bundle's Contents/Frameworks.
                        "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                    ])
                ] : []),
        .testTarget(name: "KiroMeterCoreTests", dependencies: ["KiroMeterCore"]),
    ]
)
