// swift-tools-version: 6.2
// Auraliva's local subset of FrontAM 0.4.10. See README.md for provenance.
import PackageDescription

let package = Package(
    name: "FrontAM",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS("27.0")],
    products: [.library(name: "FrontAMPlayer", targets: ["FrontAMPlayer"])],
    dependencies: [
        .package(url: "https://github.com/kmgcc/melismakit.git",
                 revision: "789f87a938ec155f43f879278bd81441ac66d8bc")
    ],
    targets: [
        .target(name: "FrontAMCore", resources: [.process("Resources")]),
        .target(name: "FrontAMPlayer", dependencies: [
            "FrontAMCore", .product(name: "MelismaControls", package: "melismakit")
        ], resources: [.process("Resources")])
    ],
    swiftLanguageModes: [.v6],
    cxxLanguageStandard: .gnucxx20
)
