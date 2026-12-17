# Mock inference gateway

A local stand-in for the Surplus Intelligence and AkashML HTTP APIs, so the
client's routing, failover, privacy and telemetry code can be tested without
keys, cost or network.

- Zero npm dependencies: Node 22+ built-ins only, nothing to install.
- Deterministic: no randomness, no clock in responses, fixed `created` value,
  ids from a per-server request counter.
- Binds to `127.0.0.1` only and never makes an outbound request.

**Everything about the two real APIs here is an assumption.** The model ids
come from the product brief. Error body shapes, status and code pairings,
model metadata field names and telemetry header values could not be checked
against the live services. They all live in the `FIXTURES` block at the top of
`server.js`; reconcile that block against the real APIs before relying on it.
The assumptions are listed at the end of this file.

## Run

```sh
node bridge/mock-gateway/server.js          # port 8787
node bridge/mock-gateway/server.js 9000     # given port
node bridge/mock-gateway/server.js 0        # free port, printed on stdout
node --test "validation/*.test.mjs"         # tests (same as: npm test)
```

`node --test validation/` (a bare directory) does not work on Node 22: it
tries to load the directory as a module. Use the glob.

In-process:

```js
import { startMockGateway } from './bridge/mock-gateway/server.js';

const gw = await startMockGateway();   // or { port: 9000 }; default 0 = free port
// gw.server, gw.port, gw.baseUrl, gw.surplusBaseUrl, gw.akashBaseUrl
await gw.close();                      // also drops keep-alive sockets
```

## Vendor separation

One port, two path prefixes. Point each client's base URL at its prefix; the
vendor-relative paths are then exactly the ones in the brief.

| Vendor | Real base URL | Mock base URL |
| --- | --- | --- |
| Surplus Intelligence | `https://api.surplusintelligence.ai` | `http://127.0.0.1:PORT/surplus` |
| AkashML | `https://api.akashml.com` | `http://127.0.0.1:PORT/akash` |

## Routes

| Method | Path | Purpose |
| --- | --- | --- |
| POST | `/surplus/zdr/min{N}/v1/chat/completions` | Surplus chat completion with discount floor N (`min50`, `min55`, `min60`, ...) |
| POST | `/surplus/zdr/v1/chat/completions` | Same, no floor |
| POST | `/surplus/min{N}/v1/chat/completions`, `/surplus/v1/chat/completions` | Non-ZDR path: always `400 mock_non_zdr_path` |
| GET | `/surplus/v1/models` | Surplus model list |
| POST | `/akash/v1/chat/completions` | AkashML chat completion (OpenAI format) |
| POST | `/akash/anthropic/v1/messages` | AkashML Anthropic-format messages |
| GET | `/akash/v1/models` | AkashML model list with `data_policy` |
| GET | `/__mock/health` | `{ "ok": true }` |
| GET | `/__mock/last-request` | The most recent vendor POST, as the mock saw it |
| POST | `/__mock/reset` | Reset the request counter and the last-request record |

Anything else is `404 mock_route_not_found`.

POST routes need `Authorization: Bearer <anything>` (the Anthropic route also
accepts `x-api-key`), otherwise `401 missing_api_key`. Use a dummy value such
as `mock-key`; never a real key. GET routes need no auth. A body that is not
a JSON object is `400 invalid_request`.

## Models

Surplus (`GET /surplus/v1/models`), each with `input_modalities`,
`supported_features` and `zdr`:

| id | input_modalities | supported_features | zdr |
| --- | --- | --- | --- |
| `gpt-6-luna` | text | tools, streaming | true |
| `deepseek-v4.1-flash-1017` | text | tools, streaming | true |
| `glm-5.3-flashx` | text, image | vision, tools, streaming | true |
| `kimi-k3.1-pro` | text, image | vision, tools, streaming | true |
| `gpt-6.2-astra` | text, image | vision, tools, streaming, reasoning | true |
| `claude-sonnet-5.5` | text, image | vision, tools, streaming, reasoning | true |
| `mock-mismatch-vision` | text | **vision**, tools, streaming | true |
| `mock-no-zdr-seller` | text | tools, streaming | false |

`mock-mismatch-vision` is the mismatch fixture: it advertises the `vision`
feature without `image` in `input_modalities`. It is the only model for which
`supported_features.includes("vision") !== input_modalities.includes("image")`.

AkashML (`GET /akash/v1/models`), each with `input_modalities` and `data_policy`:

| id | data_policy |
| --- | --- |
| `openai/gpt-oss-20b` | managed |
| `Qwen/Qwen4-35B-A3B` | managed |
| `Qwen/Qwen3.8-27B` | managed |
| `zai-org/GLM-5.3` | managed |
| `mock-community/hermes-8b` | community |

```json
"data_policy": { "hosting": "managed",   "label": "Managed",                 "zdr": true,  "container_isolation": true }
"data_policy": { "hosting": "community", "label": "Community-Hosted Models", "zdr": false, "container_isolation": false }
```

**`--` slash aliasing.** On both AkashML POST routes a model id may use `--`
in place of `/` (`Qwen--Qwen4-35B-A3B` is `Qwen/Qwen4-35B-A3B`). The response
`model` is always the canonical `/` form. The brief only says "(-- slash
aliasing)"; this reading is an assumption to confirm with AkashML.

## Success responses

Content is `[mock:<model id>] <first 120 chars of the last user message>`
(or `ok` if there is none). `usage` is derived from string lengths (chars / 4,
rounded up), so the same request always yields the same numbers.

**Tool call trigger.** A reply is a function tool call instead of text when
at least one usable tool was supplied, `tool_choice` is not `"none"`, and one
of these holds:

1. `tool_choice` forces a tool (`{"type":"function","function":{"name":"X"}}`,
   or Anthropic `{"type":"tool","name":"X"}`): calls X with `{}`.
2. The last user message contains `[mock:tool_call]` (first tool, `{}`),
   `[mock:tool_call NAME]`, or `[mock:tool_call NAME {"json":"args"}]`.
   An unknown NAME falls back to the first tool; invalid JSON falls back to `{}`.
3. `tool_choice` is `"required"` (Anthropic `{"type":"any"}`): first tool, `{}`.

**Streaming.** `stream: true` returns `text/event-stream` with OpenAI
`chat.completion.chunk` events: a role delta, one content delta per word (or
two `tool_calls` deltas), a delta carrying `finish_reason`, then, only if
`stream_options.include_usage` is `true`, a chunk with `choices: []` and
`usage`, then `data: [DONE]`. The Anthropic route streams `message_start`,
`content_block_start`, `content_block_delta`, `content_block_stop`,
`message_delta`, `message_stop`.

## Surplus behaviour

Response headers:

| Header | On | Value |
| --- | --- | --- |
| `Inference-Id` | every chat response, errors included | `inf-mock-000001`, counting up per server |
| `x-si-attempts` | every chat response, errors included | `1` |
| `x-si-buyer-cost-micro` | success only | `prompt_tokens * 2 + completion_tokens * 8` |
| `x-si-served-by` | success only | `mock-zdr-seller-1` |
| `x-mock-zdr` | every chat response | `true` or `false` (was `/zdr` in the path) |
| `x-mock-min-discount` | when the path has `min{N}` | N |
| `x-mock-route-objective` | when sent | echo of request header `X-SI-Route-Objective` |
| `x-mock-max-latency-ms` | when sent | echo of body `si_route.max_latency_ms` |
| `x-mock-tools-stripped` | success only | number of tools removed |

When streaming, all headers (including the cost) are sent before the body.

Request rules, checked in this order and before any fault:

| Rule | Failure |
| --- | --- |
| Path contains `/zdr` | `400 mock_non_zdr_path` |
| Header `X-SI-Mask-Secrets` is exactly `on` | `400 mock_mask_secrets_required` |
| Body has no `store: true` | `400 zdr_incompatible_parameter`, `param: "store"` |
| Body has no `prompt_cache_retention` (any value) | `400 zdr_incompatible_parameter`, `param: "prompt_cache_retention"` |
| `si_route.max_latency_ms`, if present, is a positive integer | `400 invalid_request`, `param: "si_route.max_latency_ms"` |

`X-SI-Route-Objective` and `si_route.max_latency_ms` are not required, only
echoed, so a test asserts their presence through the `x-mock-*` headers or
`/__mock/last-request`. `max_latency_ms` does not change the response.

**Tool stripping.** Tools whose `type` is not `"function"` are removed. If
anything was removed and the request had a `tool_choice`, it is reset: to
`"auto"` if a function tool survives, otherwise dropped. The outcome is in
`/__mock/last-request`:

```json
{
  "tools_received": ["computer_20241022", "function", "bash_20241022"],
  "tools_stripped": ["computer_20241022", "bash_20241022"],
  "tools_effective": [{ "type": "function", "function": { "name": "tap" } }],
  "tool_choice_received": { "type": "function", "function": { "name": "tap" } },
  "tool_choice_effective": "auto",
  "tool_choice_reset": true
}
```

## AkashML behaviour

- Unknown model: `404 model_not_found`.
- No stripping: a tool whose `type` is not `"function"` is
  `400 unsupported_tool_type`. On the Anthropic route, tools are Anthropic
  shape (`name`, `input_schema`; `type` absent or `"custom"`), and anything
  else, such as `computer_20241022`, is the same 400.
- No Surplus telemetry headers.
- The Anthropic route returns errors as
  `{"type":"error","error":{"type":"<code>","message":"..."}}`.

**Community-Hosted Model policy rule.** A request is rejected with
`403 community_model_policy_violation` when the resolved model has
`data_policy.hosting == "community"` **and** the request is sensitive, meaning
either:

- the header `X-Content-Class` (comma-separated, case-insensitive) contains
  `screen-frame` or `transcript`, or
- any message has a content part of type `image_url`, `input_image`, `image`,
  `video_url`, `input_video` or `video`.

A community model with unflagged plain text gets a 200, and managed models
accept sensitive content. `X-Content-Class` is this project's own convention
for the mock; it is not a known AkashML header. The real protection is the
client-side hard block: the client must read `data_policy` and refuse before
sending. This 403 exists so that block has something to be tested against.

## Fault injection

Send `X-Mock-Fault: <name>` on a POST route. Names are vendor-scoped; an
unknown name, or one from the other vendor, is `400 mock_unknown_fault`.
Request rules and auth are checked first, so a fault does not hide a client bug.

| `X-Mock-Fault` | Vendor | Status | `error.code` | Extra header | Also triggered by |
| --- | --- | --- | --- | --- | --- |
| `zdr_unavailable` | surplus | 404 | `zdr_unavailable` | | model `mock-no-zdr-seller` |
| `no_sellers_for_model` | surplus | 404 | `no_sellers_for_model` | | any model id not in the Surplus list |
| `minimum_discount_supply_cooldown` | surplus | 503 | `minimum_discount_supply_cooldown` | `Retry-After: 30` | path floor `min90` or higher |
| `rate_limit` | surplus, akash | 429 | `rate_limit_exceeded` | `Retry-After: 1` | |
| `gateway_timeout` | akash | 504 | `gateway_timeout` | | |
| `saturated` | akash | 529 | `saturated` | | |
| `community_policy` | akash | 403 | `community_model_policy_violation` | | community model plus sensitive content (rule above) |

The 504 is returned immediately; the mock never delays a response. To test a
client-side timeout, point the client at a closed port.

Error body, OpenAI-compatible routes (`param` only where noted above):

```json
{ "error": { "message": "...", "type": "not_found_error", "code": "zdr_unavailable" } }
```

## Inspection

`GET /__mock/last-request` returns `{ "last_request": {...} }` (or `null`) for
the most recent vendor POST, including rejected ones: `seq`, `vendor`,
`method`, `path` (vendor-relative), `headers`, `body`, `response_status`,
`error_code`, `fault`; on Surplus also `zdr`, `min_discount`,
`route_objective`, `max_latency_ms` and the tool fields above; on AkashML
also `resolved_model`, `data_policy`, `sensitive_content`. The record is one
slot per server, so read it before the next POST.

## Examples

```sh
B=http://127.0.0.1:8787

# Surplus Tier 1 success, showing telemetry headers
curl -si $B/surplus/zdr/min50/v1/chat/completions \
  -H 'Authorization: Bearer mock-key' -H 'Content-Type: application/json' \
  -H 'X-SI-Mask-Secrets: on' -H 'X-SI-Route-Objective: latency' \
  -d '{"model":"gpt-6-luna","si_route":{"max_latency_ms":1500},"messages":[{"role":"user","content":"hello"}]}'

# Streaming with a final usage chunk
curl -sN $B/surplus/zdr/min50/v1/chat/completions \
  -H 'Authorization: Bearer mock-key' -H 'Content-Type: application/json' -H 'X-SI-Mask-Secrets: on' \
  -d '{"model":"gpt-6-luna","stream":true,"stream_options":{"include_usage":true},"messages":[{"role":"user","content":"one two three"}]}'

# 503 cooldown with Retry-After
curl -si $B/surplus/zdr/min55/v1/chat/completions \
  -H 'Authorization: Bearer mock-key' -H 'Content-Type: application/json' -H 'X-SI-Mask-Secrets: on' \
  -H 'X-Mock-Fault: minimum_discount_supply_cooldown' \
  -d '{"model":"gpt-6.2-astra","messages":[{"role":"user","content":"plan"}]}'

# Tool stripping, then inspect what survived
curl -s $B/surplus/zdr/min50/v1/chat/completions \
  -H 'Authorization: Bearer mock-key' -H 'Content-Type: application/json' -H 'X-SI-Mask-Secrets: on' \
  -d '{"model":"gpt-6-luna","tool_choice":"required","tools":[{"type":"computer_20241022","name":"computer"},{"type":"function","function":{"name":"tap","parameters":{"type":"object"}}}],"messages":[{"role":"user","content":"[mock:tool_call tap {\"x\":0.5,\"y\":0.5}]"}]}'
curl -s $B/__mock/last-request

# AkashML with a "--" model alias
curl -s $B/akash/v1/chat/completions \
  -H 'Authorization: Bearer mock-key' -H 'Content-Type: application/json' \
  -d '{"model":"Qwen--Qwen4-35B-A3B","messages":[{"role":"user","content":"hello"}]}'

# AkashML 529 saturation
curl -si $B/akash/v1/chat/completions \
  -H 'Authorization: Bearer mock-key' -H 'Content-Type: application/json' -H 'X-Mock-Fault: saturated' \
  -d '{"model":"openai/gpt-oss-20b","messages":[{"role":"user","content":"hello"}]}'

# Community-hosted model refusing a screen frame
curl -si $B/akash/v1/chat/completions \
  -H 'Authorization: Bearer mock-key' -H 'Content-Type: application/json' -H 'X-Content-Class: screen-frame' \
  -d '{"model":"mock-community/hermes-8b","messages":[{"role":"user","content":"hello"}]}'

# Anthropic-format route
curl -s $B/akash/anthropic/v1/messages \
  -H 'x-api-key: mock-key' -H 'Content-Type: application/json' \
  -d '{"model":"zai-org/GLM-5.3","max_tokens":64,"messages":[{"role":"user","content":"hello"}]}'

# Model lists
curl -s $B/surplus/v1/models
curl -s $B/akash/v1/models
```

## Assumptions to reconcile against the real APIs

1. All error JSON shapes: OpenAI-style `{error:{message,type,code}}`. The
   Surplus code strings and statuses for `zdr_unavailable`,
   `no_sellers_for_model` and `minimum_discount_supply_cooldown` are from the
   brief; every `type` string, every AkashML code, and the `Retry-After`
   values are invented.
2. An unknown Surplus model returns `404 no_sellers_for_model`. The real API
   may use a different error for a model that does not exist at all.
3. A non-`/zdr` Surplus path is rejected by the mock. The real API presumably
   serves it from unlabelled sellers; the mock fails loudly instead because
   this client must never do that.
4. The real API may not reject a missing `X-SI-Mask-Secrets` header, and may
   ignore rather than reject `store: true` / `prompt_cache_retention` on ZDR.
   The mock rejects all three to catch client bugs.
5. Tool stripping resets `tool_choice` to `"auto"` (or removes it when no tool
   survives), and only when the request had one. The brief says "resets"
   without saying to what.
6. Telemetry header values and formats (`Inference-Id` format, cost formula,
   seller name, `x-si-attempts` always `1`), which of them appear on error
   responses, and that the cost header is available before a streamed body.
7. Surplus model metadata field names beyond `input_modalities` and
   `supported_features`, in particular `zdr`, and the feature vocabulary
   (`vision`, `tools`, `streaming`, `reasoning`).
8. AkashML `data_policy` object and its fields. The brief says the metadata
   exists and names "Community-Hosted Models"; the field names are invented.
9. `--` slash aliasing means `--` stands for `/` in model ids.
10. AkashML rejects non-function tools with a 400 rather than stripping them.
11. AkashML enforces nothing server-side for community models in reality; the
    403 and the `X-Content-Class` header are mock conventions.
12. AkashML 529 uses code `saturated` and 504 uses `gateway_timeout`; only the
    status numbers come from the brief.
13. Auth is `Authorization: Bearer` on both vendors, plus `x-api-key` on the
    Anthropic route; model lists are readable without a key.
14. The per-model modalities and features in the tables are illustrative.
