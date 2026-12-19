# Morning handoff

Written 2026-12-18 after Stages 3–9 (Simulator-verified) on macOS with Xcode 27.2.
Branch: `cursor/opensky-stages-3-to-9-cbeb`. Baseline: `initial-state` (untouched). Do not push to `main`.

## Status in one table

| Stage | Scope | State |
|---|---|---|
| 0–2 | Evidence, scaffold, mock gateway, OpenSkyCore | Done. `swift test`: 114 pass (opensource), 112 pass (`OPENSKY_EDITION=appstore`). Mock: 42/42. |
| 3 | Xcode project, app shell, onboarding, consent, both configs | Done. `ios/OpenSky.xcodeproj` via XcodeGen (`ios/project.yml`). Schemes `OpenSky-OpenSource` / `OpenSky-AppStore`. |
| 4 | Voice plane | Done enough for Simulator. On-device `SFSpeechRecognizer` (requiresOnDeviceRecognition when available). 260 ms endpointing from `SpeechEndpointing`. WhisperKit opt-in flag only (not downloaded). |
| 5 | Capture plane | Partial. Frame delta filter + single-flight lock unit-tested. SCK path structured for iOS 27; ReplayKit broadcast extension present. Real capture / broadcast not verified on device or Simulator (Simulator marks capture unavailable and continues a simulated session). |
| 6 | Mode A, Live Activity, destructive sheet | Done for Simulator. WKWebView actuator, App Intent open URLs, confirmation sheet with 0.5 s arming + 60 s timeout, Live Activity controller (may no-op on Simulator). |
| 7 | Providers behind consent, telemetry, failover banner | Done against **mock gateway only** (`http://127.0.0.1:8787`). No live SI/Akash calls. |
| 8 | Mode B bridge client | Partial. `wss://`/`https` only; plaintext refused (unit-tested). No real desktop host exercised. |
| 9 | APPSTORE StoreKit / proxy / account deletion | Partial. StoreKit product load + purchase hooks and account-deletion stub behind `APPSTORE_EDITION`. No real IAP, no backend proxy server. |
| 10 | TestFlight / App Store submission | Out of scope (not started). |

## Verified on this Mac (actually run)

```
cd ios/Packages/OpenSkyCore && swift test
# 114 tests, 0 failures (OPENSOURCE_EDITION)

OPENSKY_EDITION=appstore swift test
# 112 tests, 0 failures

node --test "validation/*.test.mjs"
# 42 tests, 0 failures

cd ios && xcodegen generate --spec project.yml
xcodebuild -project OpenSky.xcodeproj -scheme OpenSky-OpenSource \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.2' \
  -configuration OpenSource-Debug \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=YES test
# OpenSkyTests: 8 pass; OpenSkyUITests: 3 pass; TEST SUCCEEDED

xcodebuild -project OpenSky.xcodeproj -scheme OpenSky-AppStore \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.2' \
  -configuration AppStore-Debug CODE_SIGNING_ALLOWED=NO \
  test -only-testing:OpenSkyTests
# 8 pass; TEST SUCCEEDED
```

Xcode: `/Applications/Xcode-27.2.app`. Simulator: iPhone 18 Pro, iOS 27.2.

## Bugs found and fixed

1. Swift 6 `ConsentStore` / Live Activity isolation errors — fixed.
2. Typed command UI showed no feedback — session now shows `On-device: …`.
3. Destructive sheet raced with Settings dismiss — delayed present.
4. Trailing space in confirmation body — copy helper strips empty destination.
5. Xcode local package did not inherit `OPENSKY_EDITION` — app calls `Edition.bootstrap` at launch; `KeychainAPIKeyProvider` always compiled in the package; BYOK UI still gated in the app.

## Still needs the owner

1. **Apple Developer Team ID** for device signing / App Groups (`group.ai.opensky.app`).
2. **Physical device**: ScreenCaptureKit picker, ReplayKit broadcast memory (CAP-03), Live Activity on Dynamic Island, mic/speech permissions.
3. **Confirm iOS 27 ScreenCaptureKit / SCContentSharingPicker APIs** (spec §11 unverified).
4. **Backend proxy + real StoreKit products** for APPSTORE_EDITION.
5. **Desktop Mode B host** to exercise freefall_* end-to-end.
6. **Product name** (working title OpenSky / `{App}` in UX brief).
7. **Privacy policy / data-handling URLs** (placeholders `example.com`).
8. **PRIV-07** Surplus Workspace Body Capture checklist before any live provider use.
9. **Stage 10** TestFlight / ASC — owner present; never unattended.

## Artifact paths (this run)

- Walkthrough video: `/opt/cursor/artifacts/opensky_happy_path_walkthrough.mp4`
- Screenshots: `/opt/cursor/artifacts/shots/` (`01_onboarding_p1.png` … `14_decline_path.png`)
