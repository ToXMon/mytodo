// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Edition switch (App Store Guideline 3.1.1 dual track).
// Default build = OPENSOURCE_EDITION. To build the App Store edition:
//   OPENSKY_EDITION=appstore swift test
//   OPENSKY_EDITION=appstore xcodebuild ...
// Exactly one of the two conditions is ever defined.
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
