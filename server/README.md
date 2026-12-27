# AgroHoy OCR gateway

Node.js 24 or newer; no dependencies. Start with `node server/ocr_proxy.mjs`.
Inject these environment variables from your deployment's secret/config store:

- `OCR_OPERATOR_TOKEN`: random bearer credential for this installation (at least 32 characters; rotate it outside the app). This is **not** the Gemini or OpenAI API key. The mobile app supplies its runtime session credential only to the configured HTTPS gateway.
- `OCR_PROVIDER`: optional (`gemini` or `openai`). Defaults to `gemini` when `GEMINI_API_KEY` is set, or `openai` when only `OPENAI_API_KEY` is set.
- **Gemini (primary):**
  - `GEMINI_API_KEY`: upstream Gemini credential available only to this process (sent exclusively via `x-goog-api-key`, never in URLs or logs).
  - `OCR_GEMINI_MODEL`: optional (defaults to `gemini-2.5-flash`).
  - `OCR_GEMINI_THINKING_BUDGET`: optional non-negative integer controlling `generationConfig.thinkingConfig.thinkingBudget` (defaults to `0` on `gemini-2.5-*` models for lower latency, and is omitted by default on Gemini 3+ / other models such as `gemini-3.5-flash-lite`; set to `none` to force omitting `thinkingConfig`). Transient upstream `429`/`503` responses perform 1 short retry (`1200 ms`) before returning an error.
  - `OCR_GEMINI_HIGH_PRECISION_BUDGET`: optional non-negative integer (default `1024`, or `none`) used on `gemini-2.5-*` models when the client sends `highPrecision: true` or during the single automatic rescue pass after a `422 invalid_extraction` on a fast (`thinkingBudget: 0`) read. Ignored when `thinkingConfig` is disabled (`null`).
- **OpenAI (secondary):**
  - `OPENAI_API_KEY`: upstream credential available only to this process.
  - `OCR_OPENAI_MODEL`: a deployed model supporting both [image inputs](https://developers.openai.com/api/docs/guides/images-vision) and [Structured Outputs](https://developers.openai.com/api/docs/guides/structured-outputs).
- `OCR_HOST`: optional bind address (defaults to `127.0.0.1`).
- `PORT` / `OCR_PORT`: optional listening port (`PORT` takes precedence over `OCR_PORT`, defaults to `8787`).

Put the listener behind a trusted TLS reverse proxy (HTTPS). Disable access-body and
authorization header logging, enforce matching size and time limits, and use a separate,
revocable operator session per deployment or a trusted identity gateway for multi-user
access. The built-in operator credential is installation-scoped, not a per-user identity
system. Do not embed either credential in mobile build flags, source code or client logs.

`GET /v1/health` requires `Authorization: Bearer <OCR_OPERATOR_TOKEN>` and returns
`200` with `{ "ok": true, "provider": "...", "model": "...", "kinds": ["purchase", "grain", "quick_expense"] }`
(plus `"voice": true` when `extractVoice` is enabled and `"assistant": true` when `askAssistant` is enabled, as in CLI Gemini mode;
`Cache-Control: no-store`). Non-GET requests return `405` (`Allow: GET`); missing or
invalid tokens return `401`.

`POST /v1/scan/extract` takes an authenticated JSON object with `kind` (`purchase`,
`grain`, or `quick_expense`), ordered `pages` (objects containing a base64 JPEG in
`jpeg`), optional `hints` (plain object with any subset of `products`, `suppliers`,
or `producers`, each up to 120 non-empty strings of max 80 chars with no control
characters; passed to the model only as untrusted handwriting-disambiguation context),
and optional boolean `highPrecision` (uses `OCR_GEMINI_HIGH_PRECISION_BUDGET` on
thinking-budget models).
It accepts up to ten pages of 1 MiB each. Gemini requests use per-kind OpenAPI 3.0
schemas and focused prompts to reduce latency and truncation; extractors then
normalize model output (locale decimals, currency tokens, `> 512` char truncation,
deduplicating/filtering `uncertain`, and expanding to the full canonical shape) before
strict validation. Its success response has exactly `kind`, `header`, `lines`, and
`uncertain`. Numeric fields are strings, never JSON numbers; missing/illegible fields
are null.

- **`purchase`:** `header` (`number`, `supplier`, `date`, `currency`, `exchangeRate`,
  `total`, `notes`) and `lines` (`label`, `quantity`, `unitPrice`, `subtotal`,
  `currency`, `notes`). A currency on a line applies to its price and subtotal; a
  missing line currency inherits the document currency. `exchangeRate` is BOB per USD.
- **`grain`:** `header` (`industry`, `date`, `currency`, `total`, `paymentDate`,
  `notes`) and `lines` (`guide`, `plate`, `producer`, `netWeight`, `discountWeight`,
  `liquidWeight`, `unitPrice`, `subtotal`, `notes`). Weights are signed kilograms and
  unit prices are Bs/TN.
- **`quick_expense`** (loose receipts of freight, harvest, diesel, machinery, or cash
  expenses): `header` (`date`, `supplier` — supplier or driver, `currency` `BOB`/`USD`,
  `exchangeRate` when USD, `total`, `notes`) and optional `lines` (`label`, `quantity`,
  `unitPrice`, `subtotal`, `currency`, `notes`; left empty when the receipt only shows
  a total).

Confidence is marked with paths such as `header.total` or `lines.1.label`. Incomplete
outputs, refusals and malformed documents yield sanitized errors; no data is accepted
into inventory, operating costs, or cash by this service without explicit human
confirmation inside the app.

`POST /v1/voice/extract` accepts an authenticated JSON object with base64 `audio`
(`64 B` to `2 MiB`, magic-header verified), `mimeType` (`audio/mp4`, `audio/aac`,
`audio/m4a`, `audio/mpeg`, `audio/ogg`, `audio/webm`, or `audio/wav`), optional
`referenceDate` (`YYYY-MM-DD`, used to resolve relative words like *"hoy"* or *"ayer"*),
and optional bounded `hints`. When `extractVoice` is not configured (e.g. OpenAI-only
mode), it returns `501 { "error": "voice_not_supported" }`. On Gemini it sends
`inlineData`, `thinkingConfig`, and a strict OpenAPI 3.0 response schema, normalizes
decimals/currency tokens/lengths, and returns `{ transcript, summary, suggestedIntent,
date, amount, currency, party, plotHint, productHint, quantityHint, uncertain }` with
`Cache-Control: no-store`.

`POST /v1/assistant/ask` accepts an authenticated JSON object with `question`
(`1..800` chars, no forbidden control characters), read-only `snapshot` (non-empty
plain object `<= 512 KiB` with pre-computed exact strings, base layer plus optional
`details` blocks and `loadedScopes`/`availableScopes`), and optional `history`
(up to `8` turns of `{ role: 'user' | 'assistant', text: 1..800 chars }`). Total body
limit is `640 KiB`. When `askAssistant` is not configured (e.g. OpenAI-only mode), it
returns `501 { "error": "assistant_not_supported" }`. On Gemini (`maxOutputTokens: 4096`)
it treats both the snapshot and user question as untrusted read-only data, uses OpenAPI 3.0
structured output, and returns `{ answer, highlights, followUps, dataSufficient }` (up to
`4000` chars, `10` highlights of `200` chars, `4` followUps of `100` chars) with optional
`requestScopes` (`0..4` unique values from the 9 allowed detail scopes, omitted when empty
for backward compatibility) and `Cache-Control: no-store`.

Only send authorized documents. The OCR gateway does not persist or log images or audio;
it submits images to the configured upstream with `store:false`. That flag is
not a guarantee about upstream retention; check the deployment's provider/data
policy before using real receipts.

`node --test server/ocr_proxy.test.mjs` exercises a loopback gateway and an injected upstream fixture without credentials, a real receipt, or an external request. These tests do not establish accuracy on the roadmap's anonymized photo set.
