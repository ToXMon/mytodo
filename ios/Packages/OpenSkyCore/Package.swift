// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Edition switch (App Store Guideline 3.1.1 dual track).
// Default package build = OPENSOURCE_EDITION (for `swift test` and the
// open-source app scheme). App Store app builds still set APPSTORE_EDITION on
// the app target and call `Edition.bootstrap(.appStore)` at launch because
// Xcode does not forward shell env into local package compilation.
// Package-level `swift test` with the App Store flag:
//   OPENSKY_EDITION=appstore swift test
let isAppStore = ProcessInfo.processInfo.environment["OPENSKY_EDITION"] == "appstore"
let editionSettings: [SwiftSetting] = [
    .define(isAppStore ? "APPSTORE_EDITION" : "OPENSOURCE_EDITION")
]

let package = Package(
    name: "OpenSkyCore",
    // The typed `.v26` constants need a newer tools version than 6.0, so the
    // string form is used. iOS 26 itself needs Xcode 26 or later.
    platforms: [.iOS("26.0"), .macOS(.v14)],
    products: [
        .library(name: "OpenSkyCore", targets: ["OpenSkyCore"])
    ],
    targets: [
        .target(name: "OpenSkyCore", swiftSettings: editionSettings),
        .testTarget(
            name: "OpenSkyCoreTests",
            dependencies: ["OpenSkyCore"],
            swiftSettings: editionSettings
        ),
    ],
    swiftLanguageModes: [.v6]
)
