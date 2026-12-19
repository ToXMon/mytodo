# OpenSkyCore

Pure-Swift core of the iOS agent: command parsing, session epoch, action guard, tiered inference gateway and compliance config. Swift 6 language mode, strict concurrency, zero third-party dependencies. The library imports Foundation only (plus `FoundationNetworking` on Linux for `URLSessionTransport`): no UIKit, SwiftUI, WebKit, AppIntents, Security or CryptoKit.

**Status: compiles and passes `swift test` on macOS** (OpenSource default and `OPENSKY_EDITION=appstore`). The iOS app bootstraps `Edition.current` at launch because Xcode does not forward edition env into this package.

## Module map

| File | What it holds |
|---|---|
| `CommandParser.swift` | Tier 0. Exact-match commands (`scroll down`, `open calculator`, `go back`, `stop`, `pause`, ...) to `LocalCommand` values, 0 LLM tokens. `SpeechEndpointing` constants (260 ms). `AppTarget` allowlist. |
| `SessionEpoch.swift` | `actor SessionEpoch`: monotonic counter. `bump(_:)` on touch, scroll or barge-in; `runIfCurrent` / `run` drop a model turn that finished after a bump. |
| `ActionGuard.swift` | `ActionSchema.validate` (strict schema, 8-action cap, `[0,1]` coordinates), `NormalizedPoint` / `NormalizedRect` viewport mapping, `DestructiveClassifier`, and `actor ActionGuard` which issues an `ExecutionPermit` only with a `PhysicalConfirmation` for destructive actions. |
| `InferenceGateway.swift` | `actor InferenceGateway`: the only public way to make a cloud call. Checks the consent gate, walks the route plan, applies Retry-After cooldowns, records telemetry. |
| `TieredRouter.swift` | Tiers, model ids, `SurplusRoute` (floor and latency budget derived from the tier), route plans with failover targets. |
| `SurplusIntelligenceProvider.swift` | Builds `{base}/zdr/min{N}/v1/chat/completions` requests with the mandatory headers and body fields. |
| `AkashMLProvider.swift` | AkashML requests, `AkashModelCatalog` (data-policy metadata) and the Community-Hosted hard block. |
| `InferenceTypes.swift` | `JSONValue`, `HTTPTransport`, `APIKeyProvider`, `ChatMessage`, `FunctionTool`, the request body, `ResponseTelemetry`, `InferenceError`. |
| `SSEParser.swift` | Incremental SSE parser and the chat-completion chunk accumulator. |
| `URLSessionTransport.swift` | A buffered `HTTPTransport` over `URLSession`. |
| `ComplianceConfig.swift` | `Edition` / `EditionFeatures`, `AIConsentDisclosure`, `AIConsentState`, `actor AIConsentGate`, `KeychainStore` protocol, `InMemoryKeychainStore` test double, `KeychainAPIKeyProvider` (open-source edition only). |

## Typical turn

```swift
if let command = await gateway.shortCircuit(utterance) {
    // Tier 0: run it on device, then:
    await gateway.localCommandCompleted(command)
} else {
    let result = try await epoch.runIfCurrent {
        try await gateway.complete(request, tier: .triage)
    }
    // nil means the user touched, scrolled or spoke while the model answered.
    if let call = result?.toolCalls.first {
        let reviewed = try await actionGuard.review(
            json: Data(call.arguments.utf8),
            targetLabel: { point in nil /* resolve from the DOM */ }
        )
        // For .requiresPhysicalConfirmation, show the sheet; on the user's tap:
        //   let token = PhysicalConfirmation(userTappedConfirmFor: reviewed[0])  // main actor
        //   let permit = try await actionGuard.authorize(reviewed[0], confirmation: token)
    }
}
```

Call `epoch.bump(_:)` and `actionGuard.invalidateAll()` together when the user takes over.

## Invariants the types enforce

- Surplus URLs are only ever built as `/zdr/min{N}/...`. The floor comes from the tier (`50`, `60`, `55`), so Tier 3 cannot go below `/min55/`.
- `X-SI-Route-Objective: latency`, `X-SI-Mask-Secrets: on`, `stream_options.include_usage: true` on every Surplus request; `si_route.max_latency_ms` is 1500 (Tier 1) and 3500 (ultra-spot vision).
- The request body type has no `store` and no `prompt_cache_retention` property.
- `FunctionTool` always encodes `"type": "function"`.
- AkashML refuses, before any network I/O, a request carrying a user message or an image to a model whose policy is not `.managed` (community-hosted, unknown or metadata unreadable).
- Each route step is tried at most once per turn (at most 2 requests). A step that returned Retry-After is skipped until that time has passed.
- No cloud call is possible before `AIConsentGate.accept()`: the providers' `complete` methods are internal and the gateway checks the gate first.
- A destructive action cannot be authorized by a flag. `PhysicalConfirmation` has one initializer, isolated to the main actor, bound to one reviewed action and usable once.

## Running the tests (macOS)

```
cd ios/Packages/OpenSkyCore
swift test                              # OPENSOURCE_EDITION (default)
OPENSKY_EDITION=appstore swift test     # APPSTORE_EDITION
```

Needs Xcode 26 or later (the manifest declares iOS 26). The tests use a scripted mock transport and never open a socket.

## Editions

`Package.swift` defines exactly one of `OPENSOURCE_EDITION` (default) or `APPSTORE_EDITION`, chosen by the `OPENSKY_EDITION=appstore` environment variable at build time. `Edition.current` reports which one the package was compiled with.

Xcode does not reliably pass shell environment variables to package builds started from the GUI. For App Store builds, use `xcodebuild` with the variable set (or launch Xcode from a shell that has it), and have the app assert `Edition.current == .appStore` at launch. The app target must also set its own `APPSTORE_EDITION` compilation condition.

## Pointing the providers at the mock gateway

Base URLs are injected, so nothing here depends on the mock's fault-injection switches. With `bridge/mock-gateway/server.js` listening on port 8787:

```swift
let transport = URLSessionTransport()
let surplus = SurplusIntelligenceProvider(
    baseURL: URL(string: "http://127.0.0.1:8787/surplus"),
    transport: transport,
    keys: keys
)
let akash = AkashMLProvider(
    baseURL: URL(string: "http://127.0.0.1:8787/akash/v1"),
    transport: transport,
    keys: keys
)
```

The Surplus provider appends `/zdr/min{N}/v1/chat/completions`; the AkashML provider appends `/chat/completions` and `/models`. Check the port and prefixes against `bridge/mock-gateway/README.md`. An iOS app needs an App Transport Security exception for plain-HTTP loopback in debug builds.

## Pending for the app target

- A `KeychainStore` backed by the Security framework (non-synchronizable items). Only the protocol and the in-memory double live here.
- A streaming `HTTPTransport` (`URLSession.bytes`) with cancellation. `URLSessionTransport` buffers the whole body; `SSEParser` already accepts incremental buffers.
- Persisting `AIConsentState` (it is `Codable`) and the consent sheet itself.
- Mapping `LocalCommand` and `AgentAction` to `WKWebView` calls and App Intents.
- Tool-role messages for multi-turn tool use are not modelled yet.

## Assumptions to verify against the real APIs

- AkashML model metadata: `GET {base}/models` returns `data[].data_policy.hosting` as `"managed"` or `"community"`, with optional `zdr` and `container_isolation` booleans. This matches the mock gateway, not a verified contract. Anything else is treated as unknown and blocked.
- Error bodies are OpenAI-style `{"error":{"code","type","message"}}`.
- Both providers stream OpenAI-style chunks and end with a usage chunk when `stream_options.include_usage` is set.
- `Retry-After` is read as delta-seconds only.

## Attribution

Control-plane logic is ported from [saadkamal/opensky](https://github.com/saadkamal/opensky) (MIT, commit 555e011). Each file that ports specific logic names its sources at the top.
