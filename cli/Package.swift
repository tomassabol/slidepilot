// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SlidePilot",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "slidepilot", targets: ["SlidePilot"])],
    targets: [
        .executableTarget(name: "SlidePilot", linkerSettings: [
            .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                          "-Xlinker", "__info_plist", "-Xlinker", "Microphone.plist"])
        ]),
        .testTarget(name: "SlidePilotTests", dependencies: ["SlidePilot"])
    ]
)
