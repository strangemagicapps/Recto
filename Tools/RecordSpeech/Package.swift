// swift-tools-version: 6.3

import PackageDescription

// This is a separate package, so that apps that use Recto do not build it.
let package = Package(
    name: "RecordSpeech",
    platforms: [.macOS(.v26)],
    dependencies: [.package(name: "Recto", path: "../..")],
    targets: [
        .executableTarget(name: "record-speech", dependencies: ["Recto"]),
    ],
    swiftLanguageModes: [.v6]
)
