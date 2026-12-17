# Reconstruction handoff: opensky invariants for the iOS port

| | |
|---|---|
| Source | `saadkamal/opensky`, commit `555e01187c0e506b66cf186341f3ff167648475c`, MIT, "Copyright (c) 2026 Saad Kamal and Opensky contributors" |
| Evidence | [`docs/evidence-ledger.md`](evidence-ledger.md). Observation IDs (`O3.4`) refer to it. |
| Method source | `morluto/rea`, commit `63b040ba4bc3f677e2367f30ed34125bc7218a6c` |

## Format note

rea has no document called "Reconstruction Companion" and no Preserve / Redesign / Validation template. Its nearest concept is the reconstruction obligation ledger: a list of claims, each with an owner, linked evidence, residual unknowns and a verifier, where "static graph facts create candidate obligations only" and a claim is `verified` only with a passing verifier. This handoff follows that idea in a table: each row is one candidate obligation with a disposition tag (the brief's Preserve / iOS-Redesign / Drop), an owner (the Swift type), evidence (opensky reference) and a verifier (the validation criterion).

**Every row is a candidate.** All evidence is static. No row is verified until its validation criterion passes as a test.

## Tags

- **Preserve**: port the behaviour and its constants as they are. Changing the value needs a reason written down.
- **iOS-Redesign**: keep the intent, change the mechanism, because the desktop mechanism does not exist or does not fit on iOS.
- **Drop**: do not port. Desktop-only, or replaced by a decision already made in the product spec.

## Target types

`CommandParser`, `SessionEpoch`, `ActionGuard`, `InferenceGateway` / `TieredRouter` are in `ios/Packages/OpenSkyCore`. "Voice (outside core)" and "Capture (outside core)" mean components in the app or extension targets that depend on Apple frameworks and so cannot live in the pure Swift package. Where a row names a pure helper inside one of those (for example an endpoint state machine), that helper can still be written dependency-free and unit-tested.

---

## 1. Voice endpointing

| ID | Invariant | Tag | opensky source | Target | Validation criterion |
|---|---|---|---|---|---|
| V1 | Audio is processed in fixed 20 ms mono PCM16 blocks; a block of any other size is rejected. | iOS-Redesign | `app/audio.js:5`, `app/speech.js:91` (O1.1, O1.2) | Voice (outside core) | If a client-side endpoint detector is kept, feeding it a block whose byte count is not `sampleRate / 25` changes no state. If SpeechAnalyzer supplies endpoints, this row is closed as not applicable and that decision is recorded. |
| V2 | End of command is 260 ms of continuous quiet when transcription is on-device (13 blocks). The 360 ms default (18 blocks) is for remote audio. | Preserve | `app/speech.js:32`, `app/speech.js:39` (O1.4, O1.5) | Voice (outside core) | With on-device transcription, 12 quiet blocks after speech do not submit and the 13th does. The constant is named, not inlined. |
| V3 | Speech onset is 4 consecutive loud blocks (80 ms); a 14-block (280 ms) pre-roll is kept so the first syllable is included. | Preserve | `app/speech.js:95-97` (O1.6) | Voice (outside core) | 3 loud blocks then 1 quiet block does not start an utterance. 4 loud blocks start one, and the submitted audio begins up to 14 blocks before the onset. |
| V4 | Loud means mean-square amplitude above 380² on the int16 scale. | iOS-Redesign | `app/speech.js:21` (O1.3) | Voice (outside core) | The threshold is a tunable with 380 as the documented starting value, and a device recording test shows no onset from 10 s of room noise (see ledger U1.1). |
| V5 | Speculative transcription may start before the endpoint (at 6 quiet blocks, 120 ms). Actions, screenshots and remote requests may not. | Preserve | `app/speech.js:117-122` (O1.7, O1.8) | Voice (outside core) | In a test with a recording spy, no capture, network or action call happens before the endpoint block, while a transcription call may. |
| V6 | Resumed speech cancels the speculative transcript; it is never used. | Preserve | `app/speech.js:105` (O1.10) | Voice (outside core) | Quiet for 6 blocks, then loud: the speculative task is cancelled and its late result does not reach `CommandParser`. |
| V7 | Speculative work is bounded: at most 2 early attempts per utterance and none for clips over 3 s. | Preserve | `app/speech.js:122` (O1.7) | Voice (outside core) | Three separate pauses in one utterance trigger at most two early transcriptions. |
| V8 | An utterance is force-submitted at 30 s (1500 blocks). | iOS-Redesign | `app/speech.js:138` (O1.11) | Voice (outside core) | An utterance cannot grow without limit: continuous loud input is submitted or cut at a documented cap. The cap value is chosen for SpeechAnalyzer, which has no 1-minute limit, and written in the spec. |
| V9 | Speech onset interrupts the running turn (barge-in). | Preserve | `app/chat-completions.js:69-72`, `app/gemini.js:280-283` (O1.6, O5.15) | `SessionEpoch` (called by Voice) | Onset during a running turn advances the epoch before any further action step executes. |
| V10 | Partial transcripts every 300 ms while speaking, for display only. | iOS-Redesign | `app/speech.js:51-69, 107-112` (O1.9) | Voice (outside core) | Volatile results from SpeechAnalyzer are shown in the UI and are never passed to `CommandParser` or `ActionGuard`. |
| V11 | Local `whisper-server` child process on a loopback port with a secret path. | Drop | `app/whisper.js` (O1.13) | none | No child process and no loopback server exist in the iOS app. WhisperKit, if added, runs in-process. |
| V12 | Server-side VAD at 260 ms for Gemini Live. | Drop | `app/gemini-wire.js:28, 120` (O1.12) | none | No realtime-socket provider is in the product spec. Reopen only if one is added. |

## 2. Deterministic commands and label sanitization

| ID | Invariant | Tag | opensky source | Target | Validation criterion |
|---|---|---|---|---|---|
| C1 | Normalize before matching: trim, lower-case, strip trailing `.!?`, collapse whitespace, strip the wake-word and politeness prefixes and a trailing "please". | Preserve | `app/commands.js:126-140` (O2.1) | `CommandParser` | "Hey OpenSky, could you scroll down please." parses to the same result as "scroll down". |
| C2 | Whole-utterance anchored matching only. No fuzzy match, no substring match. Unmatched input falls through unchanged. | Preserve | `app/commands.js:145-194`, `app/languages.js:84-85` (O2.2, O2.5) | `CommandParser` | "don't scroll down", "scroll down and click send" and "scrol down" all return no command. |
| C3 | Scroll grammar and amounts: bare / "more" / "again" is 600, "a little" / "a bit" is 200, a number is literal; up is negative. | Preserve | `app/shortcuts.js:60-72` (O2.4) | `CommandParser` | "scroll up" gives -600, "scroll down a little" gives 200, "scroll down 250" gives 250. Mapping of the unit to WKWebView points is stated once in the spec. |
| C4 | "a little more" repeats the last scroll direction at 200, only after a completed local scroll less than 15 s ago; memory is cleared on every parse. | Preserve | `app/commands.js:198-226` (O2.7) | `CommandParser` | With an injected clock: valid at 14.9 s, no command at 15 s; no command if the previous step was a model action or a failed scroll; no command on the second "a little more" unless the first completed. |
| C5 | `open <name>` is accepted only for an allowlisted target, after alias mapping. | iOS-Redesign | `app/commands.js:4-50, 162-174` (O2.2) | `CommandParser` | The allowlist is a fixed table of App Intents, universal links and in-app destinations. "open https://example.com" and "open anything else" return no command. |
| C6 | Key-chord grammar, aliases and the phrase-to-chord table (new tab, go back, select all, …). | iOS-Redesign | `app/commands.js:52-123`, `app/shortcuts.js:2-59` (O2.3, O2.6) | `CommandParser` | Each retained phrase maps to a named WKWebView action (back, forward, reload, new tab, find). Phrases with no iOS meaning are listed in the spec as dropped. No raw chord string reaches an executor. |
| C7 | `type <text>` keeps the text verbatim, including case and inner whitespace. | Preserve | `app/commands.js:146-147` (O2.2) | `CommandParser` | "type  Hello World" yields text "Hello World" with original case; text longer than 5000 characters is rejected by `ActionGuard`. |
| C8 | A locally parsed command costs zero model tokens only when the transcript is produced on-device. | Preserve | `app/chat-completions.js:89-115`, `app/main.js:1359-1404` (O2.9, O2.10) | `TieredRouter` | For any input that `CommandParser` matches, a test with a counting transport records zero gateway requests and zero frame captures. |
| C9 | A locally parsed command is still validated, and still reviewed if its action type requires review. | Preserve | `app/chat-completions.js:110`, `app/main.js:1047-1048` (O2.12, O2.13) | `ActionGuard` | A parsed `type` or `tap` command passes through `ActionGuard` validation and its confirmation rule; only non-reviewed actions (scroll, open) skip confirmation. |
| C10 | A transcript alone never authorizes an action on a model path; it can only narrow what the model may do. | iOS-Redesign | `app/gemini.js:339-348, 456-465` (O2.11) | `TieredRouter` | Not needed while Tier 0 handles parsed commands before any model call. If a streaming voice model is added, a model action whose type differs from the parsed command is rejected. |
| C11 | Label sanitizer: drop any label over 96 characters, with control or format characters, with credential prefixes, or matching the address / secret-word / 26-character-token / six-digit rules. | Preserve | `app/controls/map.js:12-21` (O2.14) | `ActionGuard` (label sanitizer helper) | Table-driven test: "Sign in" kept; "sk-abc", "ghp_x", "Bearer x", "a@b.co", "https://x", "Your code 123 456", a 26-character token, a label with U+200B, and a 97-character label all dropped. |
| C12 | Only interactive roles are mapped; at most 128 elements scanned and 48 shared with the model. | Preserve | `app/controls/map.js:3-11, 31, 73` (O2.15, O2.16) | `ActionGuard` (label sanitizer helper) | Given 200 DOM elements, at most 128 are considered and at most 48 rows appear in the prompt. The role set for WKWebView is written down. |
| C13 | Elements must be at least 3×3 units and fully inside the viewport to be mapped. | Preserve | `app/controls/map.js:40-48` (O2.15) | `ActionGuard` (label sanitizer helper) | A 2×2 element and an element straddling the viewport edge are excluded. |
| C14 | Shared labels are framed as untrusted data in the prompt, and native identifiers, input values and window titles are never shared. | Preserve | `app/controls/map.js:1-2, 75-78` (O2.15, O2.16) | `InferenceGateway` | The serialized hint contains only role, sanitized label and centre coordinates, preceded by a fixed untrusted-data sentence. A test asserts no `id`, `value`, `href` or URL field is present. |
| C15 | Sharing the control list with the model is opt-in. | Preserve | `app/main.js:1038-1039`, `app/providers.js:165` (O2.16) | `InferenceGateway` | With the setting off, the request body contains no hint part. |
| C16 | Hit testing and label lookup act only on a unique match. | Preserve | `app/controls/map.js:81-86, 108-120` (O2.17) | `ActionGuard` | Two overlapping elements at a point resolve to no target; two elements with the same label resolve to no target. |
| C17 | "point at / highlight X" draws a marker and never activates anything. | Preserve | `app/controls/map.js:88-107`, `app/controls/guard.js:117-136` (O2.18) | `CommandParser` | The parsed result is a highlight action type that the executor cannot turn into a tap. |
| C18 | Chinese command patterns and the multilingual phrasebook. | Drop | `app/commands.js:141-159`, `app/languages.js:86-112` (O2.2, O2.5) | none | English-only Tier 0 in 1.0. Reopen with the language review in ledger U2.4. |
| C19 | Desktop-only commands: bare `click` at the pointer, `record N seconds`, clipboard screenshot. | Drop | `app/commands.js:190-192`, `app/shortcuts.js:73-78` (O2.2, O2.3) | none | None of these phrases parse to a command. |

## 3. Action schema, guard and session counter

| ID | Invariant | Tag | opensky source | Target | Validation criterion |
|---|---|---|---|---|---|
| G1 | A batch has 1 to 8 actions. The cap is enforced in code, not only in the schema. | Preserve | `app/commands.js:244, 255-256, 287-288` (O3.1) | `ActionGuard` | 0 actions rejected, 8 accepted, 9 rejected, a non-array rejected. The same constant feeds the tool schema's `maxItems`. |
| G2 | One function tool (`type: "function"`), one required `steps` array, each step with a required `action` from a closed enum. | Preserve | `app/commands.js:245-285` (O3.2) | `ActionGuard`, `InferenceGateway` | An unknown action name is rejected. The emitted tool definition has `type` equal to `function` and never a vendor-specific tool type. |
| G3 | The action enum itself (14 desktop actions). | iOS-Redesign | `app/commands.js:227-242` (O3.2) | `ActionGuard` | The iOS enum is defined in the spec (for example tap, scroll, type, open, highlight, wait). Every case has a validation rule and a confirmation rule; a test enumerates all cases so adding one without rules fails. |
| G4 | Coordinates are normalized and display-independent; out-of-range and non-finite values are rejected. opensky's range is 0 to 1000 inclusive. | iOS-Redesign | `app/commands.js:243, 313-320` (O3.3, O3.4) | `ActionGuard` | The product spec fixes the range at [0, 1]. Tests: 0 and 1 accepted; -0.0001, 1.0001, NaN and infinity rejected. If the model is prompted in 0-1000, one conversion function exists and is tested at 0, 500 and 1000. |
| G5 | Regions need positive width and height and must not extend past the grid. | Preserve | `app/commands.js:321-327` (O3.4) | `ActionGuard` | In [0, 1] terms: `w > 0`, `h > 0`, `x + w <= 1`, `y + h <= 1`; a zero-width region and an overflowing region are rejected. Applies only if a region action is kept. |
| G6 | Normalized to pixel mapping clamps to the last pixel. | Preserve | `app/main.js:863-871` (O3.5) | `ActionGuard` (mapping helper) | For a viewport of width W, input 1.0 maps to W-1 and input 0 maps to 0; the result is never outside the viewport. |
| G7 | Text arguments are non-empty and at most 5000 characters. | Preserve | `app/commands.js:292-296` (O3.4) | `ActionGuard` | Empty text and 5001 characters rejected; 5000 accepted. |
| G8 | Scroll amount is an integer with absolute value at most 3000. | Preserve | `app/commands.js:306-307` (O3.4) | `ActionGuard` | 3000 accepted, 3001 rejected, 1.5 rejected. |
| G9 | `open` targets are validated against the allowlist and rewritten to the canonical name. | Preserve | `app/commands.js:297-301` (O3.4) | `ActionGuard` | A model `open` with an unlisted name is rejected; an alias is rewritten to its canonical identifier before execution. |
| G10 | Validation is a pure function, separate from the stateful guard, and runs on local and model actions alike. | Preserve | `app/commands.js:286-330`, `app/main.js:713` (O3.1, O2.13) | `ActionGuard` | The validator can be called with no session state and is invoked on every path to the executor; a test asserts no executor entry point bypasses it. |
| G11 | The model cannot approve its own action. Approval comes only from the user's physical input. | Preserve | `app/controls/guard.js:13-14`, `app/controls/review.js:133-136` (O3.7, O3.9) | `ActionGuard` | An extra `confirmed: true` field in a step is ignored or rejected. The approval API takes a token that only the confirmation sheet can mint. |
| G12 | Which actions need review is decided by action type; opensky reviews all clicks, typing and non-safe keys by default. | iOS-Redesign | `app/controls/guard.js:10-11, 23-28` (O3.6) | `ActionGuard` | The spec's rule (destructive send / delete / pay always confirmed) is implemented as a classifier with a test set. Because opensky has no such classifier, the fallback is stated: an action the classifier cannot label is treated as needing confirmation. |
| G13 | The user can set review to "clicks" or "never". | Drop | `app/controls/guard.js:80-88` (O3.8) | none | No setting, flag or stored preference disables confirmation of a destructive action. A test asserts confirmation is required under every configuration. |
| G14 | One confirmation at a time; a second request while one is pending is refused, not queued. | Preserve | `app/controls/review.js:68`, `app/main.js:719-720` (O3.9, O3.13) | `ActionGuard` | Requesting confirmation while one is pending returns denied without presenting a second sheet. |
| G15 | A confirmation expires (24 s) and expiry means denied. | Preserve | `app/controls/review.js:175` (O3.9) | `ActionGuard` | With an injected clock, an unanswered confirmation resolves to denied at the timeout. |
| G16 | Approval is valid only if the prompt was actually shown and the turn was not cancelled meanwhile. | Preserve | `app/controls/review.js:170` (O3.9) | `ActionGuard`, `SessionEpoch` | An approval delivered after the epoch advanced, or before the sheet reported it appeared, does not execute the action. |
| G17 | After approval, the target is re-checked and the action is refused if it changed since it was proposed. | iOS-Redesign | `app/controls/guard.js:189-195, 230-237` (O3.16) | `ActionGuard` | In WKWebView: the element at the tap point is re-resolved after confirmation and must be the same node (or its patch must match); otherwise the result is "target changed" and nothing is tapped. |
| G18 | An action that produced no visible change is not repeated; the rest of the batch is skipped and the model is told not to assume it worked. | Preserve | `app/controls/guard.js:4-9, 44-52, 167-171, 238-274`, `app/main.js:968` (O3.16, O3.17) | `ActionGuard` | Given a no-change result for step 2 of 4, steps 3 and 4 do not run, the tool result contains the "no visible change" text, and an identical retry in the next round is refused. |
| G19 | No-change detection samples once, waits 120 ms, and samples once more before deciding. | Preserve | `app/controls/guard.js:256-262` (O3.17) | `ActionGuard` | With an injected clock and frame source, a change that appears on the second sample counts as changed; exactly two samples are taken. |
| G20 | A monotonic cancellation counter. It is incremented only by cancel, never reset; every async step captures it and compares after each suspension. | Preserve | `app/main.js:174, 540, 741-808` (O3.11, O3.12) | `SessionEpoch` | `advance()` returns a strictly larger value every time under concurrent callers. A task holding an old token gets "stale" from `isCurrent(token)`. No API decrements or resets it. |
| G21 | Speech onset, a new command, Stop, and physical user input each advance the counter. | iOS-Redesign | `app/main.js:536-543, 604-624, 1371-1372` (O3.14) | `SessionEpoch` | Each of: voice onset, new typed or spoken command, Stop, user touch or scroll in the web view, app backgrounding, advances the epoch. The trigger list is in the spec and each has a test. Pointer-movement polling is replaced by touch events. |
| G22 | Only one batch executes per epoch. | Preserve | `app/main.js:719-727` (O3.13) | `ActionGuard`, `SessionEpoch` | Starting a second batch while one is running in the same epoch fails with "another action is pending". |
| G23 | A stale result is dropped silently; it does not surface an error or a completion to the user. | Preserve | `app/main.js:1386-1405`, `app/gemini.js:323-330` (O3.12, O5.7) | `SessionEpoch`, `TieredRouter` | A model response that arrives after the epoch advanced causes no action, no history write and no UI completion. |
| G24 | A separate counter invalidates observations taken while a confirmation was opened. | iOS-Redesign | `app/controls/review.js:60-61, 174, 213`, `app/main.js:1073-1076` (O3.10) | `SessionEpoch` | A frame whose capture overlapped the presentation of a confirmation sheet is discarded. Implemented either as a second counter or by advancing a sub-epoch on sheet presentation; the choice is recorded. |
| G25 | Fixed pacing between steps (55 ms; 400 ms for `wait`). | iOS-Redesign | `app/main.js:858, 966` (O3.18) | `ActionGuard` (executor) | A settle delay exists between steps and is injectable for tests. Values are re-measured for WKWebView. |
| G26 | Desktop input drivers, accessibility helpers, pointer tolerance modes, global approve shortcut, Electron review window. | Drop | `app/controls/review.js:113-208`, `app/input-guard.js`, `app/main.js:860-965` (O3.9, O3.14) | none | No pointer, keyboard-injection or private touch API is used. Confirmation is a native sheet. |

## 4. Inference gateway

| ID | Invariant | Tag | opensky source | Target | Validation criterion |
|---|---|---|---|---|---|
| P1 | Request shape: POST JSON with `model`, `stream`, `messages`, `tools` as a single `type: "function"` tool; bearer auth; redirects are errors. | Preserve | `app/chat-completions.js:158-184` (O4.4) | `InferenceGateway` | Against the mock gateway, the body has exactly one tool of type `function`, and a 3xx response is surfaced as an error and not followed. Provider-specific headers and fields from the product spec are added on top. |
| P2 | Each model round carries exactly one image, the newest. Earlier images are removed from the message list. | Preserve | `app/chat-completions.js:140-151, 243` (O4.6, O4.7) | `InferenceGateway` | After three tool rounds, the request body contains exactly one image part. |
| P3 | History is text only, capped (8 messages in opensky). | Preserve | `app/chat-completions.js:210-214` (O4.8) | `InferenceGateway` | History never contains an image part and never exceeds the configured cap; the oldest entries are dropped first. |
| P4 | A purely conversational follow-up is sent without a frame and without tools. | iOS-Redesign | `app/conversation.js:4-43`, `app/chat-completions.js:123-124, 171-172` (O4.17) | `TieredRouter` | Tier 1 text triage: a request classified as conversational produces a body with no image and no `tools`. Any request with a visual or action word is not classified as conversational. |
| P5 | Per-request timeout (90 s in opensky) combined with turn cancellation. | iOS-Redesign | `app/chat-completions.js:154-157` (O4.5) | `InferenceGateway` | Cancelling the turn cancels the in-flight request. Timeouts follow the spec's per-tier latency budgets, not 90 s. |
| P6 | At most 20 model rounds per user request. | Preserve | `app/chat-completions.js:136, 250` (O4.9) | `TieredRouter` | The 21st round is not sent; the turn ends with a "paused" result. |
| P7 | Exactly one tool call per response, with a non-empty ID and the expected name. | Preserve | `app/chat-completions.js:224-231`, `app/chat-stream.js:183-194` (O4.9, O4.14) | `InferenceGateway` | Two tool calls, a tool call with an empty ID, and a tool call with an unknown name are each rejected with no action executed. |
| P8 | A tool-call ID is executed at most once per turn. | Preserve | `app/chat-completions.js:232-234`, `app/gemini.js:443-450` (O4.9, O5.12) | `TieredRouter` | A second response reusing a call ID is rejected. |
| P9 | A batch identical to the previous one in the same turn is not executed again. | Preserve | `app/gemini.js:466-479` (O5.12) | `TieredRouter` | Two consecutive deep-equal batches: the second is skipped and reported as a duplicate; a third ends the turn. Batches consisting only of `wait` are exempt. |
| P10 | SSE framing: handles CR, LF and CRLF, separators split across chunks, multi-line `data:`, optional space after the colon, `[DONE]`. | Preserve | `app/chat-stream.js:23-79` (O4.12) | `InferenceGateway` (SSE parser) | Byte-level tests: a stream split at every possible byte offset yields the same events as the unsplit stream, including a split inside a multi-byte UTF-8 character and between CR and LF. |
| P11 | Invalid UTF-8 fails the stream. | Preserve | `app/chat-stream.js:28` (O4.12) | `InferenceGateway` (SSE parser) | A stream with an invalid byte sequence throws and dispatches no action. |
| P12 | Total stream size is capped (1 MiB). | Preserve | `app/chat-stream.js:1, 50` (O4.12) | `InferenceGateway` (SSE parser) | A stream exceeding the cap is aborted before buffering further data. |
| P13 | `event: error`, a chunk-level `error`, a refusal, a legacy `function_call`, a non-assistant role, a second choice, or a changed stream ID each invalidate the response. | Preserve | `app/chat-stream.js:62, 145-170` (O4.14) | `InferenceGateway` (SSE parser) | One fixture per condition; each results in an error and zero executed actions. |
| P14 | An action is committed only on an explicit matching `finish_reason` (`tool_calls` with parsable object arguments, or `stop` with no tool call). | Preserve | `app/chat-stream.js:198-211` (O4.14) | `InferenceGateway` (SSE parser) | A stream that ends after complete-looking JSON arguments but before `finish_reason` executes nothing and reports an incomplete response. |
| P15 | A dropped connection mid-stream is an incomplete response, never a partial success. | Preserve | `app/chat-stream.js:43-44, 213` (O4.13) | `InferenceGateway` (SSE parser) | Closing the mock connection mid-arguments yields an incomplete-response error. |
| P16 | Empty-`choices` chunks are skipped. | iOS-Redesign | `app/chat-stream.js:148` (O4.14) | `InferenceGateway` (SSE parser) | Usage-only chunks are parsed for token counts instead of discarded, and the parser still reads the final usage chunk when it arrives after `finish_reason` (ledger U4.2). |
| P17 | Tool calls returned as plain text are never executed. | Preserve | `app/chat-completions.js:7-22, 216-220` (O4.16) | `InferenceGateway` | A reply whose content is a JSON action plan and has no `tool_calls` executes nothing. |
| P18 | Error messages shown to the user are fixed strings chosen by error class; raw transport errors and JSON parse errors are never shown or logged, because they can contain the key or model text. | Preserve | `app/chat-completions.js:24-58`, `app/chat-stream.js:10-16` (O4.11) | `InferenceGateway` | A simulated error whose description contains the API key produces user-facing and logged text that does not contain the key. |
| P19 | No automatic HTTP retry and no cross-provider failover; a failed request ends the turn. | iOS-Redesign | `app/chat-completions.js:188-196, 253-257` (O4.10) | `TieredRouter` | The spec requires failover. Constraint carried over from opensky: a request is retried or failed over only if no action from that response was executed, and the retried request is rebuilt with a fresh frame. Test: failover after a 503 executes each action at most once. |
| P20 | Status mapping for 401, 402 and 429 to distinct user messages. | Preserve | `app/chat-completions.js:188-196` (O4.10) | `InferenceGateway` | Each status produces its own error case; extended with the spec's provider codes. |
| P21 | Models are offered only if the catalog entry declares image input and tool support as real arrays; malformed entries are skipped. | Preserve | `app/providers.js:261-282` (O4.3) | `InferenceGateway` | A catalog entry where a capability field is a string instead of an array is excluded. Covers the mock gateway's mismatched-modalities fixture. |
| P22 | Model IDs are validated against a strict pattern before use. | Preserve | `app/providers.js:131-139` (O4.2) | `InferenceGateway` | An ID with a control character, a space, or more than 160 characters is rejected. |
| P23 | Keys are stored only with OS encryption and kept out of the environment of other processes. | iOS-Redesign | `app/providers.js:37-49, 225-236` (O4.1) | `ComplianceConfig` (Keychain protocol) | Keys are read and written only through the Keychain protocol; a test double shows no write to UserDefaults or an App Group container. |
| P24 | Lowering the review level does not survive a change of provider or API root. | Drop | `app/providers.js:148-181` (O3.8) | none | Follows from G13: there is no review level to reset. |
| P25 | Provider table, key-prefix heuristics, OpenRouter `X-Title` header and `reasoning.effort` option, Electron `safeStorage`. | Drop | `app/providers.js:5-67, 196-224`, `app/openrouter.js:13-25` (O4.1, O4.4) | none | Providers and headers come from the product spec, not from opensky. |

## 5. Capture loop

| ID | Invariant | Tag | opensky source | Target | Validation criterion |
|---|---|---|---|---|---|
| F1 | One capture at a time; a caller that needs a frame waits for the in-flight capture and then takes its own. | Preserve | `app/gemini.js:56-72` (O5.4) | Capture (outside core) | Two concurrent frame requests never overlap in the capture spy, and the second request's frame is captured after the first completes. |
| F2 | Unchanged background frames are not sent. opensky compares encoded JPEG strings for equality. | iOS-Redesign | `app/gemini.js:83, 92` (O5.2) | Capture (outside core) | A perceptual delta replaces string equality. Test: two frames of a static screen that differ only by encoder noise are "unchanged"; a frame with a new button is "changed". |
| F3 | Background frames are sent at most once per interval (1000 ms). | Preserve | `app/gemini.js:11, 66-70, 84-91` (O5.3) | Capture (outside core) | With an injected clock, no two background frames are forwarded less than the interval apart; a frame that changes early is re-captured at the interval, not sent stale. |
| F4 | The frame paired with a tool result is captured after the action completes, never before. | Preserve | `app/gemini.js:41-42, 526-534` (O5.1, O5.5) | Capture (outside core), `TieredRouter` | Ordering test with timestamps: for every tool round, frame capture start time is later than the action completion time. |
| F5 | A requested (non-background) frame is always delivered even if identical to the previous one. | Preserve | `app/gemini.js:77-82` (O5.5) | Capture (outside core) | A post-action frame request on an unchanged screen still returns a frame. |
| F6 | A frame is discarded if the epoch advanced or a confirmation opened while it was being captured. | Preserve | `app/main.js:1067-1079` (O5.8) | Capture (outside core), `SessionEpoch` | Advancing the epoch during capture yields no frame to the caller. |
| F7 | A frame captured by post-action verification may be reused for the next model round only if very recent (180 ms). | Preserve | `app/controls/guard.js:150-154, 266` (O5.8) | Capture (outside core) | With an injected clock, the cached frame is used at 179 ms and a new capture is made at 180 ms. The cache is single-use. |
| F8 | Tolerant patch comparison for a tap target: 240×108 patch, per-pixel RGB difference above 84, at most 0.3 % of pixels (cap 320) may differ. | iOS-Redesign | `app/controls/review.js:12-58` (O5.9) | Capture (outside core), consumed by `ActionGuard` | A pure comparison function with these three parameters as inputs. Tests: identical patches match; a blinking-caret difference matches; a replaced button does not; different patch sizes do not. Parameters are re-tuned for the iOS frame format (ledger U5.2). |
| F9 | Frames are downscaled (longest side 1440) and JPEG-encoded at quality 78 before upload. | iOS-Redesign | `app/bar.js:333-352`, `app/main.js:659-661` (O5.10) | Capture (outside core) | Output size and encoding follow the product spec (720p path under the extension memory ceiling). A test asserts no frame larger than the configured bound reaches the gateway. |
| F10 | A capture request has a timeout and fails rather than hanging. | Preserve | `app/main.js:663-676` (O5.10) | Capture (outside core) | A capture source that never delivers produces a timeout error within the configured bound. |
| F11 | Upload backlog is bounded; if input is piling up the session fails instead of acting on old input. | iOS-Redesign | `app/gemini.js:274-276` (O5.14) | Capture (outside core) | The App Group / IPC frame queue has a fixed depth and drops the oldest frame; a frame older than a stated age is never sent with a request. |
| F12 | A turn has a deadline (30 s), extended only by time spent in actual typing. | iOS-Redesign | `app/gemini.js:299-317` (O5.13) | `TieredRouter` | A turn with no progress for the configured period ends with a timeout; time spent waiting on a confirmation sheet does not silently extend it beyond the sheet's own expiry. |
| F13 | Connection retry happens only before a session exists, once, and never replays input or actions. | Preserve | `app/gemini.js:156-167, 185, 207` (O5.16) | `TieredRouter` | Same criterion as P19: retry and failover never cause a second execution of an action. |
| F14 | Gemini Live WebSocket protocol, session resumption, `NON_BLOCKING` tool handling, `goAway` renewal, OCR label refinement. | Drop | `app/gemini.js:101-258, 363-434`, `app/gemini-wire.js` (O5.17, U5.3, U5.4) | none | No WebSocket realtime provider in 1.0. |
| F15 | `getDisplayMedia` capture at 24 fps drawn to a canvas. | Drop | `app/bar.js:283-303` (O5.10) | none | Capture uses ScreenCaptureKit or ReplayKit as decided in the product spec. |

---

## Things the brief asks for that opensky does not have

These are new design. They have no opensky source and must not be described as ported.

| Item | Why it is new | Where it goes |
|---|---|---|
| Destructive-action classifier (send / delete / pay) | opensky reviews by action type and explicitly declines to infer intent from labels (O3.6, O3.7). | `ActionGuard`; spec and adversarial tests needed (ledger U3.3). |
| Non-bypassable confirmation | opensky lets the user turn review down or off (O3.8). | `ActionGuard` (row G13). |
| [0, 1] coordinate range | opensky uses 0 to 1000 (O3.3). | `ActionGuard` (row G4). |
| Provider failover and retry on 404 / 503 / timeout | opensky fails the turn and retries nothing (O4.10). | `TieredRouter` (row P19), constrained by the no-replay rule. |
| Usage and cost telemetry from the stream | opensky discards usage-only chunks (O4.14). | `InferenceGateway` (row P16). |
| Perceptual changed-frame filter | opensky uses byte equality for frame skipping (O5.2). | Capture (row F2). |
| `stop` and `pause` as spoken commands | Not present in opensky's grammar (O2.8). | `CommandParser`, if wanted; they should advance `SessionEpoch` and never reach a model. |

## Open unknowns that block a "verified" status

Carried from the ledger; each is `open`.

| Unknown | Blocks rows | Next check |
|---|---|---|
| U1.1 loudness and onset constants on iPhone hardware | V3, V4 | Device recordings in quiet and noisy rooms. |
| U1.2 whether SpeechAnalyzer supplies endpoints | V1, V2, V8 | Read the iOS 26 SDK reference on a Mac. |
| U2.1 iOS equivalents of desktop chords and apps | C5, C6 | Map each phrase to a WKWebView action or App Intent, or drop it. |
| U2.2 six-digit rule over-filtering | C11 | Run the sanitizer over real page labels. |
| U3.3 destructive classifier is undefined | G12 | Write its spec and test set. |
| U4.1, U4.2 provider stream quirks and trailing usage | P10-P16 | Run the Swift parser against the mock gateway fixtures. |
| U5.2 patch thresholds for iOS frames | F2, F8 | Tune on captured frame pairs. |
| Swift toolchain | all | None of these criteria has been executed. They are written as test statements for `swift test` on macOS. |
