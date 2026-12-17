// Mock inference gateway for the Surplus Intelligence and AkashML HTTP APIs.
// Zero dependencies (Node 22 built-ins only), deterministic, loopback only,
// and it never makes an outbound request. See README.md for the route table.
//
// One process serves both vendors behind path prefixes:
//   /surplus/...  Surplus Intelligence   (client base URL: <base>/surplus)
//   /akash/...    AkashML                (client base URL: <base>/akash)
//   /__mock/...   test inspection and control (not part of either vendor API)

import http from 'node:http';
import { pathToFileURL } from 'node:url';

// ===========================================================================
// FIXTURES: ASSUMPTIONS TO RECONCILE AGAINST THE REAL APIS
// Model ids come from the product brief. Every metadata field name, error
// body shape, status/code pairing and header value below is a best guess
// that could not be verified offline. Change them here, in one place.
// ===========================================================================

const SURPLUS_MODELS = [
  { id: 'gpt-6-luna', input_modalities: ['text'], supported_features: ['tools', 'streaming'], zdr: true },
  { id: 'deepseek-v4.1-flash-1017', input_modalities: ['text'], supported_features: ['tools', 'streaming'], zdr: true },
  { id: 'glm-5.3-flashx', input_modalities: ['text', 'image'], supported_features: ['vision', 'tools', 'streaming'], zdr: true },
  { id: 'kimi-k3.1-pro', input_modalities: ['text', 'image'], supported_features: ['vision', 'tools', 'streaming'], zdr: true },
  { id: 'gpt-6.2-astra', input_modalities: ['text', 'image'], supported_features: ['vision', 'tools', 'streaming', 'reasoning'], zdr: true },
  { id: 'claude-sonnet-5.5', input_modalities: ['text', 'image'], supported_features: ['vision', 'tools', 'streaming', 'reasoning'], zdr: true },
  // Deliberately inconsistent: advertises "vision" but lists no image input.
  { id: 'mock-mismatch-vision', input_modalities: ['text'], supported_features: ['vision', 'tools', 'streaming'], zdr: true },
  // Has sellers, but none are ZDR-labelled: a /zdr call fails closed.
  { id: 'mock-no-zdr-seller', input_modalities: ['text'], supported_features: ['tools', 'streaming'], zdr: false },
];

const MANAGED = { hosting: 'managed', label: 'Managed', zdr: true, container_isolation: true };
const COMMUNITY = { hosting: 'community', label: 'Community-Hosted Models', zdr: false, container_isolation: false };

const AKASH_MODELS = [
  { id: 'openai/gpt-oss-20b', input_modalities: ['text'], data_policy: MANAGED },
  { id: 'Qwen/Qwen4-35B-A3B', input_modalities: ['text', 'image', 'video'], data_policy: MANAGED },
  { id: 'Qwen/Qwen3.8-27B', input_modalities: ['text', 'image'], data_policy: MANAGED },
  { id: 'zai-org/GLM-5.3', input_modalities: ['text'], data_policy: MANAGED },
  { id: 'mock-community/hermes-8b', input_modalities: ['text', 'image'], data_policy: COMMUNITY },
];

// A Surplus floor at or above this has no supply in the mock (route trigger
// for minimum_discount_supply_cooldown, e.g. /zdr/min90/...).
const COOLDOWN_MIN_DISCOUNT = 90;

// Error catalogue. Keys listed in `fault` can be forced with the
// `X-Mock-Fault: <key>` request header on that vendor's POST routes.
// Codes starting with "mock_" exist only in this mock.
const ERRORS = {
  // Surplus Intelligence
  zdr_unavailable: { fault: ['surplus'], status: 404, type: 'not_found_error', message: 'No ZDR-labelled seller is available for this model.' },
  no_sellers_for_model: { fault: ['surplus'], status: 404, type: 'not_found_error', message: 'No sellers are currently offering this model.' },
  minimum_discount_supply_cooldown: { fault: ['surplus'], status: 503, type: 'service_unavailable_error', message: 'No supply at the requested minimum discount; retry after the cooldown.', headers: { 'retry-after': '30' } },
  zdr_incompatible_parameter: { status: 400, type: 'invalid_request_error', message: 'This parameter is not allowed on a ZDR route.' },
  // AkashML
  gateway_timeout: { fault: ['akash'], status: 504, type: 'timeout_error', message: 'Upstream model server timed out.' },
  saturated: { fault: ['akash'], status: 529, type: 'overloaded_error', message: 'Model capacity is saturated.' },
  community_policy: { fault: ['akash'], status: 403, type: 'policy_error', code: 'community_model_policy_violation', message: 'Community-Hosted Models (no ZDR, no container isolation) cannot receive screen frames, images or user transcripts.' },
  model_not_found: { status: 404, type: 'not_found_error', message: 'Unknown model.' },
  unsupported_tool_type: { status: 400, type: 'invalid_request_error', message: 'Only tools of type "function" are supported.' },
  // Both vendors
  rate_limit: { fault: ['surplus', 'akash'], status: 429, type: 'rate_limit_error', code: 'rate_limit_exceeded', message: 'Rate limit exceeded.', headers: { 'retry-after': '1' } },
  missing_api_key: { status: 401, type: 'authentication_error', message: 'Missing API key.' },
  invalid_request: { status: 400, type: 'invalid_request_error', message: 'Invalid request.' },
  // Mock-only client-bug detectors
  mock_non_zdr_path: { status: 400, type: 'mock_error', message: 'Surplus path does not contain /zdr. The real API would route to unlabelled sellers; the mock rejects so the bug fails CI.' },
  mock_mask_secrets_required: { status: 400, type: 'mock_error', message: 'Expected request header X-SI-Mask-Secrets: on.' },
  mock_unknown_fault: { status: 400, type: 'mock_error', message: 'Unknown X-Mock-Fault name for this vendor.' },
  mock_route_not_found: { status: 404, type: 'mock_error', message: 'No mock route for this method and path.' },
};

// OpenAI-style error body (both vendors' OpenAI-compatible routes).
const openAIError = (key, e, extra) => ({ error: { message: e.message, type: e.type, code: e.code ?? key, ...extra } });
// Anthropic-style error body (AkashML /anthropic/v1/messages only).
const anthropicError = (key, e) => ({ type: 'error', error: { type: e.code ?? key, message: e.message } });

const CREATED = 1700000000; // fixed: responses never read the real clock
const SURPLUS_SERVED_BY = 'mock-zdr-seller-1';
const SENSITIVE_CONTENT_CLASSES = ['screen-frame', 'transcript']; // X-Content-Class values
const MEDIA_PART_TYPES = ['image_url', 'input_image', 'image', 'video_url', 'input_video', 'video'];
// In the last user message: [mock:tool_call] | [mock:tool_call NAME] | [mock:tool_call NAME {"json":"args"}]
const TOOL_CALL_TRIGGER = /\[mock:tool_call(?:\s+([\w.-]+))?(?:\s+(\{.*\}))?\]/;
const MAX_BODY_BYTES = 20 * 1024 * 1024;

// ===========================================================================
// END FIXTURES
// ===========================================================================

function sendJson(res, status, body, headers = {}) {
  const text = JSON.stringify(body);
  res.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(text), ...headers });
  res.end(text);
}

// ctx: { state, anthropic?, headers?, record? }. headers go on every response;
// record is this request's last-request entry (set once a POST is recorded).
function fail(res, ctx, key, extra = {}) {
  const e = { ...ERRORS[key], ...(extra.message && { message: extra.message }) };
  if (ctx.record) Object.assign(ctx.record, { response_status: e.status, error_code: e.code ?? key });
  const body = ctx.anthropic ? anthropicError(key, e) : openAIError(key, e, extra.param && { param: extra.param });
  sendJson(res, e.status, body, { ...ctx.headers, ...e.headers });
}

async function readJson(req) {
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) throw new Error('body too large');
    chunks.push(chunk);
  }
  const body = JSON.parse(Buffer.concat(chunks).toString('utf8'));
  if (body === null || typeof body !== 'object' || Array.isArray(body)) throw new Error('body must be a JSON object');
  return body;
}

const messagesOf = (body) => (Array.isArray(body.messages) ? body.messages : []);

function lastUserText(body) {
  const msg = messagesOf(body).findLast((m) => m?.role === 'user');
  if (!msg) return '';
  if (typeof msg.content === 'string') return msg.content;
  if (!Array.isArray(msg.content)) return '';
  return msg.content.filter((p) => p?.type === 'text' || p?.type === 'input_text').map((p) => p.text).join(' ');
}

const hasMedia = (body) =>
  messagesOf(body).some((m) => Array.isArray(m?.content) && m.content.some((p) => MEDIA_PART_TYPES.includes(p?.type)));

function isJsonObject(text) {
  try {
    const v = JSON.parse(text);
    return v !== null && typeof v === 'object' && !Array.isArray(v);
  } catch {
    return false;
  }
}

// Decide whether the reply is a tool call. `names` are the usable tool names.
function pickToolCall(names, toolChoice, userText) {
  if (names.length === 0 || toolChoice === 'none' || toolChoice?.type === 'none') return null;
  const known = (n) => (names.includes(n) ? n : names[0]);
  const forced = toolChoice?.function?.name ?? toolChoice?.name; // OpenAI / Anthropic forced-tool shapes
  if (forced) return { name: known(forced), arguments: '{}' };
  const m = TOOL_CALL_TRIGGER.exec(userText);
  if (m) return { name: known(m[1]), arguments: isJsonObject(m[2]) ? m[2] : '{}' };
  if (toolChoice === 'required' || toolChoice?.type === 'any') return { name: names[0], arguments: '{}' };
  return null;
}

// Deterministic reply shared by every chat route.
function buildReply(state, modelId, body, toolNames, toolChoice) {
  const userText = lastUserText(body);
  const toolCall = pickToolCall(toolNames, toolChoice, userText);
  const text = toolCall ? null : `[mock:${modelId}] ${userText.slice(0, 120) || 'ok'}`;
  const output = toolCall ? toolCall.name + toolCall.arguments : text;
  const prompt = Math.ceil(JSON.stringify(messagesOf(body)).length / 4);
  const completion = Math.ceil(output.length / 4);
  return { seq: state.seq, modelId, text, toolCall, usage: { prompt_tokens: prompt, completion_tokens: completion, total_tokens: prompt + completion } };
}

function sendOpenAIChat(res, ctx, body, reply) {
  ctx.state.last.response_status = 200;
  const { seq, modelId, text, toolCall, usage } = reply;
  const id = `chatcmpl-mock-${seq}`;
  const toolCalls = toolCall && [{ id: `call_mock_${seq}`, type: 'function', function: toolCall }];
  const finish = toolCall ? 'tool_calls' : 'stop';

  if (body.stream !== true) {
    const message = { role: 'assistant', content: text, ...(toolCalls && { tool_calls: toolCalls }) };
    return sendJson(res, 200, { id, object: 'chat.completion', created: CREATED, model: modelId, choices: [{ index: 0, message, finish_reason: finish }], usage }, ctx.headers);
  }

  res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache', ...ctx.headers });
  const chunk = (choices, extra) => res.write(`data: ${JSON.stringify({ id, object: 'chat.completion.chunk', created: CREATED, model: modelId, choices, ...extra })}\n\n`);
  const delta = (d, finish_reason = null) => chunk([{ index: 0, delta: d, finish_reason }]);
  delta({ role: 'assistant', content: toolCall ? null : '' });
  if (toolCall) {
    delta({ tool_calls: [{ index: 0, id: toolCalls[0].id, type: 'function', function: { name: toolCall.name, arguments: '' } }] });
    delta({ tool_calls: [{ index: 0, function: { arguments: toolCall.arguments } }] });
  } else {
    for (const piece of text.match(/\S+\s*/g)) delta({ content: piece });
  }
  delta({}, finish);
  if (body.stream_options?.include_usage === true) chunk([], { usage });
  res.end('data: [DONE]\n\n');
}

function sendAnthropicMessage(res, ctx, body, reply) {
  ctx.state.last.response_status = 200;
  const { seq, modelId, text, toolCall } = reply;
  const usage = { input_tokens: reply.usage.prompt_tokens, output_tokens: reply.usage.completion_tokens };
  const block = toolCall
    ? { type: 'tool_use', id: `toolu_mock_${seq}`, name: toolCall.name, input: JSON.parse(toolCall.arguments) }
    : { type: 'text', text };
  const stopReason = toolCall ? 'tool_use' : 'end_turn';
  const message = { id: `msg_mock_${seq}`, type: 'message', role: 'assistant', model: modelId, content: [block], stop_reason: stopReason, stop_sequence: null, usage };

  if (body.stream !== true) return sendJson(res, 200, message, ctx.headers);

  res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache', ...ctx.headers });
  const event = (type, data) => res.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`);
  event('message_start', { message: { ...message, content: [], stop_reason: null, usage: { ...usage, output_tokens: 0 } } });
  event('content_block_start', { index: 0, content_block: toolCall ? { ...block, input: {} } : { type: 'text', text: '' } });
  event('content_block_delta', { index: 0, delta: toolCall ? { type: 'input_json_delta', partial_json: toolCall.arguments } : { type: 'text_delta', text } });
  event('content_block_stop', { index: 0 });
  event('message_delta', { delta: { stop_reason: stopReason, stop_sequence: null }, usage: { output_tokens: usage.output_tokens } });
  event('message_stop', {});
  res.end();
}

// Shared POST preamble: auth, JSON body, last-request record. Returns the body or null if it already responded.
async function beginPost(req, res, ctx, vendor, path) {
  const state = ctx.state;
  state.seq += 1;
  ctx.record = state.last = { seq: state.seq, vendor, method: 'POST', path, headers: req.headers, body: null };
  const authed = /^Bearer \S+/.test(req.headers.authorization ?? '') || (ctx.anthropic && req.headers['x-api-key']);
  if (!authed) return fail(res, ctx, 'missing_api_key'), null;
  try {
    state.last.body = await readJson(req);
  } catch (err) {
    return fail(res, ctx, 'invalid_request', { message: `Request body must be a JSON object: ${err.message}` }), null;
  }
  return state.last.body;
}

// Returns true if an X-Mock-Fault header was handled (a response was sent).
function injectFault(req, res, ctx, vendor) {
  const name = req.headers['x-mock-fault']?.trim().toLowerCase();
  if (!name) return false;
  ctx.state.last.fault = name;
  fail(res, ctx, ERRORS[name]?.fault?.includes(vendor) ? name : 'mock_unknown_fault');
  return true;
}

// --------------------------------------------------------------------------
// Surplus Intelligence
// --------------------------------------------------------------------------

async function surplus(req, res, state, path) {
  const ctx = { state, headers: {} };
  if (req.method === 'GET' && path === '/v1/models') {
    return sendJson(res, 200, { object: 'list', data: SURPLUS_MODELS.map((m) => ({ object: 'model', owned_by: 'surplus-mock', ...m })) });
  }
  const route = /^(\/zdr)?(?:\/min(\d+))?\/v1\/chat\/completions$/.exec(path);
  if (req.method !== 'POST' || !route) return fail(res, ctx, 'mock_route_not_found');

  const body = await beginPost(req, res, ctx, 'surplus', path);
  if (!body) return;
  const zdr = Boolean(route[1]);
  const minDiscount = route[2] === undefined ? null : Number(route[2]);
  const objective = req.headers['x-si-route-objective'] ?? null;
  const maxLatency = body.si_route?.max_latency_ms ?? null;
  Object.assign(state.last, { zdr, min_discount: minDiscount, route_objective: objective, max_latency_ms: maxLatency });

  // Telemetry and echo headers. Inference-Id and x-si-attempts are on every chat response, errors included.
  ctx.headers = {
    'inference-id': `inf-mock-${String(state.seq).padStart(6, '0')}`,
    'x-si-attempts': '1',
    'x-mock-zdr': String(zdr),
    ...(minDiscount !== null && { 'x-mock-min-discount': String(minDiscount) }),
    ...(objective !== null && { 'x-mock-route-objective': objective }),
  };

  // Mandatory request rules, checked before faults so client bugs always surface.
  if (!zdr) return fail(res, ctx, 'mock_non_zdr_path');
  if (req.headers['x-si-mask-secrets'] !== 'on') return fail(res, ctx, 'mock_mask_secrets_required');
  if (body.store === true) return fail(res, ctx, 'zdr_incompatible_parameter', { param: 'store', message: 'store: true is not allowed on a ZDR route.' });
  if (body.prompt_cache_retention !== undefined) return fail(res, ctx, 'zdr_incompatible_parameter', { param: 'prompt_cache_retention', message: 'prompt_cache_retention is not allowed on a ZDR route.' });
  if (maxLatency !== null) {
    if (!Number.isInteger(maxLatency) || maxLatency <= 0) return fail(res, ctx, 'invalid_request', { param: 'si_route.max_latency_ms', message: 'si_route.max_latency_ms must be a positive integer.' });
    ctx.headers['x-mock-max-latency-ms'] = String(maxLatency);
  }

  if (injectFault(req, res, ctx, 'surplus')) return;
  const model = SURPLUS_MODELS.find((m) => m.id === body.model);
  if (!model) return fail(res, ctx, 'no_sellers_for_model');
  if (!model.zdr) return fail(res, ctx, 'zdr_unavailable');
  if (minDiscount !== null && minDiscount >= COOLDOWN_MIN_DISCOUNT) return fail(res, ctx, 'minimum_discount_supply_cooldown');

  // Tool stripping: non-function tools are dropped, and tool_choice is reset
  // (to "auto", or removed if no tool survives) whenever anything was dropped.
  const received = Array.isArray(body.tools) ? body.tools : [];
  const effective = received.filter((t) => t?.type === 'function');
  const stripped = received.filter((t) => t?.type !== 'function').map((t) => String(t?.type));
  const reset = stripped.length > 0 && body.tool_choice !== undefined;
  const toolChoice = reset ? (effective.length > 0 ? 'auto' : null) : (body.tool_choice ?? null);
  Object.assign(state.last, {
    tools_received: received.map((t) => String(t?.type)),
    tools_stripped: stripped,
    tools_effective: effective,
    tool_choice_received: body.tool_choice ?? null,
    tool_choice_effective: toolChoice,
    tool_choice_reset: reset,
  });
  ctx.headers['x-mock-tools-stripped'] = String(stripped.length);

  const reply = buildReply(state, model.id, body, effective.map((t) => t.function?.name), toolChoice);
  ctx.headers['x-si-buyer-cost-micro'] = String(reply.usage.prompt_tokens * 2 + reply.usage.completion_tokens * 8);
  ctx.headers['x-si-served-by'] = SURPLUS_SERVED_BY;
  sendOpenAIChat(res, ctx, body, reply);
}

// --------------------------------------------------------------------------
// AkashML
// --------------------------------------------------------------------------

// "--" slash aliasing: Qwen--Qwen4-35B-A3B is accepted for Qwen/Qwen4-35B-A3B.
const akashModel = (id) => AKASH_MODELS.find((m) => m.id === String(id).replaceAll('--', '/'));

async function akash(req, res, state, path) {
  const anthropic = path === '/anthropic/v1/messages';
  const ctx = { state, anthropic, headers: {} };
  if (req.method === 'GET' && path === '/v1/models') {
    return sendJson(res, 200, { object: 'list', data: AKASH_MODELS.map((m) => ({ object: 'model', owned_by: m.id.split('/')[0], ...m })) });
  }
  if (req.method !== 'POST' || !(anthropic || path === '/v1/chat/completions')) return fail(res, ctx, 'mock_route_not_found');

  const body = await beginPost(req, res, ctx, 'akash', path);
  if (!body) return;
  if (injectFault(req, res, ctx, 'akash')) return;

  const model = akashModel(body.model);
  if (!model) return fail(res, ctx, 'model_not_found');
  state.last.resolved_model = model.id;

  const classes = (req.headers['x-content-class'] ?? '').split(',').map((s) => s.trim().toLowerCase());
  const sensitive = hasMedia(body) || classes.some((c) => SENSITIVE_CONTENT_CLASSES.includes(c));
  Object.assign(state.last, { data_policy: model.data_policy, sensitive_content: sensitive });
  if (model.data_policy.hosting === 'community' && sensitive) return fail(res, ctx, 'community_policy');

  // Unlike Surplus, AkashML does not strip: a non-function tool is a 400.
  // Anthropic-shape tools carry no type (or "custom") and name at top level.
  const tools = Array.isArray(body.tools) ? body.tools : [];
  const ok = (t) => (anthropic ? t?.type === undefined || t.type === 'custom' : t?.type === 'function');
  const bad = tools.find((t) => !ok(t));
  if (bad) return fail(res, ctx, 'unsupported_tool_type', { param: 'tools', message: `Unsupported tool type "${bad?.type}"; only function tools are accepted.` });

  const names = tools.map((t) => (anthropic ? t.name : t.function?.name));
  const reply = buildReply(state, model.id, body, names, body.tool_choice ?? null);
  (anthropic ? sendAnthropicMessage : sendOpenAIChat)(res, ctx, body, reply);
}

// --------------------------------------------------------------------------
// Server
// --------------------------------------------------------------------------

async function handle(req, res, state) {
  const path = new URL(req.url, 'http://mock.invalid').pathname;
  if (path.startsWith('/surplus/')) return surplus(req, res, state, path.slice('/surplus'.length));
  if (path.startsWith('/akash/')) return akash(req, res, state, path.slice('/akash'.length));
  if (req.method === 'GET' && path === '/__mock/health') return sendJson(res, 200, { ok: true });
  if (req.method === 'GET' && path === '/__mock/last-request') return sendJson(res, 200, { last_request: state.last });
  if (req.method === 'POST' && path === '/__mock/reset') {
    Object.assign(state, { seq: 0, last: null });
    return sendJson(res, 200, { ok: true });
  }
  fail(res, {}, 'mock_route_not_found');
}

/**
 * Start the mock on 127.0.0.1. Port 0 (the default) picks a free port.
 * Resolves to { server, port, baseUrl, surplusBaseUrl, akashBaseUrl, close }.
 */
export function startMockGateway({ port = 0 } = {}) {
  const state = { seq: 0, last: null }; // per-server, so ids are deterministic per instance
  const server = http.createServer((req, res) => {
    res.sendDate = false; // no wall-clock Date header: responses are byte-for-byte reproducible
    handle(req, res, state).catch((err) => {
      if (res.headersSent) return res.destroy();
      sendJson(res, 500, { error: { message: String(err?.message ?? err), type: 'mock_error', code: 'mock_internal_error' } });
    });
  });
  return new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(port, '127.0.0.1', () => {
      const baseUrl = `http://127.0.0.1:${server.address().port}`;
      const close = () =>
        new Promise((done, failed) => {
          server.close((err) => (err ? failed(err) : done()));
          server.closeAllConnections(); // drop keep-alive sockets so nothing holds the event loop open
        });
      resolve({ server, port: server.address().port, baseUrl, surplusBaseUrl: `${baseUrl}/surplus`, akashBaseUrl: `${baseUrl}/akash`, close });
    });
  });
}

// `node bridge/mock-gateway/server.js [port]` (default 8787; 0 picks a free port)
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const gateway = await startMockGateway({ port: Number(process.argv[2] ?? process.env.MOCK_GATEWAY_PORT ?? 8787) });
  console.log(`mock-gateway listening on ${gateway.baseUrl}`);
  console.log(`  surplus base: ${gateway.surplusBaseUrl}`);
  console.log(`  akash base:   ${gateway.akashBaseUrl}`);
  for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => gateway.close().then(() => process.exit(0)));
}
