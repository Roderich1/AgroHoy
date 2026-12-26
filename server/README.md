# AgroHoy OCR gateway

Node.js 24 or newer; no dependencies. Start with `node server/ocr_proxy.mjs`.
Inject these environment variables from your deployment's secret/config store:

- `OCR_OPERATOR_TOKEN`: random bearer credential for this installation (at least 32 characters; rotate it outside the app). This is **not** the Gemini or OpenAI API key. The mobile app supplies its runtime session credential only to the configured HTTPS gateway.
- `OCR_PROVIDER`: optional (`gemini` or `openai`). Defaults to `gemini` when `GEMINI_API_KEY` is set, or `openai` when only `OPENAI_API_KEY` is set.
- **Gemini (primary):**
  - `GEMINI_API_KEY`: upstream Gemini credential available only to this process (sent exclusively via `x-goog-api-key`, never in URLs or logs).
  - `OCR_GEMINI_MODEL`: optional (defaults to `gemini-2.5-flash`).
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
(`Cache-Control: no-store`). Non-GET requests return `405` (`Allow: GET`); missing or
invalid tokens return `401`.

`POST /v1/scan/extract` takes an authenticated JSON object with `kind` (`purchase`,
`grain`, or `quick_expense`) and ordered `pages` (objects containing a base64 JPEG in
`jpeg`). It accepts up to ten pages of 1 MiB each. Its success response has exactly
`kind`, `header`, `lines`, and `uncertain`. Numeric fields are strings, never JSON
numbers; missing/illegible fields are null.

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

Only send authorized documents. The OCR gateway does not persist or log images;
it submits images to the configured upstream with `store:false`. That flag is
not a guarantee about upstream retention; check the deployment's provider/data
policy before using real receipts.

`node --test server/ocr_proxy.test.mjs` exercises a loopback gateway and an injected upstream fixture without credentials, a real receipt, or an external request. These tests do not establish accuracy on the roadmap's anonymized photo set.
