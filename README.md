# Native iOS screen-and-voice agent (working title)

A native iOS app that watches the screen you choose to share, listens to your voice on-device, and helps you get things done. Simple commands ("scroll down", "stop") run locally with zero model tokens. Everything else goes through a tiered inference gateway built on Surplus Intelligence (zero-data-retention routes) and AkashML (managed, non-community open-weight models).

It stays inside the stock iOS sandbox. It guides you in other apps, acts inside its own in-app browser and through App Intents and Shortcuts, and can optionally drive a desktop you host yourself. It does not tap inside other iOS apps, and it uses no private APIs.

## Status

Stages 0–9 Simulator scaffold. Xcode project: `ios/OpenSky.xcodeproj` (schemes `OpenSky-OpenSource` and `OpenSky-AppStore`). Stage 10 submission is not started. See `docs/morning-handoff.md` for what was actually run versus device/owner blockers.

| Stage | What | State |
|---|---|---|
| 0–2 | Evidence, scaffold, mock gateway, OpenSkyCore | Done (macOS `swift test` + mock tests) |
| 3 | Xcode app shell, onboarding, consent, dual edition | Done (Simulator) |
| 4–9 | Voice, capture, Mode A, mock providers, Mode B client, StoreKit stubs | Partial / Simulator-verified; see handoff |
| 10 | TestFlight / App Store | Not started |

Model names, prices, endpoints and iOS 26/27 API claims in this repo come from the owner's design brief and have not been verified against live services or SDKs. See section 11 of the spec.

## Layout

```
ios/         iOS code
  Packages/OpenSkyCore/   Swift 6 package: CommandParser, SessionEpoch, ActionGuard,
                          InferenceGateway, providers, TieredRouter, ComplianceConfig
  PrivacyInfo.xcprivacy   privacy manifest template (incomplete by design)
bridge/      Node.js services
  mock-gateway/           zero-dependency mock of Surplus Intelligence and AkashML
design/      UX brief, states and exact copy
docs/        product-spec-1.0.md (canonical), evidence ledger, handoffs
validation/  tests and validation notes that run without a Mac
AGENTS.md    instructions for coding agents
CLAUDE.md    byte-identical mirror of AGENTS.md
```

Start with `docs/product-spec-1.0.md`. It is the canonical specification and supersedes any exploratory brief.

## Running the tests

Mock gateway (any OS, Node.js 22 or later, no `npm install`):

```
node --test "validation/*.test.mjs"
```

Swift core package (macOS with a Swift 6 toolchain):

```
cd ios/Packages/OpenSkyCore
swift test
```

No test contacts a live provider or spends API credits. Keep it that way.

## Branch discipline

- `initial-state` is the untouched baseline. Never commit to it.
- No direct pushes to `main`. Work on a feature branch and open a pull request.
- Current work: feature branches via PR; do not push to `main`.

## License and attribution

MIT. See `LICENSE`.

- Control-plane ideas (local command short-circuit, normalized coordinates, session epoch cancellation, action guard) are ported from [saadkamal/opensky](https://github.com/saadkamal/opensky), MIT.
- The investigation method used for the evidence ledger and reconstruction handoff follows [morluto/rea](https://github.com/morluto/rea), MIT.
- Repository layout conventions are inspired by [firtman/agentic-mobile](https://github.com/firtman/agentic-mobile). No code or assets are copied from it.
