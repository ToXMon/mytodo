# Product specification 1.0

Status: canonical. This document supersedes every exploratory brief, chat transcript and planning note, including the owner's overnight brief it was derived from. If another document disagrees with this one, this one wins until it is amended here.

Product name: not settled. The repository is `toxmon/mytodo` (a repurposed repo name) and the Swift package is `OpenSkyCore`. This spec says "the app".

Last updated: 2026-12-18 (Stages 3–9 Simulator scaffold).

## How to use this spec

- Sections 2 to 8 record decisions the owner has already made. They are settled. Do not re-argue, soften or "improve" them in code or docs; raise a change by editing this file in a pull request the owner reviews.
- Section 10 is the requirements list. Every requirement has a stable ID. Do not renumber; retire an ID by marking it withdrawn.
- Section 11 lists what is unverified. Read it before treating any model name, price, endpoint or iOS API claim in this document as a checked fact.
- Screen-level behavior and exact UI copy live in `design/ux-brief-and-states.md`.
- Evidence for the control-plane port lives in `docs/evidence-ledger.md` and `docs/reconstruction-handoff.md`.

## 1. Product summary

A native iOS app that watches the screen the user chooses to share, listens to the user's voice, and helps them get things done: it explains what is on screen, guides them step by step, acts inside its own in-app browser and through Apple-sanctioned automation, and can optionally drive a desktop the user hosts themselves.

Two properties drive the design:

1. It stays inside the stock iOS sandbox. It cannot and does not tap inside other apps.
2. It spends as few model tokens as possible. Deterministic commands never reach a model, unchanged frames are never sent, and expensive models handle roughly 10% of turns.

## 2. Form factor: native, dual-mode iOS

### 2.1 Platform

- Native Swift and SwiftUI.
- Minimum deployment target: iOS 26.
- Primary capture path: iOS 27.

### 2.2 Forbidden

| Forbidden | Reason recorded in the brief |
|---|---|
| A Safari PWA | No `getDisplayMedia`, no background sync, no background WebSockets |
| Private touch-injection APIs (`IOHIDEvent`, anything requiring a jailbreak) | Violates stock iOS sandboxing |
| `AVPictureInPictureController` floating-widget or HUD hacks | App Store rejection risk |
| Reverse-engineering proprietary Apple frameworks | Prohibited |
| Reverse-engineering OpenAI's closed Skydive cloud | Prohibited |

### 2.3 Capture plane

Two paths. The app selects by OS version at runtime.

**iOS 27 and later: ScreenCaptureKit, in-process.**
- `SCContentSharingPicker` for the user to choose what is shared.
- `SCStream` running in the app process.
- The screen-capture background mode keeps the stream alive when the app is not frontmost.

**iOS 26 fallback: ReplayKit Broadcast Upload Extension.**
The extension must stay strictly under the 50 MB hard memory ceiling. Required techniques:
- Downscale to 720p NV12 using `VTPixelTransferSession` or vImage.
- Encode with the H.264 hardware encoder.
- 15 to 30 fps.
- Never software VP8.
- Tight `autoreleasepool {}` loops around per-frame work.
- App Group IPC between the extension and the host app.

**Both paths:**
- A perceptual changed-frame delta filter. A frame that is perceptually the same as the last frame sent is not sent.
- A single-flight capture lock. At most one capture-and-send operation is in flight at a time; a new request while one is in flight does not start a second.

### 2.4 Voice plane

- Default: on-device iOS 26 `SpeechAnalyzer`. Adds 0 MB to the app bundle and has no 1-minute cap.
- Optional fallback: WhisperKit, downloaded lazily on demand. It is never bundled.

### 2.5 Mode A: on-device, sandbox-safe actuation

Always available. Consists of:
- Live visual and voice guidance (the app tells and shows the user what to do; the user does it).
- An in-app `WKWebView` agentic browser, driven by DOM operations and normalized-coordinate clicks.
- Curated Apple App Intents, Shortcuts and Universal Links.
- Live Activities and Dynamic Island indicators.

Outside its own `WKWebView` and the curated intents, the app guides; it does not act.

### 2.6 Mode B: optional remote actuation bridge

Off by default. An encrypted WebSocket or WebRTC client that talks to a desktop host the user runs themselves: either opensky or a Freefall MCP host. The host exposes `freefall_observe`, `freefall_act` and `freefall_stop`. This is the only way the product performs full pixel-level clicking, and it happens on the user's desktop, not on the phone.

All control-plane invariants in section 4 apply to Mode B actions exactly as they do to Mode A.

## 3. Three-repository synthesis and licensing discipline

| Source | License | What is taken | What is not taken |
|---|---|---|---|
| `morluto/rea` | MIT | The bounded static investigation discipline (Question, Observation, Inference, Unknown, Next Check) and the Reconstruction Companion handoff (Preserve, iOS Redesign, Validation) | Nothing else. It is applied only to `saadkamal/opensky`. No commercial decompilers (IDA, Hopper) are needed or used |
| `saadkamal/opensky` | MIT | The four control-plane invariants in section 4, ported into Swift actors | Its JavaScript is not shipped; behavior is re-implemented in Swift |
| `firtman/agentic-mobile` | No explicit license | Only conventions: the `ios/`, `bridge/`, `design/`, `docs/`, `validation/` layout; an untouched `initial-state` branch; a spec hierarchy where `docs/product-spec-1.0.md` supersedes exploratory briefs; a dependency-free Node.js 22+ mock server; mirrored `AGENTS.md` and `CLAUDE.md` | No code, no text, no assets, no product names |

Attribution for the two MIT sources is carried in `README.md`. Any file that ports opensky logic closely enough to be a derivative keeps the opensky MIT notice.

## 4. Control-plane invariants (ported from opensky)

These four are implemented in `ios/Packages/OpenSkyCore/` as Swift actors and value types with no UIKit dependency.

### 4.1 Local command-parser short-circuit

Deterministic commands such as scroll, open, stop and pause are recognized on-device and executed without calling any model: 0 LLM tokens. Silence endpointing is 260 ms.

### 4.2 Normalized coordinate grid

All pointer targets are expressed in a display-agnostic normalized grid, `[0, 1]` on both axes, and mapped to `UIScreen` or viewport bounds only at the moment of actuation. No model output, log or wire message carries device pixels.

### 4.3 Monotonic SessionEpoch

A monotonic counter. Any touch, scroll or voice barge-in advances it. Every in-flight model request and every pending action is stamped with the epoch it was issued under; anything carrying an older epoch is cancelled and its result dropped. This prevents "ghost" actions from a superseded turn.

### 4.4 ActionGuard

Every action a model proposes passes through ActionGuard before execution:
- At most 8 actions per batch.
- Strict JSON-schema validation and bounds checks.
- Destructive actions (send, delete, pay) require a physical tap on a confirmation sheet. This cannot be bypassed: not by voice, not by a model, not by a setting.

## 5. Inference architecture

`InferenceGateway` routes each turn to one of four tiers. The target is roughly 90% fewer tokens than naive visual polling.

### 5.1 Tiers

**Tier 0: on-device, 0 tokens.**
`SpeechAnalyzer` -> `CommandParser.swift` -> direct `WKWebView` or App Intents call. No network.

**Tier 1: text triage and context pruning. Surplus Intelligence primary.**

| Item | Value |
|---|---|
| Endpoint | `POST https://api.surplusintelligence.ai/zdr/min50/v1/chat/completions` |
| Primary model | `gpt-6-luna` |
| Secondary model | `deepseek-v4.1-flash-1017` |
| Mandatory headers | `X-SI-Route-Objective: latency`, `X-SI-Mask-Secrets: on` |
| Mandatory body fields | `si_route: { "max_latency_ms": 1500 }`, `stream_options: { "include_usage": true }` |
| Failover trigger | 404, 503 or timeout |
| Failover target | AkashML `https://api.akashml.com/v1` -> `openai/gpt-oss-20b` with `reasoning_effort: "low"` |

The failover is automatic and implemented in Swift.

**Tier 2: high-frequency vision grounding. AkashML sticky KV-cache backbone.**

| Item | Value |
|---|---|
| Default endpoint | `POST https://api.akashml.com/v1/chat/completions` |
| Default model | `Qwen/Qwen4-35B-A3B` (1M context, vision/video, $0.003/1M cache read) |
| Precision escalation | `Qwen/Qwen3.8-27B` (fp8), for UI-tap disambiguation |
| Optional mode | "Surplus Ultra-Spot Vision", user-selectable |
| Optional endpoint | `POST https://api.surplusintelligence.ai/zdr/min60/v1/chat/completions` |
| Optional models | `glm-5.3-flashx` or `kimi-k3.1-pro` |
| Optional body field | `max_latency_ms: 3500` |

Tier 2 requests keep a stable prompt prefix so that repeated turns hit the provider's KV cache.

**Tier 3: deep planning and recovery escalation, about 10% of turns. Surplus Intelligence primary.**

| Item | Value |
|---|---|
| Endpoint | `POST https://api.surplusintelligence.ai/zdr/min55/v1/chat/completions` |
| Models | `gpt-6.2-astra` or `claude-sonnet-5.5` |
| Floor | The `/min55/` path segment is MANDATORY, to prevent the 30%-median-discount cache-dilution crossover |
| Failover target | AkashML `zai-org/GLM-5.3` |

The failover is automatic and implemented in Swift.

### 5.2 Protocol invariants

- Every action is defined as a standard OpenAI JSON-schema function tool (`type: "function"`).
- The client NEVER emits `computer_20241022`, `text_editor_20241022` or `bash_20241022`. Surplus strips non-function tools and resets `tool_choice`.

### 5.3 Surplus Intelligence privacy invariants

- Every request uses a `/zdr` path. This fails closed: if no zero-data-retention seller is available the API returns 404 `zdr_unavailable`, and the client never falls back to unlabelled sellers. Leaving Surplus for the tier's AkashML failover target is allowed; retrying Surplus without `/zdr` is not.
- Every request carries `X-SI-Mask-Secrets: on`.
- ZDR requests never carry `store: true` or `prompt_cache_retention`.
- Workspace Body Capture stays disabled.

### 5.4 AkashML privacy invariants

- Before any request that carries screen frames or user transcripts, the client programmatically inspects the model's data-policy metadata.
- AkashML "Community-Hosted Models" are HARD-BLOCKED for those requests. They have no ZDR and no container isolation under Terms §2.2.
- Only managed, non-community open-weight models may receive user content.

### 5.5 Telemetry

The client parses and records these response headers on every cloud call:

- `x-si-buyer-cost-micro`
- `x-si-served-by`
- `x-si-attempts`
- `Inference-Id`

Telemetry records contain these values plus tier, model, status and token usage. They never contain prompt text, transcripts or frames.

## 6. App Store compliance

### 6.1 Guideline 5.1.2(i): AI consent gate

- A blocking, tap-to-accept consent gate appears before the first cloud call.
- It explicitly names Surplus Intelligence (ZDR providers) and AkashML (managed non-community open-weight models).
- It states the exact data transmitted: downscaled screenshots plus text and transcripts.
- Dismissible banners are forbidden as a consent mechanism.

Until consent is granted, no cloud call is made; Tier 0 keeps working.

### 6.2 Guideline 3.1.1: dual-track build flags

A compile-time build configuration splits the product into two editions.

| | `APPSTORE_EDITION` | `OPENSOURCE_EDITION` |
|---|---|---|
| Distribution | App Store | GitHub and TestFlight |
| Free on-device mode | Yes | Yes |
| Paid inference | StoreKit IAP credit packs, served through a backend proxy | Not applicable |
| Bring-your-own-key | NO raw third-party BYOK unlock wall | Full BYOK: Surplus API key and AkashML API key |
| Local or private server URL | Optional | Optional |
| Crypto | NO crypto, USDC or x402 UI | Optional keyless x402 Base USDC rail |
| Account deletion | Server-backed account deletion hook | Not applicable (no account) |

The split is compile-time: code for the other edition's payment and key UI is not present in the binary.

### 6.3 Security

- BYOK keys are stored strictly in the iOS Keychain. Never in `UserDefaults`, App Group plists or synced Shortcuts.
- No private developer key is ever bundled in the app binary.
- All App Intents `IntentParameter` and `AppEntity` values are validated as untrusted input.
- The repo carries a `PrivacyInfo.xcprivacy` template (`ios/PrivacyInfo.xcprivacy`).
- `APPSTORE_EDITION` includes a server-backed account deletion hook.

## 7. Repository and process rules

- `initial-state` is an untouched baseline. Nothing is committed to it again.
- Active work goes to feature branches. Nothing is pushed directly to `main`.
- Tests never call live Surplus Intelligence or AkashML endpoints and never spend real API credits. The mock gateway in `bridge/mock-gateway/` stands in for both.
- No build is uploaded to App Store Connect or TestFlight without the owner present.
- Xcode, UIKit and SwiftUI builds are not attempted on Linux. A macOS-only boundary or a missing credential is documented in `docs/morning-handoff.md` and the work moves on.
- `AGENTS.md` and `CLAUDE.md` are byte-identical mirrors.

## 8. Mock gateway contract (summary)

`bridge/mock-gateway/server.js` is a zero-dependency Node.js 22+ server that imitates both providers so every edge case can be tested deterministically. It covers `/zdr/min{N}/v1/chat/completions`, `/v1/models` (including a fixture whose `input_modalities` and `supported_features` disagree), AkashML `/v1/chat/completions` and `/anthropic/v1/messages`, and fault injection for: 404 `zdr_unavailable`, 404 `no_sellers_for_model`, 503 `minimum_discount_supply_cooldown` with `Retry-After`, 429, AkashML 504 and 529, the Community-Hosted Model policy rejection, SSE streaming with a final usage chunk, the telemetry headers, and a check that no `computer_20241022` tool is emitted. The server's own README is authoritative for routes and fault-injection switches.

## 9. Stage plan

| Stage | Scope | Status |
|---|---|---|
| 0 | Evidence audit of `saadkamal/opensky`: `docs/evidence-ledger.md`, `docs/reconstruction-handoff.md` | Done |
| 1 | Repo scaffold, this spec, UX brief, agent instructions, mock gateway and its tests | Done |
| 2 | `OpenSkyCore` Swift package: CommandParser, SessionEpoch, ActionGuard, InferenceGateway, providers, TieredRouter, ComplianceConfig, unit tests | Done (`swift test` on macOS) |
| 3 | Xcode project, app shell, onboarding, consent gate, both build configurations | Done (Simulator) |
| 4 | Voice plane: SpeechAnalyzer, 260 ms endpointing, WhisperKit fallback | Partial (on-device SFSpeechRecognizer + endpointing; WhisperKit opt-in only) |
| 5 | Capture plane: iOS 27 ScreenCaptureKit path, iOS 26 broadcast extension, delta filter, single-flight lock | Partial (filters + extension scaffold; device capture unverified) |
| 6 | Mode A actuation: WKWebView agent, App Intents, Live Activity, destructive confirmation sheet | Done (Simulator) |
| 7 | Live provider integration behind the consent gate, telemetry, failover banner | Partial (mock gateway only; no live credits) |
| 8 | Mode B bridge client | Partial (client + plaintext refusal; no desktop host) |
| 9 | `APPSTORE_EDITION`: StoreKit, backend proxy, account deletion | Partial (StoreKit + deletion stubs; no backend) |
| 10 | TestFlight and App Store submission | Not started (out of scope for unattended agents) |

Stages 3 to 10 are a proposed ordering, not an owner decision. The brief defines only stages 0 to 2.

## 10. Requirements

"Verify" says how an agent or engineer checks the requirement. "Unit" means `swift test` in `ios/Packages/OpenSkyCore` on macOS. "Mock" means `node --test "validation/*.test.mjs"`. "Review" means code or config inspection. "Device" means a manual or UI test on a simulator or device. Requirements whose stage is 3 or later cannot be verified in this branch.

### Form factor

| ID | Requirement | Verify | Stage |
|---|---|---|---|
| FF-01 | The app is native Swift/SwiftUI with deployment target iOS 26 | Review build settings | 3 |
| FF-02 | No PWA, service worker or `getDisplayMedia` code path exists | Review | 3 |
| FF-03 | No private API symbol (`IOHIDEvent` and similar) is referenced | Review; symbol scan of binary | 3 |
| FF-04 | `AVPictureInPictureController` is not used to float UI | Review | 3 |
| FF-05 | `OpenSkyCore` core logic imports no UIKit | Review; `grep -r "import UIKit" ios/Packages/OpenSkyCore/Sources` returns nothing | 2 |

### Capture

| ID | Requirement | Verify | Stage |
|---|---|---|---|
| CAP-01 | On iOS 27+, capture uses `SCContentSharingPicker` and an in-process `SCStream` with the screen-capture background mode | Device | 5 |
| CAP-02 | On iOS 26, capture uses a ReplayKit Broadcast Upload Extension | Device | 5 |
| CAP-03 | The extension's peak memory stays under 50 MB during a 10-minute broadcast | Instruments on device | 5 |
| CAP-04 | The extension downscales to 720p NV12 via `VTPixelTransferSession` or vImage | Review | 5 |
| CAP-05 | The extension encodes H.264 on the hardware encoder at 15-30 fps; no software VP8 | Review | 5 |
| CAP-06 | Per-frame work in the extension runs inside `autoreleasepool {}` | Review | 5 |
| CAP-07 | Extension-to-app transport is App Group IPC | Review | 5 |
| CAP-08 | A frame perceptually identical to the last sent frame is not sent | Unit | 5 |
| CAP-09 | A capture request made while one is in flight does not start a second | Unit | 5 |

### Voice

| ID | Requirement | Verify | Stage |
|---|---|---|---|
| VOX-01 | Default transcription is on-device `SpeechAnalyzer`; no speech model is bundled | Review; bundle size | 4 |
| VOX-02 | WhisperKit is downloaded only after explicit user opt-in | Device | 4 |
| VOX-03 | End of utterance is declared after 260 ms of silence | Unit | 4 |
| VOX-04 | Audio never leaves the device; only text transcripts may be sent | Review | 4 |

### Mode A and Mode B

| ID | Requirement | Verify | Stage |
|---|---|---|---|
| MA-01 | Actuation occurs only inside the app's `WKWebView`, through App Intents, Shortcuts or Universal Links | Review | 6 |
| MA-02 | WKWebView clicks are issued in normalized coordinates and mapped to the viewport at actuation | Unit | 6 |
| MA-03 | A Live Activity is active whenever capture is active | Device | 6 |
| MB-01 | Mode B is off unless the user configures a host | Device | 8 |
| MB-02 | The Mode B transport is encrypted WebSocket or WebRTC; plaintext `ws://` is refused | Unit | 8 |
| MB-03 | Mode B exposes only `freefall_observe`, `freefall_act`, `freefall_stop` | Review | 8 |
| MB-04 | Mode B actions pass through ActionGuard and SessionEpoch | Unit | 8 |

### Control plane

| ID | Requirement | Verify | Stage |
|---|---|---|---|
| CTL-01 | scroll, open, stop and pause are parsed locally and produce no model request | Unit | 2 |
| CTL-02 | Coordinates outside `[0, 1]`, NaN or infinite are rejected | Unit | 2 |
| CTL-03 | SessionEpoch only increases | Unit | 2 |
| CTL-04 | A result stamped with an older epoch is dropped, never executed | Unit | 2 |
| CTL-05 | A batch of more than 8 actions is rejected | Unit | 2 |
| CTL-06 | An action that fails schema validation is rejected; unknown fields and unknown action types do not pass | Unit | 2 |
| CTL-07 | send, delete and pay actions are classified destructive | Unit | 2 |
| CTL-08 | A destructive action cannot execute without a confirmation produced by a physical tap; no API accepts a programmatic or voice confirmation | Unit; Review | 2, 6 |

### Inference

| ID | Requirement | Verify | Stage |
|---|---|---|---|
| INF-01 | A Tier 0 command issues no network request | Unit | 2 |
| INF-02 | Tier 1 posts to `/zdr/min50/v1/chat/completions` on `api.surplusintelligence.ai` with primary `gpt-6-luna`, secondary `deepseek-v4.1-flash-1017` | Unit | 2 |
| INF-03 | Tier 1 sends `X-SI-Route-Objective: latency`, `si_route.max_latency_ms = 1500`, `stream_options.include_usage = true` | Unit | 2 |
| INF-04 | Tier 1 fails over to AkashML `openai/gpt-oss-20b` with `reasoning_effort: "low"` on 404, 503 and timeout | Unit; Mock | 2 |
| INF-05 | Tier 2 defaults to AkashML `Qwen/Qwen4-35B-A3B` at `https://api.akashml.com/v1/chat/completions` | Unit | 2 |
| INF-06 | Tier 2 precision escalation uses `Qwen/Qwen3.8-27B` | Unit | 2 |
| INF-07 | Ultra-Spot Vision posts to `/zdr/min60/v1/chat/completions` with `glm-5.3-flashx` or `kimi-k3.1-pro` and `max_latency_ms: 3500`, only when the user selected it | Unit | 2 |
| INF-08 | Tier 3 posts to `/zdr/min55/v1/chat/completions` with `gpt-6.2-astra` or `claude-sonnet-5.5`; a Tier 3 request with a floor below 55 cannot be constructed | Unit | 2 |
| INF-09 | Tier 3 fails over to AkashML `zai-org/GLM-5.3` | Unit; Mock | 2 |
| INF-10 | Every tool in every request has `type: "function"`; `computer_20241022`, `text_editor_20241022`, `bash_20241022` never appear | Unit; Mock | 2 |
| INF-11 | The SSE parser yields the final usage chunk | Unit; Mock | 2 |

### Privacy

| ID | Requirement | Verify | Stage |
|---|---|---|---|
| PRIV-01 | No Surplus URL can be built without `/zdr` | Unit | 2 |
| PRIV-02 | 404 `zdr_unavailable` never causes a non-ZDR Surplus retry | Unit; Mock | 2 |
| PRIV-03 | Every Surplus request carries `X-SI-Mask-Secrets: on` | Unit | 2 |
| PRIV-04 | No Surplus request body contains `store: true` or `prompt_cache_retention` | Unit | 2 |
| PRIV-05 | An AkashML request carrying frames or transcripts to a Community-Hosted model is blocked before any bytes are sent | Unit; Mock | 2 |
| PRIV-06 | If a model's data-policy metadata is missing or unreadable, the model is treated as community-hosted (blocked) | Unit | 2 |
| PRIV-07 | Workspace Body Capture is confirmed disabled in the Surplus workspace before first live use | Owner checklist | 7 |
| PRIV-08 | Telemetry records contain no prompt text, transcript or frame data | Unit; Review | 2 |

### Telemetry

| ID | Requirement | Verify | Stage |
|---|---|---|---|
| TEL-01 | `x-si-buyer-cost-micro`, `x-si-served-by`, `x-si-attempts` and `Inference-Id` are parsed and recorded when present | Unit; Mock | 2 |
| TEL-02 | A missing or malformed telemetry header does not fail the request | Unit | 2 |

### Compliance and security

| ID | Requirement | Verify | Stage |
|---|---|---|---|
| CMP-01 | No cloud call can be issued while consent state is not granted | Unit | 2 |
| CMP-02 | The consent gate is blocking, tap-to-accept, and cannot be dismissed by swipe, tap-outside or timeout | Device | 3 |
| CMP-03 | The consent gate text names Surplus Intelligence (ZDR providers) and AkashML (managed non-community open-weight models) and states that downscaled screenshots plus text and transcripts are sent | Review against `design/ux-brief-and-states.md` | 3 |
| CMP-04 | `APPSTORE_EDITION` and `OPENSOURCE_EDITION` are compile-time conditions; exactly one is set per build | Review; Unit | 2, 3 |
| CMP-05 | `APPSTORE_EDITION` contains no BYOK key-entry UI and no crypto, USDC or x402 UI or code | Review; string scan of binary | 3, 9 |
| CMP-06 | `APPSTORE_EDITION` sells credits only through StoreKit IAP via the backend proxy | Review | 9 |
| CMP-07 | `APPSTORE_EDITION` offers in-app account deletion that calls the server hook | Device | 9 |
| SEC-01 | BYOK keys are read and written only through the Keychain storage protocol | Unit; Review | 2 |
| SEC-02 | No key appears in `UserDefaults`, App Group containers, Shortcuts parameters, logs or telemetry | Review | 3 |
| SEC-03 | No developer or provider secret is present in the repository or binary | Review; secret scan | all |
| SEC-04 | Every `IntentParameter` and `AppEntity` value is validated before use | Unit | 6 |
| SEC-05 | `ios/PrivacyInfo.xcprivacy` is a valid property list and is completed before submission | `xmllint --noout`; owner review | 1, 10 |

### Repository and licensing

| ID | Requirement | Verify | Stage |
|---|---|---|---|
| REPO-01 | `initial-state` has no commits after the baseline | `git log initial-state` | all |
| REPO-02 | No direct pushes to `main` | Branch history; PR list | all |
| REPO-03 | `node --test "validation/*.test.mjs"` passes with zero npm dependencies | Mock | 1 |
| REPO-04 | No test contacts `api.surplusintelligence.ai` or `api.akashml.com` | Review | all |
| REPO-05 | `AGENTS.md` and `CLAUDE.md` are byte-identical | `cmp AGENTS.md CLAUDE.md` | all |
| LIC-01 | Nothing is copied from `firtman/agentic-mobile` | Review | all |
| LIC-02 | `README.md` attributes `saadkamal/opensky` and `morluto/rea` | Review | 1 |

## 11. Open questions and unverified claims

**Nothing below was verified during the Stage 0-2 build.** No live API call was permitted and no macOS toolchain was available. The following come from the owner's brief and are recorded as given, not as checked facts: every model name (`gpt-6-luna`, `deepseek-v4.1-flash-1017`, `openai/gpt-oss-20b`, `Qwen/Qwen4-35B-A3B`, `Qwen/Qwen3.8-27B`, `glm-5.3-flashx`, `kimi-k3.1-pro`, `gpt-6.2-astra`, `claude-sonnet-5.5`, `zai-org/GLM-5.3`); every endpoint, path segment, header and body field for Surplus Intelligence and AkashML; every price and capacity figure ($0.003/1M cache read, 1M context, the 30%-median-discount crossover); the AkashML Terms §2.2 reading; and every iOS 26 and iOS 27 API claim (ScreenCaptureKit and `SCContentSharingPicker` on iOS, the screen-capture background mode, `SpeechAnalyzer` having no 1-minute cap, the 50 MB extension ceiling). Confirm each against live documentation before Stage 5 or Stage 7 depends on it.

Open questions the brief does not settle:

1. **Tier 1 secondary model.** The brief names `deepseek-v4.1-flash-1017` as secondary but not when it is used (before AkashML failover, or as a user choice). Stage 2 code documents the order it chose.
2. **Tier 1 failover URL.** The brief gives the AkashML base `https://api.akashml.com/v1` for Tier 1 and the full `/v1/chat/completions` path for Tier 2. This spec assumes chat completions for both.
3. **Failover triggers for Tier 2 and Tier 3.** Stated only for Tier 1 (404, 503, timeout). Tier 3 names a failover target without triggers. Tier 2 default (AkashML) names no failover target at all.
4. **429, 504 and 529.** The mock gateway simulates them; the brief does not say whether they trigger failover, retry or surfacing an error.
5. **Headers on Tier 2 Ultra-Spot and Tier 3.** `X-SI-Mask-Secrets: on` is always required. `X-SI-Route-Objective`, `si_route` and `stream_options` are specified only for Tier 1. The Ultra-Spot `max_latency_ms: 3500` is assumed to sit inside `si_route`.
6. **Which provider returns `Inference-Id`.** Not stated.
7. **AkashML data-policy metadata shape.** The field that marks a model as community-hosted is not specified. PRIV-06 (fail closed when unknown) is this spec's choice.
8. **Workspace Body Capture** is a provider-side workspace setting. The client cannot enforce it; it is an owner checklist item.
9. **Choosing between the two models in a tier** (`gpt-6.2-astra` or `claude-sonnet-5.5`; `glm-5.3-flashx` or `kimi-k3.1-pro`). No selection rule given.
10. **Delta-filter threshold and algorithm.** "Perceptual" is specified; the metric and threshold are not.
11. **`OPENSOURCE_EDITION` on TestFlight.** External TestFlight builds go through Apple's beta review. Whether BYOK and the x402 rail are acceptable there is unconfirmed; treat as a risk until the owner decides.
12. **What ScreenCaptureKit can capture on iOS 27** (other apps, full screen, or only chosen content) determines how much Mode A guidance is possible. Unconfirmed.
13. **How 260 ms endpointing maps onto `SpeechAnalyzer`.** opensky does its own endpointing on PCM; whether the iOS API exposes equivalent control is unknown.
14. **Backend proxy and account-deletion server.** Required for `APPSTORE_EDITION`, not designed anywhere yet.
15. **Mode B pairing, authentication and key exchange.** "Encrypted" is specified; the protocol is not.
16. **Consent scope across failover.** The gate names both providers up front so failover needs no second consent. If a provider or data type is added later, consent must be re-requested (see the UX brief).
17. **Product name and bundle identifier.**
18. **Brief wording on branching.** The brief says the feature branch is cut "off main". In this repository `main` still holds the previous, unrelated todo application, so `feat/stage-0-to-2-foundation` is cut from `initial-state` instead. Merging the pull request into `main` is what replaces the old application.
19. **Audit findings that contradict the brief.** The static audit of opensky (`docs/evidence-ledger.md`) found that several control-plane claims in sections 3 and 4 do not match the opensky source: the default silence endpoint is 360 ms (260 ms applies only with local transcription), coordinates are 0..1000 rather than [0,1], opensky has no spoken stop/pause command, the 0-token short-circuit holds only for typed or locally transcribed input, and opensky has no send/delete/pay classifier. The decisions in this spec stand as the owner wrote them; these items are new iOS design rather than ports. `docs/morning-handoff.md` lists each one and what was implemented.

## 12. Change history

| Date | Change |
|---|---|
| 2026-12-17 | First version, written from the owner's overnight brief during the Stage 0-2 foundation build |
