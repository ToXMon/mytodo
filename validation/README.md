# validation/

Checks that run without a Mac, and written records of checks that needed one.

- `*.test.mjs` files are run by the Node.js built-in test runner from the repo root: `node --test "validation/*.test.mjs"`. They need Node.js 22 or later and no installed packages.
- `mock-gateway.test.mjs` exercises `bridge/mock-gateway/` across every provider edge case the spec lists.
- Notes from macOS runs (`swift test` output, Simulator accessibility audits, device memory measurements for the broadcast extension) are recorded here as dated Markdown files, citing the requirement IDs from `docs/product-spec-1.0.md` section 10.

No test in this folder may contact `api.surplusintelligence.ai` or `api.akashml.com`.
