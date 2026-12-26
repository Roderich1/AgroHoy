import assert from 'node:assert/strict';
import { once } from 'node:events';
import test from 'node:test';
import { createGeminiExtractor, createOcrServer, createOpenAiExtractor } from './ocr_proxy.mjs';

const operatorToken = 'fixture-operator-bearer-not-a-real-token';
const apiKey = 'fixture-upstream-secret-not-a-real-key';
const jpeg = Buffer.from([255, 216, 255, 224, 255, 217]).toString('base64');
const fixture = {
  kind: 'purchase',
  header: {
    number: null, supplier: null, industry: null, date: null,
    currency: 'BOB', exchangeRate: null, total: null, paymentDate: null, notes: null,
  },
  lines: [],
  uncertain: ['header.total'],
};

async function listen(t, options) {
  const server = createOcrServer({ operatorToken, ...options });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => {
    server.closeAllConnections();
    return new Promise((resolve, reject) =>
      server.close((error) => error ? reject(error) : resolve()));
  });
  return `http://127.0.0.1:${server.address().port}`;
}

function send(base, { token = operatorToken, payload, path = '/v1/scan/extract' } = {}) {
  return fetch(base + path, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    body: JSON.stringify(payload ?? { kind: 'purchase', pages: [{ jpeg }] }),
  });
}

test('authorizes before extraction and preserves exact wire schema', async (t) => {
  let calls = 0;
  const base = await listen(t, { extract: async (kind, pages) => {
    calls++;
    assert.equal(kind, 'purchase');
    assert.deepEqual(pages, [jpeg, jpeg]);
    return fixture;
  } });
  for (const token of ['', 'wrong']) {
    const response = await send(base, {token});
    assert.equal(response.status, 401);
    assert.deepEqual(await response.json(), { error: 'unauthorized' });
  }
  assert.equal(calls, 0);
  const response = await send(base, {payload: {kind: 'purchase', pages: [{jpeg}, {jpeg}]}});
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.deepEqual(await response.json(), fixture);
  assert.equal(calls, 1);
});

test('rejects oversized and malformed requests without contacting extraction', async (t) => {
  const base = await listen(t, { extract: async () => assert.fail(), maxBodyBytes: 128 });
  const result = await send(base, {payload: {kind: 'purchase', pages: [{jpeg: 'x'.repeat(500)}]}});
  assert.equal(result.status, 413);
  const malformed = await send(base, {payload: {kind: 'purchase', pages: [{jpeg: 'not-a-jpeg'}]}});
  assert.equal(malformed.status, 400);
});

test('uses fixed OpenAI Responses target with strict schema and no store/tools', async () => {
  const extract = createOpenAiExtractor({apiKey, model: 'configured-vision-model', fetcher: async (url, req) => {
    assert.equal(url, 'https://api.openai.com/v1/responses');
    assert.equal(req.redirect, 'error');
    assert.equal(req.headers.Authorization, `Bearer ${apiKey}`);
    const body = JSON.parse(req.body);
    assert.equal(body.store, false);
    assert.equal(body.model, 'configured-vision-model');
    assert.equal(body.tools, undefined);
    assert.equal(body.text.format.strict, true);
    assert.equal(body.text.format.schema.additionalProperties, false);
    assert.match(body.input[0].content[0].text, /untrusted/i);
    assert.equal(body.input[1].content[1].image_url, `data:image/jpeg;base64,${jpeg}`);
    return new Response(JSON.stringify({status: 'completed', output: [
      {type: 'message', content: [{type: 'output_text', text: JSON.stringify(fixture)}]},
    ]}), {status: 200});
  }});
  assert.deepEqual(await extract('purchase', [jpeg]), fixture);
});

test('never exposes upstream details or returns the wrong document kind', async (t) => {
  const base = await listen(t, { extract: async () => ({...fixture, kind: 'grain'}) });
  const result = await send(base);
  assert.equal(result.status, 422);
  assert.deepEqual(await result.json(), {error: 'invalid_extraction'});
  const extract = createOpenAiExtractor({apiKey, model: 'fixture', fetcher: async () => {
    throw new Error(apiKey);
  }});
  await assert.rejects(extract('purchase', [jpeg]), (error) =>
    !String(error).includes(apiKey));
});

test('enforces an authenticated extraction budget without a second model call', async (t) => {
  let calls = 0;
  const base = await listen(t, {
    maxPerMinute: 1,
    extract: async () => {
      calls++;
      return fixture;
    },
  });
  assert.equal((await send(base, {token: 'wrong'})).status, 401);
  assert.equal((await send(base)).status, 200);
  const response = await send(base);
  assert.equal(response.status, 429);
  assert.equal(response.headers.get('retry-after'), '60');
  assert.deepEqual(await response.json(), {error: 'rate_limited'});
  assert.equal(calls, 1);
});

test('accepts quick_expense receipts with optional lines and rejects invalid schemas', async (t) => {
  const quickWithLines = {
    kind: 'quick_expense',
    header: {
      number: 'R-45', supplier: 'Transportes Sur', industry: null, date: '2026-06-12',
      currency: 'BOB', exchangeRate: null, total: '1200.00', paymentDate: null, notes: 'Flete soya',
    },
    lines: [{
      label: 'Flete grano', quantity: '12', unitPrice: '100', subtotal: '1200.00',
      currency: 'BOB', notes: null, guide: null, plate: null,
      netWeight: null, discountWeight: null, liquidWeight: null, producer: null,
    }],
    uncertain: ['lines.0.quantity'],
  };
  const quickTotalOnly = {
    kind: 'quick_expense',
    header: {
      number: null, supplier: 'Estación Norte', industry: null, date: '2026-06-13',
      currency: 'USD', exchangeRate: '6.96', total: '200.00', paymentDate: null, notes: 'Diésel',
    },
    lines: [],
    uncertain: [],
  };

  let next = quickWithLines;
  const base = await listen(t, { extract: async (kind) => {
    assert.equal(kind, 'quick_expense');
    return next;
  } });

  const withLinesRes = await send(base, { payload: { kind: 'quick_expense', pages: [{ jpeg }] } });
  assert.equal(withLinesRes.status, 200);
  assert.equal(withLinesRes.headers.get('cache-control'), 'no-store');
  assert.deepEqual(await withLinesRes.json(), quickWithLines);

  next = quickTotalOnly;
  const totalOnlyRes = await send(base, { payload: { kind: 'quick_expense', pages: [{ jpeg }] } });
  assert.equal(totalOnlyRes.status, 200);
  assert.deepEqual(await totalOnlyRes.json(), quickTotalOnly);

  next = { ...quickTotalOnly, header: { ...quickTotalOnly.header, extra: 'bad' } };
  const extraKeyRes = await send(base, { payload: { kind: 'quick_expense', pages: [{ jpeg }] } });
  assert.equal(extraKeyRes.status, 422);
  assert.deepEqual(await extraKeyRes.json(), { error: 'invalid_extraction' });

  next = { ...quickTotalOnly, kind: 'purchase' };
  const wrongKindRes = await send(base, { payload: { kind: 'quick_expense', pages: [{ jpeg }] } });
  assert.equal(wrongKindRes.status, 422);
  assert.deepEqual(await wrongKindRes.json(), { error: 'invalid_extraction' });

  next = { ...quickTotalOnly, uncertain: ['lines.0.subtotal'] };
  const badUncertainRes = await send(base, { payload: { kind: 'quick_expense', pages: [{ jpeg }] } });
  assert.equal(badUncertainRes.status, 422);
  assert.deepEqual(await badUncertainRes.json(), { error: 'invalid_extraction' });
});

test('uses fixed Gemini generateContent endpoint, x-goog-api-key header, OpenAPI schema and filters thoughts', async () => {
  const assertNoAdditionalProps = (node) => {
    if (!node || typeof node !== 'object') return;
    assert.equal(Object.hasOwn(node, 'additionalProperties'), false);
    assert.equal(Array.isArray(node.type), false);
    for (const value of Object.values(node)) assertNoAdditionalProps(value);
  };

  const extract = createGeminiExtractor({
    apiKey,
    model: 'gemini-2.5-flash',
    fetcher: async (url, req) => {
      assert.equal(
        url,
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
      );
      assert.equal(url.includes(apiKey), false);
      assert.equal(req.redirect, 'error');
      assert.equal(req.headers['x-goog-api-key'], apiKey);
      const body = JSON.parse(req.body);
      assert.match(body.systemInstruction.parts[0].text, /untrusted/i);
      assert.match(body.systemInstruction.parts[0].text, /Bolivian/i);
      assert.equal(body.contents[0].parts[1].inlineData.mimeType, 'image/jpeg');
      assert.equal(body.contents[0].parts[1].inlineData.data, jpeg);
      assert.equal(body.generationConfig.temperature, 0);
      assert.equal(body.generationConfig.responseMimeType, 'application/json');
      assert.equal(body.generationConfig.responseSchema.type, 'OBJECT');
      assertNoAdditionalProps(body.generationConfig.responseSchema);
      return new Response(JSON.stringify({
        candidates: [{
          finishReason: 'STOP',
          content: {
            parts: [
              { thought: true, text: 'internal reasoning should be ignored' },
              { text: JSON.stringify(fixture) },
            ],
          },
        }],
      }), { status: 200 });
    },
  });

  assert.deepEqual(await extract('purchase', [jpeg]), fixture);
});

test('maps Gemini errors cleanly without leaking the API key', async () => {
  const rateLimited = createGeminiExtractor({
    apiKey,
    fetcher: async () => new Response('quota exceeded', { status: 429 }),
  });
  await assert.rejects(rateLimited('purchase', [jpeg]), (error) => {
    assert.equal(error.status, 429);
    assert.equal(error.code, 'model_unavailable');
    return !String(error).includes(apiKey);
  });

  const safetyBlocked = createGeminiExtractor({
    apiKey,
    fetcher: async () => new Response(JSON.stringify({
      candidates: [{ finishReason: 'SAFETY', content: { parts: [] } }],
    }), { status: 200 }),
  });
  await assert.rejects(safetyBlocked('purchase', [jpeg]), (error) => {
    assert.equal(error.status, 422);
    assert.equal(error.code, 'invalid_extraction');
    return true;
  });

  const invalidJson = createGeminiExtractor({
    apiKey,
    fetcher: async () => new Response(JSON.stringify({
      candidates: [{ finishReason: 'STOP', content: { parts: [{ text: '{bad' }] } }],
    }), { status: 200 }),
  });
  await assert.rejects(invalidJson('purchase', [jpeg]), (error) => {
    assert.equal(error.status, 422);
    assert.equal(error.code, 'invalid_extraction');
    return true;
  });

  const timedOut = createGeminiExtractor({
    apiKey,
    timeoutMs: 25,
    fetcher: async (_url, req) => new Promise((_resolve, reject) => {
      req.signal.addEventListener('abort', () => reject(new Error(`aborted ${apiKey}`)));
    }),
  });
  await assert.rejects(timedOut('purchase', [jpeg]), (error) => {
    assert.equal(error.status, 504);
    assert.equal(error.code, 'model_timeout');
    return !String(error).includes(apiKey);
  });
});

test('serves authenticated GET /v1/health with no-store', async (t) => {
  const base = await listen(t, {
    provider: 'gemini',
    model: 'gemini-2.5-flash',
    extract: async () => assert.fail(),
  });

  const wrongMethod = await fetch(`${base}/v1/health`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${operatorToken}` },
  });
  assert.equal(wrongMethod.status, 405);
  assert.equal(wrongMethod.headers.get('allow'), 'GET');

  const unauth = await fetch(`${base}/v1/health`);
  assert.equal(unauth.status, 401);
  assert.equal(unauth.headers.get('www-authenticate'), 'Bearer');

  const ok = await fetch(`${base}/v1/health`, {
    headers: { Authorization: `Bearer ${operatorToken}` },
  });
  assert.equal(ok.status, 200);
  assert.equal(ok.headers.get('cache-control'), 'no-store');
  assert.deepEqual(await ok.json(), {
    ok: true,
    provider: 'gemini',
    model: 'gemini-2.5-flash',
    kinds: ['purchase', 'grain', 'quick_expense'],
  });
});
