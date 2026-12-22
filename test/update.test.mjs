import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { Blizzard, HOUSES, lowestPrices, record, run, slotOf, summarise } from '../scripts/update.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const T0 = Date.UTC(2026, 11, 22, 14, 2, 34) / 1000;

test('lowest unit price ignores bids and divides stacks', () => {
  const p = lowestPrices([
    { item: { id: 1 }, buyout: 1000, quantity: 20 },
    { item: { id: 1 }, unit_price: 60, quantity: 5 },
    { item: { id: 2 }, bid: 5, quantity: 1 },
  ]);
  assert.deepEqual([...p], [[1, 50]]);
});

test('history is trimmed and needs three days for a median', () => {
  const h = {};
  for (let d = 0; d < 20; d++) for (const hr of [0, 6]) record(h, new Map([[1, hr ? 200 : 100]]), T0 + d * 86400 + hr * 3600);
  assert.equal(Object.keys(h[1]).length, 14);
  const s = summarise(h[1], 50);
  assert.equal(s.med, 100);
  assert.equal(s.signal, 'VALLE');
  assert.deepEqual([s.buy, s.sell], ['09-12', '15-18']);
  const short = {};
  record(short, new Map([[1, 100]]), T0);
  assert.deepEqual([summarise(short[1], 100).med, summarise(short[1], 100).buy], [0, '-']);
  assert.deepEqual(slotOf(Date.UTC(2026, 0, 2, 1) / 1000), { day: '2026-01-01', block: 7 });
});

async function fakeBlizzard(t) {
  const s = { time: T0, broken: new Set() };
  const server = http.createServer((req, res) => {
    const p = new URL(req.url, 'http://x').pathname;
    const send = (o, code = 200) => { res.writeHead(code, { 'last-modified': new Date(s.time * 1000).toUTCString() }); res.end(JSON.stringify(o)); };
    if (p === '/token') return send({ access_token: 'x' });
    if (p.endsWith('/ruleset/index')) return send({ rulesets: [{ id: 2 }, { id: 1 }] });
    if (p.endsWith('/auctions/index')) return send({ auctions: HOUSES.map(h => ({ id: h.id, name: `${h.faction} Auction House` })) });
    if (p.includes('/item/')) return p.endsWith('/777') ? send({ name: 'Say "Hi" | \\' }) : send({}, 404);
    const m = p.match(/ruleset\/1\/auctions\/(\d+)(\/commodities)?$/);
    if (!m) return send({}, 404);
    if (s.broken.has(Number(m[1]))) return send({}, 500);
    send({ auctions: m[2] ? [{ item: { id: 13463 }, unit_price: Number(m[1]) * 10, quantity: 5 }] : [{ item: { id: 777 }, buyout: 500, quantity: 1 }] });
  });
  await new Promise(r => server.listen(0, '127.0.0.1', r));
  t.after(() => server.close());
  const url = `http://127.0.0.1:${server.address().port}`;
  s.api = () => new Blizzard({ id: 'a', secret: 'b', api: url, oauth: `${url}/token`, retryMs: 1 });
  return s;
}

test('full run: publish, skip, partial failure, total failure, and the addon reads the result', async t => {
  const s = await fakeBlizzard(t);
  const out = process.env.KEEP_OUT || fs.mkdtempSync(path.join(os.tmpdir(), 'wowah-'));
  const go = () => run({ out, api: s.api(), log: () => {} });
  const read = id => fs.readFileSync(path.join(out, 'addon', `MarketData_${id}.lua`), 'utf8');

  assert.equal((await go()).changed, true);
  assert.match(read(113), /\[13463\] = "Dreamfoil\|1130\|0\|/);
  assert.match(read(113), new RegExp(`_updated = ${T0},`));
  assert.equal((await go()).changed, false, 'same snapshot must not republish');

  s.time += 3600;
  s.broken.add(110);
  const r = await go();
  assert.deepEqual([r.changed, r.failed], [true, [110]]);
  assert.match(read(110), new RegExp(`_updated = ${T0},`), 'a failed house keeps its old, honest timestamp');
  assert.match(read(113), new RegExp(`_updated = ${T0 + 3600},`));

  HOUSES.forEach(h => s.broken.add(h.id));
  await assert.rejects(go(), /Every auction house failed/);

  execFileSync('lua5.1', [path.join(here, 'addon.lua'), path.join(out, 'addon'), String(T0)], { stdio: 'inherit' });
});

test('a damaged history file stops the run', async t => {
  const s = await fakeBlizzard(t);
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'wowah-'));
  fs.writeFileSync(path.join(out, 'state.json.gz'), 'garbage');
  await assert.rejects(run({ out, api: s.api(), log: () => {} }));
});
