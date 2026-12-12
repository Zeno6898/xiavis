// SPDX-License-Identifier: AGPL-3.0-only
// Run with Node 22.15+ from the relay folder: node --test test/xiavis-offline.mjs
// Only test transport and lifecycle behavior. Real Workers integration tests live in relay.test.js.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { createHash, randomBytes } from 'node:crypto';

globalThis.fetch = () => { throw new Error('No network in the local relay checks'); };
globalThis.WebSocketRequestResponsePair = class {};
registerHooks({
  resolve(name, context, next) {
    if (name !== 'cloudflare:workers') return next(name, context);
    return { shortCircuit: true, url: name };
  },
  load(url, context, next) {
    if (url !== 'cloudflare:workers') return next(url, context);
    return { shortCircuit: true, format: 'module',
      source: 'export class DurableObject { constructor(ctx, env) { this.ctx = ctx; this.env = env; } }' };
  },
});

async function connected(api, options = {}) {
  const label = api.base32(randomBytes(32));
  const connector = randomBytes(32).toString('base64url');
  const hash = createHash('sha256').update(connector).digest('hex');
  const endpoint = 'https://relay.invalid/v1/' + label + '/' + connector + '/mcp';
  const env = {
    TOKEN_SECRET: randomBytes(32).toString('hex'),
    BUDGET: { idFromName: String, get: () => ({ take: options.take ?? (async () => 25) }) },
    REQ_TIMEOUT_MS: 500,
  };
  const token = await api.seal(env, { k: 'access', l: label, s: hash, aud: endpoint, exp: Date.now() / 1000 + 90 });
  // Simulate the persisted post-handshake attachment returned on hibernation wake-up.
  let persisted = { label, ready: true, access: [hash], at: Date.now() };
  const forwarded = [], hops = [];
  const ws = {
    readyState: WebSocket.OPEN,
    reads: 0,
    serializeAttachment(value) { persisted = structuredClone(value); },
    deserializeAttachment() { this.reads++; return structuredClone(persisted); },
    send(text) {
      const frame = JSON.parse(text);
      forwarded.push(frame);
      if (frame.t === 'req' && !options.wait) {
        void relay.webSocketMessage(ws, JSON.stringify({ t: 'res', id: frame.id, body: 'ok', status: 200 }));
      }
    },
  };
  const ctx = { setWebSocketAutoResponse() {}, getWebSockets: () => [ws] };
  let relay = new api.DeviceRelay(ctx, env);
  env.DEVICE = { idFromName: String, get: () => ({
    fetch(request) {
      hops.push(request.headers.get('x-poki-meta'));
      return relay.fetch(request);
    },
  }) };
  return {
    forwarded, hops, ws, hash,
    wake() { relay = new api.DeviceRelay(ctx, env); },
    revoke() { return relay.webSocketMessage(ws, JSON.stringify({ t: 'access', access: [] })); },
    legacy(body) {
      return relay.fetch(new Request('https://do/mcp', { method: 'POST',
        body: JSON.stringify({ method: 'POST', headers: {}, body, secretHash: hash }) }));
    },
    call(body, session = 'sample', signal) {
      return api.default.fetch(new Request(endpoint, {
        method: 'POST', body, signal,
        headers: { authorization: 'Bearer ' + token, cookie: 'test=1', 'content-type': 'application/json',
          'mcp-session-id': session, 'x-poki-meta': 'ignored' },
      }), env);
    },
  };
}

for (const file of ['../src/index.js', '../worker.js']) {
  const api = await import(file);
  test(file + ' forwards unchanged Unicode bodies and allowed headers over both internal formats', async () => {
    const c = await connected(api);
    const body = JSON.stringify({ id: 1, sample: '日期和地点 • tổng hợp\n'.repeat(1200) });
    const abort = new AbortController();
    assert.equal((await c.call(body, 'sample', abort.signal)).status, 200);
    abort.abort();
    assert.equal(c.forwarded.length, 1);
    assert.equal(c.forwarded[0].body, body);
    assert.equal(c.forwarded[0].s, c.hash);
    assert.deepEqual(c.forwarded[0].headers, { 'content-type': 'application/json', 'mcp-session-id': 'sample' });
    assert.equal(Object.hasOwn(JSON.parse(c.hops[0]), 'body'), false);
    assert.equal((await c.call(body, 's'.repeat(9000))).status, 200);
    assert.equal(c.hops[1], null);
    assert.equal((await c.legacy(body)).status, 200);
    assert.deepEqual(c.forwarded.map(f => f.body), [body, body, body]);
    assert.equal(c.ws.reads, 1);
  });

  test(file + ' revocation survives both attachment cache hits and hibernation', async () => {
    const c = await connected(api);
    assert.equal((await c.call('{}')).status, 200);
    await c.revoke();
    assert.equal((await c.call('{}')).status, 404);
    assert.equal(c.ws.reads, 1);
    c.wake();
    assert.equal((await c.call('{}')).status, 404);
    assert.equal(c.ws.reads, 2);
    assert.equal(c.forwarded.filter(f => f.t === 'req').length, 1);
  });

  test(file + ' rechecks access and cancellation across budget waits', async () => {
    const c = await connected(api, { take: async () => { await c.revoke(); return 25; } });
    assert.equal((await c.call('{}')).status, 404);
    assert.equal(c.forwarded.some(f => f.t === 'req'), false);
    const abort = new AbortController();
    const d = await connected(api, { take: async () => { abort.abort(); return 25; } });
    assert.equal((await d.call('{}', 'session', abort.signal)).status, 499);
    assert.equal(d.forwarded.length, 0);
  });

  test(file + ' keeps daily counters across object recreation', async () => {
    let saved, reads = 0;
    const ctx = { storage: {
      async get() { reads++; return structuredClone(saved); },
      async put(key, value) { assert.equal(key, 'today'); saved = structuredClone(value); },
    } };
    const counter = new api.Budget(ctx, {});
    assert.equal(await counter.take('a', 3, 4, 5), 3);
    assert.equal(await counter.take('a', 3, 4, 5), 1);
    assert.equal(reads, 1);
    const restored = new api.Budget(ctx, {});
    assert.equal(await restored.take('b', 3, 4, 5), 1);
    assert.equal(await restored.take('b', 3, 4, 5), 0);
  });
}
