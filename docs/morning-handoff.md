# Morning handoff

Written 2026-12-17 at the end of the unattended Stage 0-2 build. Branch: `feat/stage-0-to-2-foundation`. Baseline: `initial-state` (untouched). `main` was not pushed to.

## Status in one table

| Workstream | Output | Verified how | State |
|---|---|---|---|
| 1. opensky evidence audit | `docs/evidence-ledger.md`, `docs/reconstruction-handoff.md` (93 invariants tagged Preserve / iOS-Redesign / Drop) | Static reading of `saadkamal/opensky` at commit `555e011`. Nothing was executed | Done |
| 2. Scaffold and spec | `README.md`, `docs/product-spec-1.0.md`, `design/ux-brief-and-states.md`, `AGENTS.md`, `CLAUDE.md`, folder READMEs, `ios/PrivacyInfo.xcprivacy` | `cmp AGENTS.md CLAUDE.md` clean, plist parses with `xmllint` | Done |
| 3. Mock gateway | `bridge/mock-gateway/server.js`, `validation/mock-gateway.test.mjs`, root `package.json` (no dependencies) | `node --test "validation/*.test.mjs"`: 42 tests, 42 pass, 0 skipped, on Node 22.23.5 | Done, passing |
| 4. `OpenSkyCore` Swift package | `ios/Packages/OpenSkyCore/` (11 source files, 10 test files, 113 XCTest methods) | **Never compiled. No test has been run.** Hand read-through and a brace-balance script only | Written, macOS verification pending |

## Blockers

### 1. No Swift toolchain on the Linux build machine

- `swift` is not installed.
- One attempt to fetch a toolchain: `download.swift.org` is refused by the network proxy (HTTP 403).
- `docker` is installed but has no running daemon.
- No retry was made, as instructed.

What is needed: a Mac with Xcode 26. Run:

```
cd ios/Packages/OpenSkyCore
swift build
swift test
OPENSKY_EDITION=appstore swift test
```

Expect compile errors on the first run. The most likely ones, in order:

1. `Package.swift` declares `.iOS("26.0")` in string form because a typed `.v26` could not be confirmed for tools version 6.0. It may need `swift-tools-version: 6.2`.
2. Swift 6 isolation diagnostics in tests: non-Sendable closures passed to the `expectError` helper, and `await PhysicalConfirmation(...)` called from a nonisolated test.
3. `URLSessionTransport`: the `@Sendable` completion handler.
4. `JSONValue` relies on `JSONDecoder` refusing to decode the numbers 0 and 1 as `Bool`. If that does not hold, `ActionGuardTests` fail at run time.
5. Synthesized `Encodable` with private `CodingKeys` on `ChatCompletionBody`; `Codable` on `AIConsentState`.
6. Multi-line string fixtures in tests are indentation-sensitive.

### 2. No morning briefing in a "Make tab"

The brief asks for a morning briefing "in the Make tab". No tool available to this session is called that, so this file and the pull request description are the briefing. Tell me where the Make tab is if you want it there as well.

### 3. Nothing was verified against the real providers

No live call was made to Surplus Intelligence or AkashML, as instructed. Every model name, endpoint, header, price and error code in the spec, the mock and the Swift code is copied from the brief. The mock's error JSON shapes, the AkashML `data_policy` field, and the meaning of "`--` slash aliasing" (implemented as `--` standing for `/` in model ids) are assumptions. They are listed in `bridge/mock-gateway/README.md` and spec section 11.

The iOS 26 and iOS 27 API claims (SpeechAnalyzer, ScreenCaptureKit on iOS, `SCContentSharingPicker`) and the macOS tool invocations (`xcrun mcpbridge`, MobileBuildMCP, RocketSim CLI, `asc`) are also unverified. `AGENTS.md` marks each as "verify on macOS".

## Where opensky does not match the brief

The audit read the source and found these differences. The spec keeps your decisions; the right-hand column says what the Swift code does.

| Brief says | opensky does (commit `555e011`) | Implemented in `OpenSkyCore` |
|---|---|---|
| 260 ms silence endpointing | Default is 18 blocks of 20 ms, 360 ms (`app/speech.js:32`). 260 ms (13 blocks) applies only with local transcription (`:39`) | 260 ms default, 360 ms kept as a named constant |
| Normalized coordinate grid | 0..1000 per axis, non-integers allowed (`app/commands.js`) | [0,1] as the brief requires; bounds rules ported |
| Deterministic `stop` and `pause` commands | No spoken stop or pause. Stop is the Escape key or the UI (`app/main.js:544`) | Exact-match `stop`, `pause`, `resume` added as new iOS commands |
| 0 LLM tokens for deterministic commands | True only for typed input and locally transcribed voice. Raw-audio providers and Gemini Live still call the model | 0 tokens, which holds because iOS transcription is on-device |
| 8-action cap in `guard.js` | `maxSteps = 8` is in `app/commands.js:244`. `guard.js` does no schema or count checks | Cap of 8 in `ActionGuard` |
| Session counter in guard/review | The cancellation counter is `epoch` in `app/main.js:174`. `review.js` has an unrelated dialog counter | `SessionEpoch` actor modelled on `main.js` |
| Destructive actions (send/delete/pay) need confirmation | No such classifier. opensky reviews by action type, and the user can turn review off (`guard.js:80-88`) | New design: a tap needs a physical confirmation when its resolved label has a destructive word stem or the target is unknown. No flag can bypass it |
| Retries and failover in the provider layer | None in `chat-completions.js`. The rule opensky keeps: never replay anything that may have had a side effect | Failover per the brief, each step tried once per turn, at most 2 requests |
| Perceptual identical-frame skip | Exact JPEG string equality (`app/gemini.js:83,92`) | Not in the core package; the perceptual filter is Stage 3 work |
| rea's "Evidence Ledger" and "Reconstruction Companion" formats | rea defines neither name. Its terms are evidence records, residual unknowns and an obligation ledger | The two docs use the brief's headings, mapped onto rea's terms, and say so at the top |

## Decisions made without you

Overrule any of these; each is small to change.

- **Target repository.** The brief's `[YOUR-GITHUB-ORG/REPO]` was left blank. `toxmon/mytodo` was used because you emptied it to repurpose it.
- **Branching.** `main` still holds the old todo app, so the feature branch is cut from `initial-state`, not from `main`. Merging the pull request replaces the todo app on `main`. If a Vercel project is still linked to this repository, that merge will change or break its deployment.
- **Test command.** `node --test validation/` fails on Node 22.23.5 (it treats the directory as a module). All docs use `node --test "validation/*.test.mjs"`.
- **Product name.** Left as "working title", with `{App}` in UI copy.
- **Declined consent.** The app stays usable in on-device-only mode (Tier 0).
- **Missing AkashML policy metadata.** Treated as community-hosted and blocked.
- **Failover triggers.** The brief gives them only for Tier 1. The code moves to the next step on 404, 408, 429, 500, 502, 503, 504, 529, timeout, connection error or an unparseable stream, and throws immediately on 400, 401, 403 and 422.
- **Tier 2 default path** has no failover target, because the brief names none.
- **Secondary models** (`deepseek-v4.1-flash-1017`, `kimi-k3.1-pro`, `claude-sonnet-5.5`) are selectable but never chained automatically, because the brief does not say when to use them.
- **Confirmation timing.** 0.5 s arming delay and a 60 s timeout on the destructive sheet (UX brief section 8).
- **Assistive technology.** VoiceOver, Switch Control and Voice Control activation count as the physical tap. The agent's own voice pipeline never does.

The full list of open questions is in spec section 11.

## Known gaps in what was built

- `PhysicalConfirmation` is minted through a `@MainActor` initializer. Any main-actor code in another module could call it, so it is a strong convention, not a cryptographic guarantee.
- `PrivacyInfo.xcprivacy` reason codes (`CA92.1`, `1C8F.1`) were written from memory and are marked CONFIRM in the file.
- Not built, by design of the stage plan: the Xcode project, capture plane, voice plane, any UI, the Security-framework `KeychainStore`, the App Store backend proxy and account-deletion server, and the Mode B bridge.
- Tool-role messages for multi-turn tool use are not modelled in the wire types.
- Command parsing is English only. opensky's multilingual phrasebook was not ported.

## Suggested first hour on a Mac

1. Run the three `swift` commands above and fix compile errors. Do not weaken a guard to get green.
2. Start the mock (`node bridge/mock-gateway/server.js`) and point the providers at `http://127.0.0.1:8787/surplus` and `http://127.0.0.1:8787/akash`.
3. Read the table "Where opensky does not match the brief" and decide whether 260 ms or 360 ms is the endpoint you want.
4. Check one real Surplus and one real AkashML error body against the mock fixtures. This is the first step that costs credits, so it needs you.
