// Pantry: a throwaway shopping-list demo app for the Telltale bundle-vs-video eval (TEL-26).
// No dependencies, no network beyond localhost. Start: node evals/pantry/server.js
// It carries one planted bug on purpose: an item name containing an emoji is rejected
// with a 422 (E_422), and the server writes the 422 to a JSON-lines log with a request id
// and a wall-clock timestamp, so a Telltale ledger can be joined against it.
'use strict';
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

const PORT = Number(process.env.PORT || 4173);
const LOG = process.env.PANTRY_LOG || path.join(__dirname, 'pantry.log.jsonl');
const LATENCY_MS = Number(process.env.PANTRY_LATENCY_MS ?? 300); // so the optimistic item is visible before it vanishes
const PUBLIC = path.join(__dirname, 'public');

const AISLES = {
  Produce: ['apple', 'banana', 'spinach', 'tomato', 'onion', 'lemon', 'carrot', 'potato', 'avocado', 'lettuce'],
  Dairy: ['milk', 'cheese', 'yogurt', 'butter', 'egg', 'cream'],
  Bakery: ['bread', 'bagel', 'bun', 'tortilla', 'croissant'],
  Meat: ['chicken', 'beef', 'bacon', 'sausage', 'salmon', 'fish'],
  Pantry: ['rice', 'pasta', 'flour', 'sugar', 'coffee', 'tea', 'beans', 'oil', 'salt'],
};
const TEMPLATES = {
  Weekly: ['apples', 'bananas', 'bread', 'cheese', 'chicken', 'coffee', 'milk', 'pasta', 'spinach', 'yogurt'],
};

function aisleFor(name) {
  const n = name.toLowerCase();
  for (const [aisle, words] of Object.entries(AISLES)) if (words.some((w) => n.includes(w))) return aisle;
  return 'Other';
}

let nextId = 1;
const lists = [{ id: 'l1', name: 'My list', items: [] }];
const findList = (id) => lists.find((l) => l.id === id);
const makeItem = (name) => ({ id: `i${nextId++}`, name, aisle: aisleFor(name) });

// A name with an emoji (extended pictographic) is what the planted bug rejects.
const EMOJI = /\p{Extended_Pictographic}/u;

function logLine(obj) {
  const now = Date.now();
  const rec = { ts: new Date(now).toISOString(), t_epoch_ms: now, ...obj };
  fs.appendFileSync(LOG, JSON.stringify(rec) + '\n');
}

function send(res, status, body, type = 'application/json') {
  res.writeHead(status, { 'content-type': type, 'cache-control': 'no-store' });
  res.end(type === 'application/json' ? JSON.stringify(body) : body);
}

function readBody(req) {
  return new Promise((resolve) => {
    let data = '';
    req.on('data', (c) => (data += c));
    req.on('end', () => { try { resolve(JSON.parse(data || '{}')); } catch { resolve({}); } });
  });
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://localhost');
  const p = url.pathname;
  const requestId = 'req_' + crypto.randomBytes(4).toString('hex');
  try {
    if (req.method === 'GET' && (p === '/' || p === '/index.html')) {
      return send(res, 200, fs.readFileSync(path.join(PUBLIC, 'index.html')), 'text/html; charset=utf-8');
    }
    if (req.method === 'GET' && p === '/api/lists') return send(res, 200, { lists, templates: Object.keys(TEMPLATES), aisles: [...Object.keys(AISLES), 'Other'] });

    if (req.method === 'POST' && p === '/api/lists') {
      const { name, template } = await readBody(req);
      const list = { id: `l${nextId++}`, name: String(name || 'New list').slice(0, 60), items: [] };
      if (template && TEMPLATES[template]) list.items = TEMPLATES[template].map(makeItem);
      lists.push(list);
      logLine({ request_id: requestId, method: 'POST', path: p, status: 201, list: list.id });
      return send(res, 201, list);
    }

    let m = p.match(/^\/api\/lists\/([^/]+)\/items$/);
    if (m && req.method === 'POST') {
      const list = findList(m[1]);
      const { name } = await readBody(req);
      await sleep(LATENCY_MS);
      if (!list) return send(res, 404, { error: 'no such list', request_id: requestId });
      const clean = String(name || '').trim();
      if (!clean) return send(res, 400, { error: 'name required', request_id: requestId });
      if (EMOJI.test(clean)) { // the planted bug
        logLine({ request_id: requestId, method: 'POST', path: p, status: 422, error: 'E_422', list: list.id });
        return send(res, 422, { error: 'E_422', request_id: requestId });
      }
      const item = makeItem(clean);
      list.items.push(item);
      logLine({ request_id: requestId, method: 'POST', path: p, status: 201, item: item.id });
      return send(res, 201, item);
    }

    m = p.match(/^\/api\/lists\/([^/]+)\/order$/);
    if (m && req.method === 'PUT') {
      const list = findList(m[1]);
      const { ids } = await readBody(req);
      if (!list || !Array.isArray(ids)) return send(res, 400, { error: 'bad order', request_id: requestId });
      const byId = new Map(list.items.map((i) => [i.id, i]));
      list.items = ids.map((id) => byId.get(id)).filter(Boolean);
      logLine({ request_id: requestId, method: 'PUT', path: p, status: 200 });
      return send(res, 200, list);
    }

    m = p.match(/^\/api\/lists\/([^/]+)\/share$/);
    if (m && req.method === 'POST') {
      logLine({ request_id: requestId, method: 'POST', path: p, status: 200, list: m[1] });
      return send(res, 200, { url: `http://localhost:${PORT}/#/shared/${m[1]}` });
    }
    send(res, 404, { error: 'not found', request_id: requestId });
  } catch (e) {
    logLine({ request_id: requestId, method: req.method, path: p, status: 500, error: String(e) });
    send(res, 500, { error: 'server error', request_id: requestId });
  }
});

if (require.main === module) {
  server.listen(PORT, '127.0.0.1', () => {
    console.log(`Pantry running at http://localhost:${PORT}`);
    console.log(`Server log (JSON lines): ${LOG}`);
  });
}
module.exports = { server, aisleFor, EMOJI };
