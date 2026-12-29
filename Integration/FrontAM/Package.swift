// swift-tools-version: 6.2
// FrontAM 0.4.10 (MIT). Keep the upstream player and navigation target settings.
// SwiftPM revisions match NeoMusic v0.3.4. See README.md for source and notices.
import Foundation
import PackageDescription

let packageBase = URL(filePath: Context.packageDirectory, directoryHint: .isDirectory).resolvingSymlinksInPath()
let lnPopupControllerTargetPrefix = "Vendor/LNPopupController/LNPopupController/"
let lnPopupControllerPrivateStart = URL(
    filePath: "\(lnPopupControllerTargetPrefix)LNPopupController/Private",
    relativeTo: packageBase
)

func lnPopupControllerRelativePath(_ url: URL) -> String {
    var path = url.resolvingSymlinksInPath().path
    path.replace(packageBase.path, with: "")
    path = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    return String(path.dropFirst(lnPopupControllerTargetPrefix.count))
}

var lnPopupControllerCSettings: [PackageDescription.CSetting] = [
    .headerSearchPath(lnPopupControllerRelativePath(lnPopupControllerPrivateStart)),
]
if let enumerator = FileManager.default.enumerator(
    at: lnPopupControllerPrivateStart,
    includingPropertiesForKeys: [.isDirectoryKey],
    options: [.skipsHiddenFiles, .skipsPackageDescendants]
) {
    for case let fileURL as URL in enumerator {
        if (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            lnPopupControllerCSettings.append(.headerSearchPath(lnPopupControllerRelativePath(fileURL)))
        }
    }
}

let package = Package(
    name: "FrontAM",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS("27.0")],
    products: [
        .library(name: "FrontAMCore", targets: ["FrontAMCore"]),
        .library(name: "FrontAMPlayer", targets: ["FrontAMPlayer"]),
        .library(name: "FrontAMPopup", targets: ["FrontAMPopup"]),
        .library(name: "FrontAMNavigation", targets: ["FrontAMNavigation"]),
    ],
    dependencies: [
        .package(url: "https://github.com/LeoNatan/LNSwiftUIUtils.git", revision: "181a95b992f84d99a14c562c86e8ebef3cbcdca9"),
        .package(url: "https://github.com/LeoNatan/LNSystemMarqueeLabel", revision: "a87c80c36e8cc84f05a691da33c838a8e93015f6"),
        .package(url: "https://github.com/kmgcc/melismakit.git", revision: "a8313e30cb41cde2d37487edbbe121c6defaf6fc"),
    ],
    targets: [
        .target(
            name: "LNPopupController-ObjC",
            dependencies: [
                .product(name: "LNSystemMarqueeLabel", package: "LNSystemMarqueeLabel"),
            ],
            path: "Vendor/LNPopupController/LNPopupController",
            exclude: ["Info.plist", "LNPopupController/Private/Swift"],
            publicHeadersPath: "include",
            cSettings: lnPopupControllerCSettings
        ),
        .target(
            name: "LNPopupController-SwiftPrivate",
            dependencies: ["LNPopupController-ObjC"],
            path: "Vendor/LNPopupController/LNPopupController/LNPopupController/Private/Swift",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "LNPopupController",
            dependencies: ["LNPopupController-ObjC"],
            path: "Vendor/LNPopupController/LNPopupController+Swift",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "LNPopupUI",
            dependencies: [
                .product(name: "LNSwiftUIUtils", package: "LNSwiftUIUtils"),
                "LNPopupController",
                "LNPopupController-ObjC",
                "LNPopupController-SwiftPrivate",
            ],
            path: "Vendor/LNPopupUI/Sources/LNPopupUI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(name: "FrontAMCore", resources: [.process("Resources")]),
        .target(name: "FrontAMNavigation", dependencies: ["FrontAMCore"], resources: [.process("Resources")]),
        .target(
            name: "FrontAMPlayer",
            dependencies: [
                "FrontAMCore",
                .product(name: "MelismaControls", package: "melismakit"),
            ],
            resources: [.process("Resources")]
        ),
        .target(
            name: "FrontAMPopup",
            dependencies: [
                "FrontAMCore",
                "FrontAMPlayer",
                "LNPopupUI",
                .product(name: "MelismaControls", package: "melismakit"),
            ],
            resources: [.process("Resources")]
        ),
    ],
    swiftLanguageModes: [.v6],
    cxxLanguageStandard: .gnucxx20
)
