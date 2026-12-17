# UX brief and states

Companion to `docs/product-spec-1.0.md`, which wins if the two disagree. This file defines screens, states and exact copy for the surfaces that carry compliance or safety weight. Nothing here is built yet (Stage 3 onward).

Copy in code blocks is the exact string to ship in English. Change it here first, then in the app. The product name is unsettled; `{App}` is a placeholder.

Conventions for every surface:
- Dynamic Type up to the largest accessibility size without truncating consent or confirmation text (scroll instead).
- VoiceOver labels are given where they differ from visible text.
- No information is carried by color alone.
- Minimum touch target 44 x 44 pt.

## 1. Onboarding

**Trigger.** First launch, or any launch where onboarding was not completed.

**Shown.** Three pages, then the consent gate (section 2), then permissions.

Page 1:
```
{App} sees what you share and hears what you say.
It explains what is on screen and helps you through it, step by step.
```

Page 2:
```
What it can do
• Guide you by voice and on-screen hints in any app
• Act for you inside its own browser
• Run Shortcuts and app actions you allow

What it cannot do
• Tap or type inside other apps
• See your screen unless you start sharing
```

Page 3:
```
Simple commands stay on your iPhone.
"Scroll down", "stop" and "pause" never leave the device.
Harder requests need cloud AI. You decide next.
```

Buttons: `Continue` on pages 1-2, `Review AI data use` on page 3.

After the consent gate, permission pages appear one at a time, each with a pre-prompt before the system dialog:

| Permission | Pre-prompt copy | If denied |
|---|---|---|
| Microphone | `{App} needs the microphone to hear your requests. Audio is transcribed on your iPhone and is not uploaded.` | Voice disabled; typed input still works |
| Speech recognition | `Speech is turned into text on your iPhone.` | Voice disabled; typed input still works |
| Screen sharing | `You choose what to share each time. Sharing stops when you tap Stop.` | Requested later, when the user first starts a session |

**Allowed actions.** Continue, Back (not on page 1), and on permission pages `Allow` / `Not now`.

**Exit conditions.** All pages seen and the consent gate answered (either way). Onboarding does not require granting any permission.

**Accessibility.** Pages are a single scrolling column, not a swipe-only carousel; `Continue` is always reachable by VoiceOver. Bulleted lists are read as lists.

## 2. AI consent gate (Guideline 5.1.2(i))

**Trigger.** Any of:
- End of onboarding page 3.
- The first attempt to make a cloud call while consent is not granted.
- A consent-version bump (a provider or a transmitted data type was added or changed).

**Shown.** A full-screen blocking view. It is not a sheet, alert or banner. It cannot be dismissed by swipe, tap-outside, back gesture or timeout. There is no close button. A dismissible banner is forbidden as a consent mechanism.

Title:
```
Allow cloud AI?
```

Body:
```
To answer requests that can't be handled on your iPhone, {App} sends data to two AI services:

Surplus Intelligence (ZDR providers)
Requests are routed only to providers labelled zero data retention.

AkashML (managed non-community open-weight models)
Community-hosted models are never used for your data.

What is sent
• Downscaled screenshots of the screen you are sharing
• Text you type and transcripts of what you say

What is not sent
• Audio recordings
• Anything while you are not sharing or have paused

You can withdraw this at any time in Settings > AI data use. Without it, {App} still works with on-device commands only.
```

Buttons, equal visual weight, stacked:
```
Allow cloud AI
```
```
Use on-device only
```

Links below the buttons: `Privacy policy`, `How data is handled`.

**Allowed actions.** Tap one of the two buttons; open either link (returns to the gate). Nothing else.

**Rules.**
- Acceptance is a tap on `Allow cloud AI`. Voice input does not accept consent. Nothing is preselected.
- The accept button is enabled as soon as the screen appears; the body text scrolls if it does not fit. Do not gate the decline button behind scrolling.
- The record stored on acceptance: consent version, timestamp, edition. No cloud call may be issued unless the stored version equals the current version.
- Both providers are named up front so that provider failover (section 6) needs no second consent.
- The same gate is used in `APPSTORE_EDITION` and `OPENSOURCE_EDITION`. Bringing your own key does not replace consent.

**Exit conditions.**
- `Allow cloud AI` -> consent granted; continue to where the user was going.
- `Use on-device only` -> consent declined; app enters on-device-only mode. The gate reappears only when the user next asks for something that needs the cloud, or from Settings.
- App killed while the gate is up -> consent remains not granted; gate shows again when triggered.

**Withdrawal.** Settings > AI data use shows the same body text and a `Turn off cloud AI` button. Turning it off takes effect immediately: SessionEpoch advances, in-flight requests are cancelled, state becomes declined.

**Accessibility.** VoiceOver focus starts on the title. Provider names are headings. Both buttons have the visible text as label; hint for accept: `Sends screenshots and text to Surplus Intelligence and AkashML when needed.` Button order and weight do not nudge: no "recommended" badge, no dimmed decline.

## 3. Recording state: Live Activity and Dynamic Island

**Trigger.** Screen sharing starts. A Live Activity runs for exactly as long as capture is active; if the Live Activity cannot start, the session still shows the system recording indicator and an in-app status bar.

**Shown.**

| Presentation | Content |
|---|---|
| Compact leading | Filled record glyph |
| Compact trailing | Status glyph for the current sub-state |
| Minimal | Record glyph |
| Expanded | Status line, elapsed time, `Pause` and `Stop` buttons |
| Lock Screen | Status line, elapsed time, `Pause` and `Stop` buttons |

Status line by sub-state:

| Sub-state | Copy | Meaning |
|---|---|---|
| Watching | `Sharing screen` | Capture active, idle |
| Listening | `Listening` | Speech detected |
| Thinking | `Thinking` | A cloud request is in flight |
| Acting | `Acting in browser` | Executing approved actions |
| Needs you | `Waiting for your confirmation` | Destructive-action sheet is pending |
| Paused | `Paused. Nothing is being sent.` | Capture and cloud calls suspended |
| Offline | `Offline. On-device commands only.` | No network |
| On-device only | `On-device only` | Consent not granted |

Button labels: `Pause` / `Resume`, `Stop`.

**Allowed actions.** Pause, Resume, Stop, tap to open the app. The buttons never trigger or confirm an agent action; in particular `Needs you` can only be resolved in the app.

**Rules.**
- `Pause` and `Stop` advance SessionEpoch, so anything in flight is dropped.
- The indicator must never show a non-recording state while frames are being captured.
- `Stop` ends capture, ends the Live Activity and returns the app to idle.

**Exit conditions.** User taps Stop; the system ends the broadcast or stream; the app is terminated (the Live Activity is ended on next launch if it survived).

**Accessibility.** Compact glyphs have labels: `{App} is sharing your screen`, plus the sub-state. Sub-state changes are distinguished by glyph shape, not only color. Elapsed time is not announced every second.

## 4. Destructive-action confirmation sheet

**Trigger.** ActionGuard classifies a proposed action as destructive: send, delete or pay. This applies in Mode A and Mode B. Execution of the whole batch halts at that action until the sheet is resolved.

**Shown.** A modal sheet over the app. If the app is in the background, the Live Activity shows `Waiting for your confirmation` and a notification asks the user to open the app; the sheet is never rendered on the Lock Screen or in the Dynamic Island.

Title, by class:
```
Send this?
```
```
Delete this?
```
```
Pay this?
```

Body template:
```
{App} is about to {verb} {object} {destination}.
```
Followed by a read-only preview of exactly what will happen: the full message text and recipient for send, the item name and count for delete, the amount, currency and payee for pay. If any of these cannot be determined, show `Details unavailable` and the raw target; the confirm button stays available but the title gains `{App} can't show what this will do.`

Footer:
```
This needs your tap. It can't be confirmed by voice.
```

Buttons:
```
Send
```
(or `Delete`, or `Pay {amount}`) and
```
Cancel
```

**Allowed actions.** Tap confirm, tap Cancel, swipe down (same as Cancel).

**Rules (non-bypassable).**
- Only a physical tap on the confirm button confirms. Voice ("yes", "do it"), model output, App Intents, Shortcuts, Live Activity buttons and Mode B messages cannot confirm.
- Activation through VoiceOver, Switch Control or Voice Control's system-level tap counts as a physical tap: it is the user operating the control through the OS, not the agent's voice pipeline.
- There is no "don't ask again", no per-site allowlist, no setting that disables the sheet.
- One sheet per destructive action. A batch with two destructive actions shows two sheets in order.
- The confirmation is bound to the action and the SessionEpoch it was shown under. If the epoch advances (the user speaks, scrolls or touches the content behind) the sheet closes as cancelled and the action is dropped.
- The confirm button is disabled for the first 0.5 s to prevent accidental taps carried over from prior interaction.
- No auto-confirm on timeout. After 60 s without input the sheet closes as cancelled.
- The agent's voice pipeline is muted for command execution while the sheet is up; speech is treated as barge-in (cancel), never as confirmation.

**Exit conditions.**
- Confirm -> the action executes once; the batch continues.
- Cancel, swipe, timeout, epoch change, app backgrounded for more than 60 s -> action dropped, remainder of the batch dropped, agent told the user declined.

**Accessibility.** Focus lands on the title, not on the confirm button. The preview is fully readable by VoiceOver. Confirm label includes the object, for example `Send message to Alex`. Delete and Pay use the destructive button role. The 0.5 s delay is announced as `dimmed` then enabled; it does not move focus.

## 5. Offline mode

**Trigger.** Network path becomes unsatisfied, or a cloud request fails with a connectivity error and the path monitor confirms no connection.

**Shown.** A persistent, non-blocking bar at the top of the session view:
```
Offline. On-device commands still work.
```
Tapping it opens a short list:
```
Works offline
• Scroll, open, stop, pause and other simple commands
• On-device speech recognition

Needs a connection
• Understanding what is on screen
• Multi-step help
```

When the user asks for something that needs the cloud:
```
That needs a connection. I'll be ready when you're back online.
```

**Allowed actions.** Tier 0 commands, Pause, Stop, open Settings. Requests are not queued for later sending: a queued screen request would act on a stale screen.

**Rules.** Capture may continue locally but no frame is buffered for upload. The Live Activity shows `Offline. On-device commands only.`

**Exit conditions.** Connectivity returns -> bar is replaced for 3 s by `Back online` and then removed. A pending destructive sheet is unaffected by connectivity changes.

**Accessibility.** Entering and leaving offline are each announced once. The bar is a button with hint `Shows what works offline`.

## 6. Provider failover banner

**Trigger.** InferenceGateway completes a turn on a tier's failover provider instead of its primary (for example Tier 1 falls from Surplus Intelligence to AkashML after 404, 503 or timeout).

**Shown.** A non-blocking banner in the session view. It is informational; consent already covers both providers, so it is not a consent mechanism and may be dismissed.

Failover succeeded:
```
Surplus Intelligence is unavailable. Using AkashML for now.
```
(provider names swap when the direction is reversed)

Primary recovered:
```
Back on Surplus Intelligence.
```

No provider can take the request while honoring the privacy rules (ZDR unavailable and the failover model is blocked or also failing):
```
Cloud AI is unavailable right now. Your data was not sent to any other provider. On-device commands still work.
```
with a `Try again` button.

**Allowed actions.** Dismiss; `Details` (opens Settings > AI data use > Recent activity, showing provider, tier and status per turn, with no content); `Try again` on the unavailable variant.

**Rules.**
- Show at most one failover banner per provider change, not one per request.
- Never describe a fallback to a non-ZDR Surplus seller or a community-hosted AkashML model as an option; those paths do not exist.
- The banner auto-hides after 6 s, except the unavailable variant, which stays until dismissed or resolved.
- Failover does not interrupt a pending destructive sheet.

**Exit conditions.** Dismissed, timed out, or replaced by the recovered or unavailable variant.

**Accessibility.** Announced politely (does not interrupt speech in progress). Auto-hide is suspended while VoiceOver focus is on the banner. The banner does not steal focus.

## 7. State transitions

Top-level app states. Sub-states of `Sharing` are listed in section 3.

| # | From | Event | Guard | To | Side effects |
|---|---|---|---|---|---|
| 1 | FirstLaunch | App opens | - | Onboarding | - |
| 2 | Onboarding | Page 3 `Review AI data use` | - | ConsentGate | - |
| 3 | ConsentGate | Tap `Allow cloud AI` | - | Permissions or prior destination | Store consent version and time |
| 4 | ConsentGate | Tap `Use on-device only` | - | Permissions or Idle (on-device only) | Store declined |
| 5 | ConsentGate | Swipe, back, tap outside, timeout | - | ConsentGate | None; gate cannot be dismissed |
| 6 | Permissions | All pages answered | - | Idle | - |
| 7 | Idle | Start sharing | Screen share granted in picker | Sharing/Watching | Start capture, start Live Activity |
| 8 | Sharing/Watching | Speech detected | - | Sharing/Listening | - |
| 9 | Sharing/Listening | Utterance ends, Tier 0 match | - | Sharing/Acting or Watching | Execute locally, 0 tokens |
| 10 | Sharing/Listening | Utterance ends, needs cloud | Consent granted and online | Sharing/Thinking | Issue request stamped with epoch |
| 11 | Sharing/Listening | Utterance ends, needs cloud | Consent not granted | ConsentGate | Request held, not sent |
| 12 | Sharing/Listening | Utterance ends, needs cloud | Offline | Sharing/Offline | Say the offline line; request dropped |
| 13 | Sharing/Thinking | Response arrives | Epoch current, ActionGuard passes, no destructive action | Sharing/Acting | Execute batch (max 8) |
| 14 | Sharing/Thinking | Response arrives | Epoch stale | Sharing/Watching | Drop response |
| 15 | Sharing/Thinking | Response arrives | ActionGuard rejects | Sharing/Watching | Drop batch, tell user |
| 16 | Sharing/Thinking or Acting | Next action is destructive | - | Sharing/NeedsYou | Present confirmation sheet |
| 17 | Sharing/NeedsYou | Physical tap on confirm | Epoch current | Sharing/Acting | Execute that action once |
| 18 | Sharing/NeedsYou | Cancel, swipe, 60 s timeout, epoch change | - | Sharing/Watching | Drop action and rest of batch |
| 19 | Sharing/NeedsYou | Voice "yes" or any non-tap confirmation | - | Sharing/Watching | Treated as barge-in: epoch advances, action dropped |
| 20 | Sharing/Thinking | Primary fails (404, 503, timeout) | Failover target allowed by privacy rules | Sharing/Thinking | Retry on failover provider, show failover banner |
| 21 | Sharing/Thinking | Primary fails | No allowed target | Sharing/Watching | Show unavailable banner; nothing sent elsewhere |
| 22 | Sharing/any | Touch, scroll or barge-in | - | Sharing/Listening or Watching | Epoch advances; in-flight work cancelled |
| 23 | Sharing/any | Tap Pause | - | Sharing/Paused | Epoch advances; capture and cloud suspended |
| 24 | Sharing/Paused | Tap Resume | - | Sharing/Watching | - |
| 25 | Sharing/any | Network lost | - | Sharing/Offline | Offline bar; cancel in-flight requests |
| 26 | Sharing/Offline | Network back | - | Sharing/Watching | `Back online` for 3 s |
| 27 | Sharing/any | Tap Stop, or system ends capture | - | Idle | End capture and Live Activity; epoch advances |
| 28 | Any | Consent withdrawn in Settings | - | Same state, on-device only | Epoch advances; cloud calls blocked |
| 29 | Any | Consent version bumped by update | - | ConsentGate at next cloud need | Stored consent no longer valid |

## 8. Decisions made here that the brief did not settle

Recorded so the owner can overrule them:

1. Declining consent leaves a working on-device-only app rather than blocking the app.
2. Consent is versioned and re-requested when a provider or data type changes.
3. Assistive-technology activation (VoiceOver, Switch Control, Voice Control) counts as the physical tap.
4. Destructive sheet: 0.5 s arming delay, 60 s timeout that cancels, epoch change cancels.
5. Offline requests are dropped, not queued.
6. The failover banner is informational and dismissible; this does not conflict with the ban on dismissible banners, which applies to consent.
7. All copy strings.
