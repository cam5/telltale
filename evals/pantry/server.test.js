'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'pantry-')), 'log.jsonl');
process.env.PANTRY_LOG = log;
process.env.PANTRY_LATENCY_MS = '0';
const { server, aisleFor } = require('./server.js');

let base;
test.before(async () => { await new Promise((r) => server.listen(0, '127.0.0.1', r)); base = `http://127.0.0.1:${server.address().port}`; });
test.after(() => server.close());
const post = (p, b) => fetch(base + p, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(b) });
const logged = () => fs.readFileSync(log, 'utf8').trim().split('\n').map((l) => JSON.parse(l));

test('plain and emoji-free names save', async () => {
  const r = await post('/api/lists/l1/items', { name: 'oat milk' });
  assert.equal(r.status, 201);
  assert.equal((await r.json()).aisle, 'Dairy');
});

test('emoji name is rejected with 422 and logged with request id and timestamp', async () => {
  const before = Date.now();
  const r = await post('/api/lists/l1/items', { name: 'oat milk 🥛' });
  const body = await r.json();
  assert.equal(r.status, 422);
  assert.equal(body.error, 'E_422');
  const line = logged().find((l) => l.status === 422);
  assert.equal(line.request_id, body.request_id);
  assert.ok(line.t_epoch_ms >= before && line.t_epoch_ms <= Date.now());
  assert.equal(new Date(line.t_epoch_ms).toISOString(), line.ts);
  const items = (await (await fetch(base + '/api/lists')).json()).lists[0].items;
  assert.ok(!items.some((i) => i.name.includes('🥛')));
});

test('a long name without an emoji is fine (length is not the trigger)', async () => {
  const r = await post('/api/lists/l1/items', { name: 'x'.repeat(200) });
  assert.equal(r.status, 201);
});

test('Weekly template, order and share', async () => {
  const l = await (await post('/api/lists', { name: 'Weekly list', template: 'Weekly' })).json();
  assert.ok(l.items.some((i) => i.name === 'bread'));
  const ids = l.items.map((i) => i.id);
  const bread = l.items.find((i) => i.name === 'bread').id;
  const reordered = [bread, ...ids.filter((i) => i !== bread)];
  const o = await (await fetch(`${base}/api/lists/${l.id}/order`, { method: 'PUT', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ ids: reordered }) })).json();
  assert.equal(o.items[0].name, 'bread');
  const s = await post(`/api/lists/${l.id}/share`, {});
  assert.match((await s.json()).url, /shared/);
});

test('aisles', () => { assert.equal(aisleFor('bananas'), 'Produce'); assert.equal(aisleFor('zzz'), 'Other'); });
