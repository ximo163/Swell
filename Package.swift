// swift-tools-version:6.0
import PackageDescription

// 只放与界面无关的部分。App 本体由 project.yml（XcodeGen）生成工程，见 docs/development.md。
let package = Package(
    name: "Swell",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SwellCore", targets: ["SwellCore"]),
    ],
    targets: [
        .target(name: "SwellCore", swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]),
        .executableTarget(name: "swell-helper", dependencies: ["SwellCore"]),
        .testTarget(name: "SwellCoreTests", dependencies: ["SwellCore"]),
    ],
    swiftLanguageModes: [.v5]
)
