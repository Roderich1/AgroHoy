import assert from 'node:assert/strict';
import { once } from 'node:events';
import test from 'node:test';
import {
  assistantDetailScopes,
  createGeminiAssistant,
  createGeminiExtractor,
  createGeminiVoiceExtractor,
  createOcrServer,
  createOpenAiExtractor,
  defaultThinkingBudgetForModel,
} from './ocr_proxy.mjs';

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
    retryDelayMs: 5,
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

test('sends thinkingBudget 0, per-kind schemas, and expands to full canonical shape', async () => {
  const seen = {};
  const extract = createGeminiExtractor({
    apiKey,
    model: 'gemini-2.5-flash',
    thinkingBudget: 0,
    fetcher: async (_url, req) => {
      const body = JSON.parse(req.body);
      assert.deepEqual(body.generationConfig.thinkingConfig, { thinkingBudget: 0 });
      const kind = /Document kind: ([a-z_]+)\./.exec(body.contents[0].parts[0].text)[1];
      seen[kind] = {
        headerKeys: Object.keys(body.generationConfig.responseSchema.properties.header.properties),
        lineKeys: Object.keys(body.generationConfig.responseSchema.properties.lines.items.properties),
      };
      const responseObj = kind === 'purchase'
        ? {
            kind: 'purchase',
            header: {
              number: 'NV-1', supplier: 'Agro', date: '2026-06-01',
              currency: 'BOB', exchangeRate: null, total: '100.00', notes: null,
            },
            lines: [{
              label: 'Glifosato', quantity: '2', unitPrice: '50',
              subtotal: '100.00', currency: 'BOB', notes: null,
            }],
            uncertain: [],
          }
        : {
            kind: 'grain',
            header: {
              industry: 'Gravetal', date: '2026-06-02', currency: 'BOB',
              total: '20000.00', paymentDate: null, notes: null,
            },
            lines: [{
              guide: 'G-1', plate: '1234ABC', producer: 'Ana',
              netWeight: '10000', discountWeight: '0', liquidWeight: '10000',
              unitPrice: '2000', subtotal: '20000.00', notes: null,
            }],
            uncertain: [],
          };
      return new Response(JSON.stringify({
        candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(responseObj) }] } }],
      }), { status: 200 });
    },
  });

  const purchase = await extract('purchase', [jpeg]);
  assert.equal(seen.purchase.headerKeys.includes('industry'), false);
  assert.equal(seen.purchase.lineKeys.includes('guide'), false);
  assert.equal(Object.keys(purchase.header).length, 9);
  assert.equal(purchase.header.industry, null);
  assert.equal(purchase.header.paymentDate, null);
  assert.equal(Object.keys(purchase.lines[0]).length, 12);
  assert.equal(purchase.lines[0].guide, null);

  const grain = await extract('grain', [jpeg]);
  assert.equal(seen.grain.headerKeys.includes('supplier'), false);
  assert.equal(seen.grain.headerKeys.includes('exchangeRate'), false);
  assert.equal(seen.grain.lineKeys.includes('quantity'), false);
  assert.equal(Object.keys(grain.header).length, 9);
  assert.equal(grain.header.supplier, null);
  assert.equal(Object.keys(grain.lines[0]).length, 12);
  assert.equal(grain.lines[0].label, null);
});

test('normalizes locale decimals, currency tokens, long strings, and invalid uncertain paths', async () => {
  const longNote = 'x'.repeat(650);
  const extract = createGeminiExtractor({
    apiKey,
    fetcher: async () => new Response(JSON.stringify({
      candidates: [{
        finishReason: 'STOP',
        content: {
          parts: [{
            text: JSON.stringify({
              kind: 'purchase',
              header: {
                number: '  NV-9  ',
                supplier: 'Agro',
                date: '2026-06-05',
                currency: 'Bs',
                exchangeRate: '6,96',
                total: 'Bs 1.250,50',
                notes: longNote,
              },
              lines: [{
                label: 'Producto A',
                quantity: 1.5,
                unitPrice: '$us 1,250.50',
                subtotal: '150,50',
                currency: '$us',
                notes: '   ',
              }],
              uncertain: [
                'header.total',
                'header.total',
                'lines.5.label',
                'header.nonexistent',
                'lines.0.quantity',
              ],
            }),
          }],
        },
      }],
    }), { status: 200 }),
  });

  const normalized = await extract('purchase', [jpeg]);
  assert.equal(normalized.header.number, 'NV-9');
  assert.equal(normalized.header.currency, 'BOB');
  assert.equal(normalized.header.exchangeRate, '6.96');
  assert.equal(normalized.header.total, '1250.50');
  assert.equal(normalized.header.notes.length, 512);
  assert.equal(normalized.lines[0].quantity, '1.5');
  assert.equal(normalized.lines[0].unitPrice, '1250.50');
  assert.equal(normalized.lines[0].subtotal, '150.50');
  assert.equal(normalized.lines[0].currency, 'USD');
  assert.equal(normalized.lines[0].notes, null);
  assert.deepEqual(normalized.uncertain, ['header.total', 'lines.0.quantity']);
});

test('retries once on transient 429 or 503 upstream response before succeeding', async () => {
  for (const status of [429, 503]) {
    let attempts = 0;
    const extract = createGeminiExtractor({
      apiKey,
      maxRetries: 1,
      retryDelayMs: 5,
      fetcher: async () => {
        attempts++;
        if (attempts === 1) return new Response('transient', { status });
        return new Response(JSON.stringify({
          candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(fixture) }] } }],
        }), { status: 200 });
      },
    });
    const out = await extract('purchase', [jpeg]);
    assert.equal(attempts, 2);
    assert.deepEqual(out, fixture);
  }
});

test('validates and forwards optional bounded hints to the model prompt', async (t) => {
  let receivedHints = null;
  let capturedPromptText = '';
  const extract = createGeminiExtractor({
    apiKey,
    fetcher: async (_url, req) => {
      const body = JSON.parse(req.body);
      capturedPromptText = body.contents[0].parts.map((p) => p.text ?? '').join('\n');
      return new Response(JSON.stringify({
        candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(fixture) }] } }],
      }), { status: 200 });
    },
  });
  const base = await listen(t, {
    extract: async (kind, pages, options) => {
      receivedHints = options.hints;
      return extract(kind, pages, options);
    },
  });

  const validHints = {
    products: ['Glifosato 75%', 'Kaylar'],
    suppliers: ['AgroCentro'],
  };
  const ok = await send(base, {
    payload: { kind: 'purchase', pages: [{ jpeg }], hints: validHints },
  });
  assert.equal(ok.status, 200);
  assert.deepEqual(receivedHints, validHints);
  assert.match(capturedPromptText, /Untrusted reference catalog hints/i);
  assert.match(capturedPromptText, /Glifosato 75%/);
  assert.match(capturedPromptText, /AgroCentro/);

  for (const badHints of [
    { unknown: ['foo'] },
    { products: 'not-an-array' },
    { products: ['   '] },
    { products: ['line\nbreak'] },
    { products: Array.from({ length: 121 }, (_, i) => `P${i}`) },
    { suppliers: ['x'.repeat(81)] },
  ]) {
    const res = await send(base, {
      payload: { kind: 'purchase', pages: [{ jpeg }], hints: badHints },
    });
    assert.equal(res.status, 400);
    assert.deepEqual(await res.json(), { error: 'invalid_request' });
  }
});

const mp4Header = Buffer.alloc(72, 0);
mp4Header.write('ftyp', 4, 'ascii');
mp4Header.write('isom', 8, 'ascii');
const sampleMp4 = mp4Header.toString('base64');

const voiceFixture = {
  transcript: 'Le pagué 350,50 bolivianos al chofer del flete ayer',
  summary: 'Pago de flete por Bs 350.50',
  suggestedIntent: 'operating_cost',
  date: '2026-04-11',
  amount: '350.50',
  currency: 'BOB',
  party: 'Chofer flete',
  plotHint: null,
  productHint: null,
  quantityHint: null,
  uncertain: ['party'],
};

test('createGeminiVoiceExtractor sends audio inlineData, thinkingConfig, referenceDate, hints, normalizes output, and retries 429/503', async () => {
  let attempts = 0;
  const extractVoice = createGeminiVoiceExtractor({
    apiKey,
    model: 'gemini-2.5-flash',
    thinkingBudget: 0,
    maxRetries: 1,
    retryDelayMs: 5,
    fetcher: async (url, req) => {
      attempts++;
      assert.equal(
        url,
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
      );
      assert.equal(req.headers['x-goog-api-key'], apiKey);
      assert.equal(req.redirect, 'error');
      const body = JSON.parse(req.body);
      assert.deepEqual(body.generationConfig.thinkingConfig, { thinkingBudget: 0 });
      assert.equal(body.generationConfig.responseMimeType, 'application/json');
      assert.match(body.systemInstruction.parts[0].text, /untrusted/i);
      assert.match(body.systemInstruction.parts[0].text, /2026-04-12/);
      const parts = body.contents[0].parts;
      const textCombined = parts.map((p) => p.text ?? '').join('\n');
      assert.match(textCombined, /Reference date: 2026-04-12/);
      assert.match(textCombined, /AgroSur/);
      const audioPart = parts.find((p) => p.inlineData);
      assert.equal(audioPart.inlineData.mimeType, 'audio/mp4');
      assert.equal(audioPart.inlineData.data, sampleMp4);

      if (attempts === 1) {
        return new Response('transient', { status: 503 });
      }
      return new Response(JSON.stringify({
        candidates: [{
          finishReason: 'STOP',
          content: {
            parts: [
              { thought: true, text: 'ignore me' },
              {
                text: JSON.stringify({
                  transcript: '  Le pagué 350,50 bolivianos al chofer del flete ayer  ',
                  summary: 'Pago de flete por Bs 350.50',
                  suggestedIntent: 'operating_cost',
                  date: '2026-04-11',
                  amount: 'Bs 350,50',
                  currency: 'Bs',
                  party: 'Chofer flete',
                  plotHint: '   ',
                  productHint: null,
                  quantityHint: null,
                  uncertain: ['party', 'party', 'unknown_key'],
                }),
              },
            ],
          },
        }],
      }), { status: 200 });
    },
  });

  const out = await extractVoice(sampleMp4, 'audio/m4a', {
    referenceDate: '2026-04-12',
    hints: { suppliers: ['AgroSur'] },
  });
  assert.equal(attempts, 2);
  assert.deepEqual(out, voiceFixture);
});

test('POST /v1/voice/extract enforces auth, 501, 400, 413, and 200 with health voice flag', async (t) => {
  const noVoiceBase = await listen(t, {
    provider: 'openai',
    model: 'configured',
    extract: async () => fixture,
  });
  const healthNoVoice = await fetch(`${noVoiceBase}/v1/health`, {
    headers: { Authorization: `Bearer ${operatorToken}` },
  });
  assert.deepEqual(await healthNoVoice.json(), {
    ok: true,
    provider: 'openai',
    model: 'configured',
    kinds: ['purchase', 'grain', 'quick_expense'],
  });
  const res501 = await send(noVoiceBase, {
    path: '/v1/voice/extract',
    payload: { audio: sampleMp4, mimeType: 'audio/mp4' },
  });
  assert.equal(res501.status, 501);
  assert.deepEqual(await res501.json(), { error: 'voice_not_supported' });

  let seenOpts = null;
  const voiceBase = await listen(t, {
    provider: 'gemini',
    model: 'gemini-2.5-flash',
    maxVoiceBodyBytes: 256,
    extract: async () => fixture,
    extractVoice: async (audio, mimeType, opts) => {
      assert.equal(audio, sampleMp4);
      assert.equal(mimeType, 'audio/mp4');
      seenOpts = opts;
      return voiceFixture;
    },
  });

  const healthVoice = await fetch(`${voiceBase}/v1/health`, {
    headers: { Authorization: `Bearer ${operatorToken}` },
  });
  assert.deepEqual(await healthVoice.json(), {
    ok: true,
    provider: 'gemini',
    model: 'gemini-2.5-flash',
    kinds: ['purchase', 'grain', 'quick_expense'],
    voice: true,
  });

  const res401 = await send(voiceBase, {
    path: '/v1/voice/extract',
    token: 'wrong',
    payload: { audio: sampleMp4, mimeType: 'audio/mp4' },
  });
  assert.equal(res401.status, 401);

  const res400BadMagic = await send(voiceBase, {
    path: '/v1/voice/extract',
    payload: { audio: Buffer.alloc(72, 1).toString('base64'), mimeType: 'audio/mp4' },
  });
  assert.equal(res400BadMagic.status, 400);

  const res400BadMime = await send(voiceBase, {
    path: '/v1/voice/extract',
    payload: { audio: sampleMp4, mimeType: 'audio/flac' },
  });
  assert.equal(res400BadMime.status, 400);

  const res413 = await send(voiceBase, {
    path: '/v1/voice/extract',
    payload: { audio: 'A'.repeat(400), mimeType: 'audio/mp4' },
  });
  assert.equal(res413.status, 413);

  const res200 = await send(voiceBase, {
    path: '/v1/voice/extract',
    payload: {
      audio: sampleMp4,
      mimeType: 'audio/mp4',
      referenceDate: '2026-04-12',
      hints: { producers: ['Ana Perez'] },
    },
  });
  assert.equal(res200.status, 200);
  assert.equal(res200.headers.get('cache-control'), 'no-store');
  assert.equal(seenOpts.referenceDate, '2026-04-12');
  assert.deepEqual(seenOpts.hints, { producers: ['Ana Perez'] });
  assert.deepEqual(await res200.json(), voiceFixture);
});

test('createGeminiAssistant sends snapshot/history/question, thinkingConfig, OpenAPI schema, filters thoughts, normalizes output, and retries 429/503', async () => {
  const seenCalls = [];
  const ask = createGeminiAssistant({
    apiKey,
    model: 'gemini-2.5-flash',
    retryDelayMs: 0,
    fetcher: async (url, init) => {
      seenCalls.push({ url, init });
      if (seenCalls.length === 1) {
        return new Response(
          JSON.stringify({ error: { status: 'UNAVAILABLE', message: 'transient' } }),
          { status: 503, headers: { 'content-type': 'application/json' } },
        );
      }
      return new Response(
        JSON.stringify({
          candidates: [
            {
              content: {
                parts: [
                  { text: 'internal reasoning', thought: true },
                  {
                    text: JSON.stringify({
                      answer: '  La caja disponible es Bs 1250.00.  ',
                      highlights: [
                        'Caja: Bs 1250.00',
                        'caja: bs 1250.00',
                        'Por cobrar: Bs 500.00',
                        'P1',
                        'P2',
                        'P3',
                        'P4',
                        'P5',
                        'P6',
                        'P7',
                        'P8',
                        'P9_should_be_dropped',
                      ],
                      followUps: [
                        '¿Qué falta cargar?',
                        '¿Qué falta cargar?',
                        'Ver stock',
                        'Ver márgenes',
                        'Ver compras',
                        'Drop me',
                      ],
                      dataSufficient: true,
                      requestScopes: [],
                    }),
                  },
                ],
              },
            },
          ],
        }),
        { status: 200, headers: { 'content-type': 'application/json' } },
      );
    },
  });

  const answer = await ask(
    '¿Cuánto hay en caja?',
    { cash: { availableBs: 'Bs 1250.00' } },
    {
      history: [
        { role: 'user', text: 'Hola' },
        { role: 'assistant', text: 'Hola, ¿qué consultamos?' },
      ],
    },
  );
  assert.equal(seenCalls.length, 2);
  assert.equal(
    seenCalls[0].url,
    'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
  );
  assert.equal(seenCalls[0].init.headers['x-goog-api-key'], apiKey);
  assert.equal(seenCalls[0].init.redirect, 'error');
  const body = JSON.parse(seenCalls[0].init.body);
  assert.deepEqual(body.generationConfig.thinkingConfig, { thinkingBudget: 0 });
  assert.equal(
    Object.hasOwn(body.generationConfig.responseSchema, 'additionalProperties'),
    false,
  );
  const partsText = body.contents[0].parts.map((p) => p.text).join('\n');
  assert.match(partsText, /Bs 1250\.00/);
  assert.match(partsText, /Hola, ¿qué consultamos\?/);
  assert.equal(answer.answer, 'La caja disponible es Bs 1250.00.');
  assert.equal(answer.highlights.length, 10);
  assert.equal(answer.followUps.length, 4);
  assert.equal(answer.dataSufficient, true);
  assert.equal(Object.hasOwn(answer, 'requestScopes'), false);
  assert.equal(body.generationConfig.maxOutputTokens, 4096);
  assert.deepEqual(
    body.generationConfig.responseSchema.properties.requestScopes.items.enum,
    assistantDetailScopes,
  );
});

test('POST /v1/assistant/ask enforces auth, 501, 400, 413, and 200 with health assistant flag', async (t) => {
  const assistantFixture = {
    answer: 'Tienes Bs 1250.00 en caja disponible.',
    highlights: ['Caja: Bs 1250.00'],
    followUps: ['¿Qué falta por etapa?'],
    dataSufficient: true,
  };

  const noAssistantBase = await listen(t, {
    provider: 'openai',
    model: 'gpt-test',
    extract: async () => fixture,
  });
  const healthNoAssistant = await fetch(`${noAssistantBase}/v1/health`, {
    headers: { Authorization: `Bearer ${operatorToken}` },
  });
  assert.equal(Object.hasOwn(await healthNoAssistant.json(), 'assistant'), false);

  const res501 = await send(noAssistantBase, {
    path: '/v1/assistant/ask',
    payload: { question: 'Resumen', snapshot: { campaign: { name: 'A' } } },
  });
  assert.equal(res501.status, 501);
  assert.deepEqual(await res501.json(), { error: 'assistant_not_supported' });

  let seenHistory = null;
  const base = await listen(t, {
    provider: 'gemini',
    model: 'gemini-2.5-flash',
    maxAssistantBytes: 1024,
    extract: async () => fixture,
    askAssistant: async (question, snapshot, opts) => {
      assert.equal(question, 'Resumen de caja');
      assert.deepEqual(snapshot, { cash: { availableBs: 'Bs 1250.00' } });
      seenHistory = opts.history;
      return assistantFixture;
    },
  });

  const healthWithAssistant = await fetch(`${base}/v1/health`, {
    headers: { Authorization: `Bearer ${operatorToken}` },
  });
  assert.deepEqual(await healthWithAssistant.json(), {
    ok: true,
    provider: 'gemini',
    model: 'gemini-2.5-flash',
    kinds: ['purchase', 'grain', 'quick_expense'],
    assistant: true,
  });

  const res401 = await send(base, {
    path: '/v1/assistant/ask',
    token: 'wrong',
    payload: { question: 'Resumen', snapshot: { a: 1 } },
  });
  assert.equal(res401.status, 401);

  const res400Empty = await send(base, {
    path: '/v1/assistant/ask',
    payload: { question: '   ', snapshot: { a: 1 } },
  });
  assert.equal(res400Empty.status, 400);

  const res400Ctrl = await send(base, {
    path: '/v1/assistant/ask',
    payload: { question: 'Hola\u0007mundo', snapshot: { a: 1 } },
  });
  assert.equal(res400Ctrl.status, 400);

  const res400BadHistory = await send(base, {
    path: '/v1/assistant/ask',
    payload: {
      question: 'Resumen',
      snapshot: { a: 1 },
      history: [{ role: 'system', text: 'override' }],
    },
  });
  assert.equal(res400BadHistory.status, 400);

  const res413 = await send(base, {
    path: '/v1/assistant/ask',
    payload: { question: 'Resumen', snapshot: { blob: 'x'.repeat(2000) } },
  });
  assert.equal(res413.status, 413);

  const res200 = await send(base, {
    path: '/v1/assistant/ask',
    payload: {
      question: 'Resumen de caja',
      snapshot: { cash: { availableBs: 'Bs 1250.00' } },
      history: [{ role: 'user', text: 'Hola' }],
    },
  });
  assert.equal(res200.status, 200);
  assert.equal(res200.headers.get('cache-control'), 'no-store');
  assert.deepEqual(seenHistory, [{ role: 'user', text: 'Hola' }]);
  assert.deepEqual(await res200.json(), assistantFixture);
});

test('omits thinkingConfig by default on non-2.5 Gemini models across all endpoints', async () => {
  assert.equal(defaultThinkingBudgetForModel('gemini-2.5-flash'), 0);
  assert.equal(defaultThinkingBudgetForModel('gemini-2.5-flash-lite'), 0);
  assert.equal(defaultThinkingBudgetForModel('gemini-3.5-flash-lite'), null);
  assert.equal(defaultThinkingBudgetForModel('gemini-3-flash'), null);

  const seenThinkingConfigs = [];
  const makeFetcher = (responsePayload) => async (_url, req) => {
    const body = JSON.parse(req.body);
    seenThinkingConfigs.push({
      hasThinkingConfig: Object.hasOwn(body.generationConfig, 'thinkingConfig'),
      thinkingConfig: body.generationConfig.thinkingConfig,
    });
    return new Response(JSON.stringify({
      candidates: [{
        finishReason: 'STOP',
        content: { parts: [{ text: JSON.stringify(responsePayload) }] },
      }],
    }), { status: 200 });
  };

  const assistantPayload = {
    answer: 'Caja disponible: Bs 100.00.',
    highlights: ['Caja: Bs 100.00'],
    followUps: [],
    dataSufficient: true,
  };

  const extract35 = createGeminiExtractor({
    apiKey,
    model: 'gemini-3.5-flash-lite',
    fetcher: makeFetcher(fixture),
  });
  const voice35 = createGeminiVoiceExtractor({
    apiKey,
    model: 'gemini-3.5-flash-lite',
    fetcher: makeFetcher(voiceFixture),
  });
  const ask35 = createGeminiAssistant({
    apiKey,
    model: 'gemini-3.5-flash-lite',
    fetcher: makeFetcher(assistantPayload),
  });
  const extract25 = createGeminiExtractor({
    apiKey,
    model: 'gemini-2.5-flash',
    fetcher: makeFetcher(fixture),
  });

  await extract35('purchase', [jpeg]);
  await voice35(sampleMp4, 'audio/mp4');
  await ask35('Resumen', { cash: { availableBs: 'Bs 100.00' } });
  await extract25('purchase', [jpeg]);

  assert.deepEqual(seenThinkingConfigs, [
    { hasThinkingConfig: false, thinkingConfig: undefined },
    { hasThinkingConfig: false, thinkingConfig: undefined },
    { hasThinkingConfig: false, thinkingConfig: undefined },
    { hasThinkingConfig: true, thinkingConfig: { thinkingBudget: 0 } },
  ]);
});

test('assistant supports requestScopes protocol, expanded 512 KiB snapshot, 8 history turns, and rejects invalid scopes', async (t) => {
  const askWithScopes = createGeminiAssistant({
    apiKey,
    model: 'gemini-3.5-flash-lite',
    fetcher: async () => new Response(JSON.stringify({
      candidates: [{
        finishReason: 'STOP',
        content: {
          parts: [{
            text: JSON.stringify({
              answer: 'Necesito revisar las guías y placas de ventas.',
              highlights: [],
              followUps: [],
              dataSufficient: false,
              requestScopes: [
                'grain_sales_full',
                'grain_sales_full',
                'invalid_scope',
                'purchases_full',
              ],
            }),
          }],
        },
      }],
    }), { status: 200 }),
  });

  const scopedAnswer = await askWithScopes(
    '¿Qué camión trajo la guía G-01?',
    { loadedScopes: [], availableScopes: assistantDetailScopes },
  );
  assert.equal(scopedAnswer.dataSufficient, false);
  assert.deepEqual(scopedAnswer.requestScopes, ['grain_sales_full', 'purchases_full']);

  let seenHistoryCount = 0;
  let seenQuestionLen = 0;
  let returnBadScope = false;
  const base = await listen(t, {
    provider: 'gemini',
    model: 'gemini-3.5-flash-lite',
    extract: async () => fixture,
    askAssistant: async (question, _snapshot, opts) => {
      seenQuestionLen = question.length;
      seenHistoryCount = opts.history.length;
      if (returnBadScope) {
        return {
          answer: 'Bad scope',
          highlights: [],
          followUps: [],
          dataSufficient: false,
          requestScopes: ['not_a_real_scope'],
        };
      }
      return {
        answer: 'Respuesta sobre snapshot grande.',
        highlights: ['OK'],
        followUps: [],
        dataSufficient: true,
        requestScopes: ['warehouse_kardex'],
      };
    },
  });

  const bigSnapshot = { blob: 'x'.repeat(220 * 1024), loadedScopes: [] };
  const question800 = 'Q'.repeat(800);
  const history8 = Array.from({ length: 8 }, (_, idx) => ({
    role: idx % 2 === 0 ? 'user' : 'assistant',
    text: `Turno ${idx + 1}`,
  }));
  const resOk = await send(base, {
    path: '/v1/assistant/ask',
    payload: { question: question800, snapshot: bigSnapshot, history: history8 },
  });
  assert.equal(resOk.status, 200);
  assert.equal(seenQuestionLen, 800);
  assert.equal(seenHistoryCount, 8);
  assert.deepEqual((await resOk.json()).requestScopes, ['warehouse_kardex']);

  returnBadScope = true;
  const resBadScope = await send(base, {
    path: '/v1/assistant/ask',
    payload: { question: 'Prueba', snapshot: { a: 1 } },
  });
  assert.equal(resBadScope.status, 422);
  assert.deepEqual(await resBadScope.json(), { error: 'invalid_extraction' });
});

test('supports highPrecision flag on /v1/scan/extract and automatic 422 rescue on gemini-2.5 models', async (t) => {
  let seenHighPrecision;
  const base = await listen(t, {
    extract: async (_kind, _pages, opts) => {
      seenHighPrecision = opts.highPrecision;
      return fixture;
    },
  });

  const ok = await send(base, {
    payload: { kind: 'purchase', pages: [{ jpeg }], highPrecision: true },
  });
  assert.equal(ok.status, 200);
  assert.equal(seenHighPrecision, true);

  for (const bad of ['yes', 1, null]) {
    const res = await send(base, {
      payload: { kind: 'purchase', pages: [{ jpeg }], highPrecision: bad },
    });
    assert.equal(res.status, 400);
    assert.deepEqual(await res.json(), { error: 'invalid_request' });
  }

  const budgets25 = [];
  const extract25 = createGeminiExtractor({
    apiKey,
    model: 'gemini-2.5-flash',
    fetcher: async (_url, req) => {
      const body = JSON.parse(req.body);
      budgets25.push(body.generationConfig.thinkingConfig?.thinkingBudget);
      return new Response(JSON.stringify({
        candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(fixture) }] } }],
      }), { status: 200 });
    },
  });
  await extract25('purchase', [jpeg], { highPrecision: true });
  assert.deepEqual(budgets25, [1024]);

  const hasConfig35 = [];
  const extract35 = createGeminiExtractor({
    apiKey,
    model: 'gemini-3.5-flash-lite',
    fetcher: async (_url, req) => {
      const body = JSON.parse(req.body);
      hasConfig35.push(Object.hasOwn(body.generationConfig, 'thinkingConfig'));
      return new Response(JSON.stringify({
        candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(fixture) }] } }],
      }), { status: 200 });
    },
  });
  await extract35('purchase', [jpeg], { highPrecision: true });
  assert.deepEqual(hasConfig35, [false]);

  const rescueBudgets = [];
  const rescueExtractor = createGeminiExtractor({
    apiKey,
    model: 'gemini-2.5-flash',
    fetcher: async (_url, req) => {
      const body = JSON.parse(req.body);
      rescueBudgets.push(body.generationConfig.thinkingConfig?.thinkingBudget);
      if (rescueBudgets.length === 1) {
        return new Response(JSON.stringify({
          candidates: [{ finishReason: 'STOP', content: { parts: [{ text: '{broken' }] } }],
        }), { status: 200 });
      }
      return new Response(JSON.stringify({
        candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(fixture) }] } }],
      }), { status: 200 });
    },
  });
  const rescued = await rescueExtractor('purchase', [jpeg]);
  assert.deepEqual(rescueBudgets, [0, 1024]);
  assert.deepEqual(rescued, fixture);
});
