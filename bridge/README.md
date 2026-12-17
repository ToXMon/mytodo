# bridge/

Node.js code that runs off the device.

- `mock-gateway/` is a zero-dependency Node.js 22+ server that imitates Surplus Intelligence and AkashML, including their failure modes, so the app and tests never call live endpoints or spend credits. Its tests are in `validation/` and run with `node --test "validation/*.test.mjs"` from the repo root.
- The Mode B remote actuation bridge (client side of a user-hosted opensky or Freefall MCP host) is planned for Stage 8. Any desktop-side helper for it belongs here.

Rules: Node.js built-ins only, no `package.json` dependencies, no outbound network calls.
