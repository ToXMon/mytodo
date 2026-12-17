# ios/

Everything that ships on the device.

- `Packages/OpenSkyCore/` is the pure-Swift core (Swift 6, strict concurrency, no UIKit): command parsing, session epoch, action guard, inference gateway and providers, tiered router, compliance config. Test with `swift test` in that directory on macOS.
- `PrivacyInfo.xcprivacy` is a privacy manifest template. It is not complete; every comment in it marks something to confirm before submission. Copy it into the app target (and adapt a copy for the broadcast extension) when the Xcode project exists.
- The Xcode project, app target, Broadcast Upload Extension and Live Activity widget extension will live here from Stage 3. None exist yet.

Do not try to build Xcode, UIKit or SwiftUI targets on Linux. See `AGENTS.md`.
