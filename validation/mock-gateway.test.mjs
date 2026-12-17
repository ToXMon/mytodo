// Tests for bridge/mock-gateway/server.js. Run: node --test validation/
// Everything talks to an in-process server on 127.0.0.1; nothing leaves the machine.

import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import { startMockGateway } from '../bridge/mock-gateway/server.js';

const SERVER_PATH = fileURLToPath(new URL('../bridge/mock-gateway/server.js', import.meta.url));

let gw;
before(async () => {
  gw = await startMockGateway();
});
after(async () => {
  await gw.close();
});

const AUTH = { authorization: 'Bearer mock-key' };
const SURPLUS_HEADERS = { ...AUTH, 'x-si-mask-secrets': 'on', 'x-si-route-objective': 'latency' };
const user = (content) => [{ role: 'user', content }];
const fnTool = (name) => ({ type: 'function', function: { name, description: name, parameters: { type: 'object', properties: {} } } });

function post(url, body, headers = {}) {
  return fetch(url, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) });
}
const surplus = (body, { path = '/zdr/min50/v1/chat/completions', headers = {}, base = SURPLUS_HEADERS } = {}) =>
  post(gw.surplusBaseUrl + path, { model: 'gpt-6-luna', messages: user('hello'), ...body }, { ...base, ...headers });
const akash = (body, { path = '/v1/chat/completions', headers = {}, base = AUTH } = {}) =>
  post(gw.akashBaseUrl + path, { model: 'openai/gpt-oss-20b', messages: user('hello'), ...body }, { ...base, ...headers });
const lastRequest = async () => (await (await fetch(`${gw.baseUrl}/__mock/last-request`)).json()).last_request;

async function expectError(res, status, code) {
  assert.equal(res.status, status);
  const json = await res.json();
  assert.equal(json.error.code, code);
  assert.equal(typeof json.error.message, 'string');
  return json;
}

// Parse an OpenAI-style SSE body into its data payloads, checking the framing.
function parseSSE(text) {
  assert.ok(text.endsWith('\n\n'), 'SSE body ends with a blank line');
  const events = text.slice(0, -2).split('\n\n');
  return events.map((e) => {
    assert.ok(e.startsWith('data: '), `SSE event is a data line: ${e}`);
    return e.slice('data: '.length);
  });
}

// ---------------------------------------------------------------- server

test('binds to loopback on an ephemeral port and exposes vendor base URLs', async () => {
  assert.equal(gw.server.address().address, '127.0.0.1');
  assert.ok(gw.port > 0);
  assert.equal(gw.surplusBaseUrl, `http://127.0.0.1:${gw.port}/surplus`);
  assert.equal(gw.akashBaseUrl, `http://127.0.0.1:${gw.port}/akash`);
  const res = await fetch(`${gw.baseUrl}/__mock/health`);
  assert.deepEqual(await res.json(), { ok: true });
});

test('unknown routes return 404 mock_route_not_found', async () => {
  await expectError(await fetch(`${gw.baseUrl}/nope`), 404, 'mock_route_not_found');
  await expectError(await fetch(`${gw.surplusBaseUrl}/zdr/min50/v1/chat/completions`), 404, 'mock_route_not_found');
  // Vendor paths are not served without their prefix.
  await expectError(await post(`${gw.baseUrl}/v1/chat/completions`, {}, AUTH), 404, 'mock_route_not_found');
});

test('close() shuts the server down cleanly', async () => {
  const extra = await startMockGateway({ port: 0 });
  assert.notEqual(extra.port, gw.port);
  assert.equal((await fetch(`${extra.baseUrl}/__mock/health`)).status, 200);
  await extra.close();
  assert.equal(extra.server.listening, false);
  await assert.rejects(fetch(`${extra.baseUrl}/__mock/health`));
});

test('runs directly as a CLI and exits on SIGTERM', async () => {
  const child = spawn(process.execPath, [SERVER_PATH, '0'], { stdio: ['ignore', 'pipe', 'inherit'] });
  try {
    let out = '';
    for await (const chunk of child.stdout) {
      out += chunk;
      if (out.includes('\n')) break;
    }
    const base = /listening on (http:\/\/127\.0\.0\.1:\d+)/.exec(out)?.[1];
    assert.ok(base, `CLI printed its base URL: ${out}`);
    assert.equal((await fetch(`${base}/__mock/health`)).status, 200);
    child.kill('SIGTERM');
    const [code] = await once(child, 'exit');
    assert.equal(code, 0);
  } finally {
    child.kill('SIGKILL');
  }
});

// ---------------------------------------------------------------- surplus: success and telemetry

test('surplus: deterministic chat completion with telemetry headers', async () => {
  const res = await surplus({});
  assert.equal(res.status, 200);
  const json = await res.json();
  assert.equal(json.object, 'chat.completion');
  assert.equal(json.model, 'gpt-6-luna');
  assert.equal(json.created, 1700000000);
  assert.deepEqual(json.choices[0].message, { role: 'assistant', content: '[mock:gpt-6-luna] hello' });
  assert.equal(json.choices[0].finish_reason, 'stop');
  assert.equal(json.usage.total_tokens, json.usage.prompt_tokens + json.usage.completion_tokens);

  assert.equal(res.headers.get('x-si-buyer-cost-micro'), String(json.usage.prompt_tokens * 2 + json.usage.completion_tokens * 8));
  assert.equal(res.headers.get('x-si-served-by'), 'mock-zdr-seller-1');
  assert.equal(res.headers.get('x-si-attempts'), '1');
  assert.match(res.headers.get('inference-id'), /^inf-mock-\d{6}$/);
  assert.equal(res.headers.get('date'), null, 'no wall-clock header');
});

test('surplus: identical requests give identical bodies after a reset (no clock, no randomness)', async () => {
  const run = async () => {
    await post(`${gw.baseUrl}/__mock/reset`, {});
    const res = await surplus({});
    return { body: await res.text(), id: res.headers.get('inference-id') };
  };
  const a = await run();
  const b = await run();
  assert.deepEqual(a, b);
  assert.equal(a.id, 'inf-mock-000001');
});

test('surplus: every brief model id is served on its tier path', async () => {
  const cases = [
    ['gpt-6-luna', 50], ['deepseek-v4.1-flash-1017', 50],
    ['glm-5.3-flashx', 60], ['kimi-k3.1-pro', 60],
    ['gpt-6.2-astra', 55], ['claude-sonnet-5.5', 55],
  ];
  for (const [model, min] of cases) {
    const res = await surplus({ model }, { path: `/zdr/min${min}/v1/chat/completions` });
    assert.equal(res.status, 200, model);
    assert.equal(res.headers.get('x-mock-min-discount'), String(min));
    assert.equal(res.headers.get('x-mock-zdr'), 'true');
    assert.equal((await res.json()).model, model);
  }
});

test('surplus: echoes X-SI-Route-Objective and si_route.max_latency_ms', async () => {
  const res = await surplus({ si_route: { max_latency_ms: 1500 } });
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('x-mock-route-objective'), 'latency');
  assert.equal(res.headers.get('x-mock-max-latency-ms'), '1500');
  const last = await lastRequest();
  assert.equal(last.vendor, 'surplus');
  assert.equal(last.route_objective, 'latency');
  assert.equal(last.max_latency_ms, 1500);
  assert.equal(last.min_discount, 50);
  assert.equal(last.zdr, true);
  assert.equal(last.response_status, 200);

  // Absent on the request means absent on the response, so a client that forgets them is detectable.
  const bare = await surplus({}, { base: { ...AUTH, 'x-si-mask-secrets': 'on' } });
  assert.equal(bare.status, 200);
  assert.equal(bare.headers.get('x-mock-route-objective'), null);
  assert.equal(bare.headers.get('x-mock-max-latency-ms'), null);
  assert.equal((await lastRequest()).max_latency_ms, null);
});

test('surplus: rejects a malformed si_route.max_latency_ms', async () => {
  for (const bad of [0, -5, 1.5, '1500']) {
    const json = await expectError(await surplus({ si_route: { max_latency_ms: bad } }), 400, 'invalid_request');
    assert.equal(json.error.param, 'si_route.max_latency_ms');
  }
});

// ---------------------------------------------------------------- surplus: mandatory request rules

test('surplus rule: a non-/zdr path is rejected with mock_non_zdr_path', async () => {
  for (const path of ['/min50/v1/chat/completions', '/v1/chat/completions']) {
    const res = await surplus({}, { path });
    await expectError(res, 400, 'mock_non_zdr_path');
    assert.equal(res.headers.get('x-mock-zdr'), 'false');
    assert.equal(res.headers.get('x-si-served-by'), null);
  }
  assert.equal((await lastRequest()).zdr, false);
});

test('surplus rule: X-SI-Mask-Secrets: on is required', async () => {
  await expectError(await surplus({}, { base: AUTH }), 400, 'mock_mask_secrets_required');
  await expectError(await surplus({}, { headers: { 'x-si-mask-secrets': 'off' } }), 400, 'mock_mask_secrets_required');
});

test('surplus rule: store: true is rejected on a ZDR path', async () => {
  const json = await expectError(await surplus({ store: true }), 400, 'zdr_incompatible_parameter');
  assert.equal(json.error.param, 'store');
  assert.equal((await surplus({ store: false })).status, 200);
});

test('surplus rule: prompt_cache_retention is rejected on a ZDR path', async () => {
  const json = await expectError(await surplus({ prompt_cache_retention: '24h' }), 400, 'zdr_incompatible_parameter');
  assert.equal(json.error.param, 'prompt_cache_retention');
});

test('surplus rule: an API key is required', async () => {
  await expectError(await surplus({}, { base: { 'x-si-mask-secrets': 'on' } }), 401, 'missing_api_key');
});

test('surplus: a non-JSON body is a 400', async () => {
  const res = await fetch(`${gw.surplusBaseUrl}/zdr/min50/v1/chat/completions`, { method: 'POST', headers: SURPLUS_HEADERS, body: 'not json' });
  await expectError(res, 400, 'invalid_request');
});

// ---------------------------------------------------------------- surplus: faults

test('surplus fault: 404 zdr_unavailable (header and no-ZDR-seller model)', async () => {
  const forced = await surplus({}, { headers: { 'x-mock-fault': 'zdr_unavailable' } });
  await expectError(forced, 404, 'zdr_unavailable');
  assert.match(forced.headers.get('inference-id'), /^inf-mock-\d{6}$/);
  assert.equal(forced.headers.get('x-si-served-by'), null, 'a failed call was served by nobody');
  await expectError(await surplus({ model: 'mock-no-zdr-seller' }), 404, 'zdr_unavailable');
  assert.equal((await lastRequest()).error_code, 'zdr_unavailable');
});

test('surplus fault: 404 no_sellers_for_model (header and unknown model)', async () => {
  await expectError(await surplus({}, { headers: { 'x-mock-fault': 'no_sellers_for_model' } }), 404, 'no_sellers_for_model');
  await expectError(await surplus({ model: 'model-nobody-sells' }), 404, 'no_sellers_for_model');
  // AkashML ids are not Surplus ids.
  await expectError(await surplus({ model: 'openai/gpt-oss-20b' }), 404, 'no_sellers_for_model');
});

test('surplus fault: 503 minimum_discount_supply_cooldown with Retry-After (header and min90 route)', async () => {
  const forced = await surplus({}, { headers: { 'x-mock-fault': 'minimum_discount_supply_cooldown' } });
  await expectError(forced, 503, 'minimum_discount_supply_cooldown');
  assert.equal(forced.headers.get('retry-after'), '30');

  const routed = await surplus({}, { path: '/zdr/min90/v1/chat/completions' });
  await expectError(routed, 503, 'minimum_discount_supply_cooldown');
  assert.equal(routed.headers.get('retry-after'), '30');
  assert.equal((await surplus({}, { path: '/zdr/min60/v1/chat/completions' })).status, 200);
});

test('surplus fault: 429 rate limit with Retry-After', async () => {
  const res = await surplus({}, { headers: { 'x-mock-fault': 'rate_limit' } });
  await expectError(res, 429, 'rate_limit_exceeded');
  assert.equal(res.headers.get('retry-after'), '1');
});

test('fault names are vendor-scoped; a wrong or unknown name is 400 mock_unknown_fault', async () => {
  await expectError(await surplus({}, { headers: { 'x-mock-fault': 'saturated' } }), 400, 'mock_unknown_fault');
  await expectError(await surplus({}, { headers: { 'x-mock-fault': 'typo' } }), 400, 'mock_unknown_fault');
  await expectError(await akash({}, { headers: { 'x-mock-fault': 'zdr_unavailable' } }), 400, 'mock_unknown_fault');
  // Not every catalogue entry is injectable.
  await expectError(await akash({}, { headers: { 'x-mock-fault': 'missing_api_key' } }), 400, 'mock_unknown_fault');
});

// ---------------------------------------------------------------- surplus: tools

test('surplus tools: non-function tools are stripped and tool_choice is reset', async () => {
  const tools = [
    { type: 'computer_20241022', name: 'computer', display_width_px: 1024, display_height_px: 768 },
    fnTool('tap'),
    { type: 'text_editor_20241022', name: 'str_replace_editor' },
    { type: 'bash_20241022', name: 'bash' },
  ];
  const res = await surplus({ tools, tool_choice: { type: 'function', function: { name: 'tap' } } });
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('x-mock-tools-stripped'), '3');
  // tool_choice was reset to auto, so the forced call no longer happens.
  assert.equal((await res.json()).choices[0].finish_reason, 'stop');

  const last = await lastRequest();
  assert.deepEqual(last.tools_received, ['computer_20241022', 'function', 'text_editor_20241022', 'bash_20241022']);
  assert.deepEqual(last.tools_stripped, ['computer_20241022', 'text_editor_20241022', 'bash_20241022']);
  assert.deepEqual(last.tools_effective, [fnTool('tap')]);
  const surviving = JSON.stringify(last.tools_effective);
  for (const banned of ['computer_20241022', 'text_editor_20241022', 'bash_20241022']) {
    assert.ok(!surviving.includes(banned), `${banned} must not survive`);
  }
  assert.deepEqual(last.tool_choice_received, { type: 'function', function: { name: 'tap' } });
  assert.equal(last.tool_choice_effective, 'auto');
  assert.equal(last.tool_choice_reset, true);
});

test('surplus tools: if nothing survives stripping, tools and tool_choice are gone and no tool is called', async () => {
  const res = await surplus({
    messages: user('[mock:tool_call]'),
    tools: [{ type: 'computer_20241022', name: 'computer' }],
    tool_choice: 'required',
  });
  const json = await res.json();
  assert.equal(json.choices[0].finish_reason, 'stop');
  assert.equal(json.choices[0].message.tool_calls, undefined);
  const last = await lastRequest();
  assert.deepEqual(last.tools_effective, []);
  assert.equal(last.tool_choice_effective, null);
  assert.equal(last.tool_choice_reset, true);
});

test('surplus tools: function-only requests are untouched and tool_choice is honoured', async () => {
  const choice = { type: 'function', function: { name: 'scroll' } };
  const res = await surplus({ tools: [fnTool('tap'), fnTool('scroll')], tool_choice: choice });
  assert.equal(res.headers.get('x-mock-tools-stripped'), '0');
  const json = await res.json();
  assert.equal(json.choices[0].message.tool_calls[0].function.name, 'scroll');
  const last = await lastRequest();
  assert.deepEqual(last.tools_stripped, []);
  assert.equal(last.tool_choice_reset, false);
  assert.deepEqual(last.tool_choice_effective, choice);
});

test('surplus tools: [mock:tool_call] in the last user message returns a function tool_call', async () => {
  const tools = [fnTool('tap'), fnTool('scroll')];

  const first = await (await surplus({ tools, messages: user('please [mock:tool_call] now') })).json();
  assert.equal(first.choices[0].finish_reason, 'tool_calls');
  assert.equal(first.choices[0].message.content, null);
  const call = first.choices[0].message.tool_calls[0];
  assert.equal(call.type, 'function');
  assert.match(call.id, /^call_mock_\d+$/);
  assert.deepEqual(call.function, { name: 'tap', arguments: '{}' });

  const named = await (await surplus({ tools, messages: user('[mock:tool_call scroll {"dy":-0.5}]') })).json();
  assert.equal(named.choices[0].message.tool_calls[0].function.name, 'scroll');
  assert.deepEqual(JSON.parse(named.choices[0].message.tool_calls[0].function.arguments), { dy: -0.5 });

  // Content-part arrays are searched too.
  const parts = await (await surplus({ tools, messages: user([{ type: 'text', text: '[mock:tool_call scroll]' }]) })).json();
  assert.equal(parts.choices[0].message.tool_calls[0].function.name, 'scroll');

  // No trigger, or no tools, or tool_choice none: plain text.
  for (const body of [{ tools }, { messages: user('[mock:tool_call]') }, { tools, tool_choice: 'none', messages: user('[mock:tool_call]') }]) {
    const plain = await (await surplus(body)).json();
    assert.equal(plain.choices[0].finish_reason, 'stop');
    assert.equal(plain.choices[0].message.tool_calls, undefined);
  }
});

// ---------------------------------------------------------------- streaming

test('surplus streaming: OpenAI-style chunks, final usage chunk, then [DONE]', async () => {
  const res = await surplus({ stream: true, stream_options: { include_usage: true }, messages: user('one two three') });
  assert.equal(res.status, 200);
  assert.match(res.headers.get('content-type'), /^text\/event-stream/);
  assert.equal(res.headers.get('x-si-served-by'), 'mock-zdr-seller-1');
  assert.match(res.headers.get('inference-id'), /^inf-mock-\d{6}$/);

  const payloads = parseSSE(await res.text());
  assert.equal(payloads.at(-1), '[DONE]');
  assert.equal(payloads.filter((p) => p === '[DONE]').length, 1);
  const chunks = payloads.slice(0, -1).map((p) => JSON.parse(p));
  for (const c of chunks) {
    assert.equal(c.object, 'chat.completion.chunk');
    assert.equal(c.model, 'gpt-6-luna');
    assert.equal(c.id, chunks[0].id);
  }

  const usageChunk = chunks.at(-1);
  assert.deepEqual(usageChunk.choices, []);
  assert.equal(usageChunk.usage.total_tokens, usageChunk.usage.prompt_tokens + usageChunk.usage.completion_tokens);
  assert.equal(res.headers.get('x-si-buyer-cost-micro'), String(usageChunk.usage.prompt_tokens * 2 + usageChunk.usage.completion_tokens * 8));

  const content = chunks.slice(0, -1);
  assert.ok(content.length > 3, 'content arrives in several chunks');
  assert.equal(content[0].choices[0].delta.role, 'assistant');
  assert.equal(content.at(-1).choices[0].finish_reason, 'stop');
  assert.ok(content.slice(0, -1).every((c) => c.choices[0].finish_reason === null));
  assert.ok(content.every((c) => c.usage === undefined));
  assert.equal(content.map((c) => c.choices[0].delta.content ?? '').join(''), '[mock:gpt-6-luna] one two three');
});

test('surplus streaming: no usage chunk unless stream_options.include_usage is true', async () => {
  for (const extra of [{}, { stream_options: { include_usage: false } }]) {
    const payloads = parseSSE(await (await surplus({ stream: true, ...extra })).text());
    assert.equal(payloads.at(-1), '[DONE]');
    const chunks = payloads.slice(0, -1).map((p) => JSON.parse(p));
    assert.ok(chunks.every((c) => c.usage === undefined && c.choices.length === 1));
    assert.equal(chunks.at(-1).choices[0].finish_reason, 'stop');
  }
});

test('surplus streaming: a tool call streams as tool_calls deltas', async () => {
  const res = await surplus({ stream: true, stream_options: { include_usage: true }, tools: [fnTool('tap')], messages: user('[mock:tool_call tap {"x":0.5,"y":0.25}]') });
  const payloads = parseSSE(await res.text());
  assert.equal(payloads.at(-1), '[DONE]');
  const chunks = payloads.slice(0, -1).map((p) => JSON.parse(p));
  const deltas = chunks.flatMap((c) => c.choices).flatMap((c) => c.delta.tool_calls ?? []);
  assert.equal(deltas[0].function.name, 'tap');
  assert.equal(deltas[0].type, 'function');
  assert.deepEqual(JSON.parse(deltas.map((d) => d.function.arguments).join('')), { x: 0.5, y: 0.25 });
  assert.equal(chunks.at(-2).choices[0].finish_reason, 'tool_calls');
  assert.ok(chunks.at(-1).usage);
});

test('akash streaming: same chunk format, and no Surplus telemetry headers', async () => {
  const res = await akash({ stream: true, stream_options: { include_usage: true }, messages: user('ping pong') });
  assert.equal(res.headers.get('x-si-served-by'), null);
  assert.equal(res.headers.get('inference-id'), null);
  const payloads = parseSSE(await res.text());
  assert.equal(payloads.at(-1), '[DONE]');
  const chunks = payloads.slice(0, -1).map((p) => JSON.parse(p));
  assert.ok(chunks.at(-1).usage.total_tokens > 0);
  assert.equal(chunks.flatMap((c) => c.choices).map((c) => c.delta.content ?? '').join(''), '[mock:openai/gpt-oss-20b] ping pong');
});

// ---------------------------------------------------------------- models

test('surplus GET /v1/models lists the brief ids and a modality/feature mismatch fixture', async () => {
  const res = await fetch(`${gw.surplusBaseUrl}/v1/models`);
  assert.equal(res.status, 200);
  const { object, data } = await res.json();
  assert.equal(object, 'list');
  const byId = Object.fromEntries(data.map((m) => [m.id, m]));
  for (const id of ['gpt-6-luna', 'deepseek-v4.1-flash-1017', 'glm-5.3-flashx', 'kimi-k3.1-pro', 'gpt-6.2-astra', 'claude-sonnet-5.5']) {
    assert.ok(byId[id], `${id} listed`);
    assert.equal(byId[id].zdr, true);
  }
  // The check a client should run: "vision" feature if and only if "image" input.
  const mismatched = data.filter((m) => m.supported_features.includes('vision') !== m.input_modalities.includes('image'));
  assert.deepEqual(mismatched.map((m) => m.id), ['mock-mismatch-vision']);
  assert.equal(byId['mock-no-zdr-seller'].zdr, false);
});

test('akash GET /v1/models distinguishes managed from Community-Hosted Models', async () => {
  const { data } = await (await fetch(`${gw.akashBaseUrl}/v1/models`)).json();
  const byId = Object.fromEntries(data.map((m) => [m.id, m]));
  for (const id of ['openai/gpt-oss-20b', 'Qwen/Qwen4-35B-A3B', 'Qwen/Qwen3.8-27B', 'zai-org/GLM-5.3']) {
    assert.deepEqual(byId[id].data_policy, { hosting: 'managed', label: 'Managed', zdr: true, container_isolation: true }, id);
  }
  const community = data.filter((m) => m.data_policy.hosting === 'community');
  assert.deepEqual(community.map((m) => m.id), ['mock-community/hermes-8b']);
  assert.deepEqual(community[0].data_policy, { hosting: 'community', label: 'Community-Hosted Models', zdr: false, container_isolation: false });
});

// ---------------------------------------------------------------- akash

test('akash: chat completion for every brief model id, with reasoning_effort recorded', async () => {
  for (const model of ['openai/gpt-oss-20b', 'Qwen/Qwen4-35B-A3B', 'Qwen/Qwen3.8-27B', 'zai-org/GLM-5.3']) {
    const res = await akash({ model, reasoning_effort: 'low' });
    assert.equal(res.status, 200, model);
    const json = await res.json();
    assert.equal(json.model, model);
    assert.equal(json.choices[0].message.content, `[mock:${model}] hello`);
  }
  const last = await lastRequest();
  assert.equal(last.vendor, 'akash');
  assert.equal(last.body.reasoning_effort, 'low');
});

test('akash: "--" aliases "/" in model ids on both POST routes', async () => {
  const chat = await akash({ model: 'Qwen--Qwen4-35B-A3B' });
  assert.equal(chat.status, 200);
  assert.equal((await chat.json()).model, 'Qwen/Qwen4-35B-A3B');
  assert.equal((await lastRequest()).resolved_model, 'Qwen/Qwen4-35B-A3B');

  const msg = await akash({ model: 'zai-org--GLM-5.3', max_tokens: 64 }, { path: '/anthropic/v1/messages' });
  assert.equal(msg.status, 200);
  assert.equal((await msg.json()).model, 'zai-org/GLM-5.3');
});

test('akash: unknown model is 404 model_not_found; an API key is required', async () => {
  await expectError(await akash({ model: 'gpt-6-luna' }), 404, 'model_not_found');
  await expectError(await akash({}, { base: {} }), 401, 'missing_api_key');
});

test('akash fault: 504 gateway_timeout', async () => {
  await expectError(await akash({}, { headers: { 'x-mock-fault': 'gateway_timeout' } }), 504, 'gateway_timeout');
});

test('akash fault: 529 saturated', async () => {
  await expectError(await akash({}, { headers: { 'x-mock-fault': 'saturated' } }), 529, 'saturated');
});

test('akash fault: 429 rate limit with Retry-After', async () => {
  const res = await akash({}, { headers: { 'x-mock-fault': 'rate_limit' } });
  await expectError(res, 429, 'rate_limit_exceeded');
  assert.equal(res.headers.get('retry-after'), '1');
});

test('akash policy: community-hosted model rejects screen frames, transcripts and image content', async () => {
  const model = 'mock-community/hermes-8b';
  const CODE = 'community_model_policy_violation';
  const image = [{ type: 'text', text: 'what is on screen?' }, { type: 'image_url', image_url: { url: 'data:image/png;base64,AAAA' } }];

  await expectError(await akash({ model }, { headers: { 'x-content-class': 'screen-frame' } }), 403, CODE);
  await expectError(await akash({ model }, { headers: { 'x-content-class': 'transcript' } }), 403, CODE);
  await expectError(await akash({ model }, { headers: { 'x-content-class': 'other, Transcript' } }), 403, CODE);
  await expectError(await akash({ model, messages: user(image) }), 403, CODE);
  await expectError(await akash({ model: 'mock-community--hermes-8b', messages: user(image) }), 403, CODE);
  const last = await lastRequest();
  assert.equal(last.data_policy.hosting, 'community');
  assert.equal(last.sensitive_content, true);

  // Community model with unflagged plain text is allowed.
  assert.equal((await akash({ model })).status, 200);
  assert.equal((await akash({ model }, { headers: { 'x-content-class': 'other' } })).status, 200);
  // Managed models accept the same sensitive content.
  assert.equal((await akash({ model: 'Qwen/Qwen4-35B-A3B', messages: user(image) }, { headers: { 'x-content-class': 'screen-frame' } })).status, 200);
  // The rejection can also be forced regardless of model.
  await expectError(await akash({}, { headers: { 'x-mock-fault': 'community_policy' } }), 403, CODE);
});

test('akash tools: non-function tools are rejected, function tools can be called', async () => {
  for (const type of ['computer_20241022', 'text_editor_20241022', 'bash_20241022']) {
    await expectError(await akash({ tools: [fnTool('tap'), { type, name: 'x' }] }), 400, 'unsupported_tool_type');
  }
  const json = await (await akash({ tools: [fnTool('tap')], messages: user('[mock:tool_call]') })).json();
  assert.equal(json.choices[0].finish_reason, 'tool_calls');
  assert.deepEqual(json.choices[0].message.tool_calls[0].function, { name: 'tap', arguments: '{}' });
});

// ---------------------------------------------------------------- akash anthropic route

const anthropic = (body, opts = {}) => akash({ max_tokens: 64, ...body }, { path: '/anthropic/v1/messages', ...opts });

test('akash anthropic: message response, x-api-key auth, Anthropic-style errors', async () => {
  const res = await anthropic({ model: 'zai-org/GLM-5.3' }, { base: { 'x-api-key': 'mock-key', 'anthropic-version': '2023-06-01' } });
  assert.equal(res.status, 200);
  const json = await res.json();
  assert.equal(json.type, 'message');
  assert.equal(json.role, 'assistant');
  assert.deepEqual(json.content, [{ type: 'text', text: '[mock:zai-org/GLM-5.3] hello' }]);
  assert.equal(json.stop_reason, 'end_turn');
  assert.ok(json.usage.input_tokens > 0 && json.usage.output_tokens > 0);

  for (const [fault, status, type] of [['gateway_timeout', 504, 'gateway_timeout'], ['saturated', 529, 'saturated'], ['rate_limit', 429, 'rate_limit_exceeded']]) {
    const err = await anthropic({}, { headers: { 'x-mock-fault': fault } });
    assert.equal(err.status, status);
    const body = await err.json();
    assert.equal(body.type, 'error');
    assert.equal(body.error.type, type);
  }
  const unauth = await anthropic({}, { base: {} });
  assert.equal(unauth.status, 401);
  assert.equal((await unauth.json()).error.type, 'missing_api_key');
});

test('akash anthropic: tool_use, tool type validation and community policy', async () => {
  const tools = [{ name: 'tap', description: 'tap', input_schema: { type: 'object', properties: {} } }];
  const json = await (await anthropic({ tools, messages: user('[mock:tool_call tap {"x":0.1}]') })).json();
  assert.equal(json.stop_reason, 'tool_use');
  assert.equal(json.content[0].type, 'tool_use');
  assert.equal(json.content[0].name, 'tap');
  assert.deepEqual(json.content[0].input, { x: 0.1 });

  const bad = await anthropic({ tools: [...tools, { type: 'computer_20241022', name: 'computer' }] });
  assert.equal(bad.status, 400);
  assert.equal((await bad.json()).error.type, 'unsupported_tool_type');

  const image = [{ type: 'image', source: { type: 'base64', media_type: 'image/png', data: 'AAAA' } }];
  const blocked = await anthropic({ model: 'mock-community/hermes-8b', messages: user(image) });
  assert.equal(blocked.status, 403);
  assert.equal((await blocked.json()).error.type, 'community_model_policy_violation');
});

test('akash anthropic: stream: true emits the Anthropic event sequence', async () => {
  const res = await anthropic({ stream: true, messages: user('hi there') });
  assert.match(res.headers.get('content-type'), /^text\/event-stream/);
  const text = await res.text();
  const events = text.trim().split('\n\n').map((block) => {
    const [eventLine, dataLine] = block.split('\n');
    const data = JSON.parse(dataLine.slice('data: '.length));
    assert.equal(eventLine, `event: ${data.type}`);
    return data;
  });
  assert.deepEqual(events.map((e) => e.type), ['message_start', 'content_block_start', 'content_block_delta', 'content_block_stop', 'message_delta', 'message_stop']);
  assert.equal(events[2].delta.text, '[mock:openai/gpt-oss-20b] hi there');
  assert.equal(events[4].delta.stop_reason, 'end_turn');
});

// ---------------------------------------------------------------- inspection

test('__mock/last-request records headers and body; __mock/reset clears it', async () => {
  await surplus({ messages: user('inspect me') }, { headers: { 'x-custom': 'abc' } });
  const last = await lastRequest();
  assert.equal(last.method, 'POST');
  assert.equal(last.path, '/zdr/min50/v1/chat/completions');
  assert.equal(last.headers['x-si-mask-secrets'], 'on');
  assert.equal(last.headers['x-custom'], 'abc');
  assert.equal(last.body.messages[0].content, 'inspect me');

  // A GET does not overwrite the record.
  await fetch(`${gw.surplusBaseUrl}/v1/models`);
  await fetch(`${gw.surplusBaseUrl}/nope`);
  assert.deepEqual(await lastRequest(), last);

  assert.equal((await post(`${gw.baseUrl}/__mock/reset`, {})).status, 200);
  assert.equal(await lastRequest(), null);
});
