// Downloads the EU WoW Forever auction houses from Blizzard and writes the addon plus its price files.
// Usage: BNET_CLIENT_ID=.. BNET_CLIENT_SECRET=.. node scripts/update.mjs --out <dir>
// <dir> is a checkout of the "data" branch: it holds the previous state and receives the new files.
// Prints "changed" or "unchanged" on the last line.

import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

const ROOT = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const ADDON = path.join(ROOT, 'addon', 'WowAhCompanionEU');
const DYNAMIC = 'dynamic-forever-eu';
const STATIC = ['static-forever-eu', 'static-classic1x-eu'];
const KEEP_DAYS = 14;
const MIN_DAYS = 3; // below this the addon shows "low history" instead of a median
const NAMES_PER_RUN = 1500;
const BLOCKS = ['00-03', '03-06', '06-09', '09-12', '12-15', '15-18', '18-21', '21-24'];

export const HOUSES = [
  { id: 110, faction: 'Alliance', label: 'EU PvP Alliance' },
  { id: 113, faction: 'Horde', label: 'EU PvP Horde' },
  { id: 111, faction: 'Alliance', label: 'EU Normal Alliance' },
  { id: 114, faction: 'Horde', label: 'EU Normal Horde' },
];

const sleep = ms => new Promise(r => setTimeout(r, ms));
const sha256 = buf => crypto.createHash('sha256').update(buf).digest('hex');

export function median(values) {
  const v = values.filter(x => x > 0).sort((a, b) => a - b);
  return v.length ? v[Math.floor((v.length - 1) / 2)] : 0;
}

// ---------- Blizzard API ----------

export class Blizzard {
  constructor({ id, secret, api = 'https://eu.api.blizzard.com', oauth = 'https://oauth.battle.net/token', retryMs = 3000 }) {
    Object.assign(this, { id, secret, api, oauth, retryMs, token: null });
  }

  async auth() {
    const res = await fetch(this.oauth, {
      method: 'POST',
      headers: {
        Authorization: 'Basic ' + Buffer.from(`${this.id}:${this.secret}`).toString('base64'),
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: 'grant_type=client_credentials',
      signal: AbortSignal.timeout(30000),
    });
    if (!res.ok) throw new Error(`Battle.net login failed (HTTP ${res.status}). Check the BNET_CLIENT_ID and BNET_CLIENT_SECRET secrets.`);
    this.token = (await res.json()).access_token;
  }

  // Returns { status, modified, json } and only downloads the body when `want(modified)` says so.
  async get(pathname, namespace, want = () => true) {
    let problem = '';
    for (let attempt = 0; attempt < 4; attempt++) {
      if (attempt) await sleep(this.retryMs * attempt);
      try {
        if (!this.token) await this.auth();
        const res = await fetch(`${this.api}${pathname}?namespace=${namespace}&locale=en_GB`, {
          headers: { Authorization: `Bearer ${this.token}` },
          signal: AbortSignal.timeout(120000),
        });
        const modified = Math.floor(Date.parse(res.headers.get('last-modified') || '') / 1000) || 0;
        if (res.status === 200) {
          if (want(modified)) return { status: 200, modified, json: await res.json() };
          await res.body?.cancel();
          return { status: 200, modified, json: null };
        }
        await res.body?.cancel();
        problem = `HTTP ${res.status}`;
        if (res.status === 401) this.token = null;
        else if (res.status !== 429 && res.status < 500) return { status: res.status, modified, json: null };
      } catch (err) {
        if (/login failed/.test(err.message)) throw err;
        problem = err.message;
      }
    }
    throw new Error(`${pathname}: ${problem}`);
  }
}

// ---------- Prices and history ----------

// Lowest buyout per unit for each item. Bid-only auctions have no buyout and are skipped.
export function lowestPrices(auctions) {
  const out = new Map();
  for (const a of auctions) {
    const item = Number(a?.item?.id);
    if (!Number.isSafeInteger(item) || item <= 0 || a.item.pet_species_id) continue;
    const unit = a.unit_price > 0 ? a.unit_price : a.buyout > 0 ? Math.floor(a.buyout / Math.max(1, a.quantity || 1)) : 0;
    if (unit > 0 && !(out.get(item) <= unit)) out.set(item, unit);
  }
  return out;
}

// Day and 3-hour block in UTC-3, because the addon converts from UTC-3 to local time.
export function slotOf(t) {
  const d = new Date((t - 3 * 3600) * 1000);
  return { day: d.toISOString().slice(0, 10), block: Math.floor(d.getUTCHours() / 3) };
}

// history = { item: { day: [8 lowest prices, one per 3-hour block] } }
export function record(history, prices, t) {
  const { day, block } = slotOf(t);
  const cutoff = slotOf(t - (KEEP_DAYS - 1) * 86400).day;
  for (const [item, price] of prices) {
    const blocks = ((history[item] ??= {})[day] ??= Array(8).fill(0));
    blocks[block] = blocks[block] ? Math.min(blocks[block], price) : price;
  }
  for (const [item, days] of Object.entries(history)) {
    for (const d of Object.keys(days)) if (d < cutoff) delete days[d];
    if (!Object.keys(days).length) delete history[item];
  }
}

export function summarise(days, price) {
  const sorted = Object.keys(days || {}).sort();
  // A day's price is the median of its blocks, so one mispriced listing does not distort it.
  const prices = sorted.map(d => median(days[d]));
  const week = sorted.slice(-7);
  const enough = sorted.length >= MIN_DAYS;
  const med = enough ? median(prices.slice(-7)) : 0;
  const blocks = BLOCKS.map((_, i) => median(week.map(d => days[d][i])));
  let signal = 'ESTABLE';
  if (med > 0) {
    if (price >= med * 6) signal = 'RESET_FALSO';
    else if (price <= med * 0.85) signal = 'VALLE';
    else if (price >= med * 1.15) signal = 'PICO';
  }
  let buy = '-';
  let sell = '-';
  const seen = blocks.filter(v => v > 0);
  if (enough && Math.max(...seen) > Math.min(...seen)) {
    buy = BLOCKS[blocks.indexOf(Math.min(...seen))];
    sell = BLOCKS[blocks.indexOf(Math.max(...seen))];
  }
  return { med, signal, buy, sell, prices, blocks };
}

export function renderLua(house, prices, history, names, updated) {
  const lines = [
    `-- Auto-generated prices for ${house.label} (House ${house.id})`,
    '-- Source: Auction data from the Blizzard Entertainment Game Data API',
    'WowAhMarketDataByHouse = WowAhMarketDataByHouse or {}',
    `WowAhMarketDataByHouse[${house.id}] = {`,
    `  _updated = ${updated},`,
    `  _market = "forever-eu-${house.faction.toLowerCase()}-${house.id}",`,
  ];
  for (const [item, price] of [...prices].sort((a, b) => a[0] - b[0])) {
    const s = summarise(history[item], price);
    const name = (names[item] || `Item #${item}`).replace(/[|\r\n]/g, ' ').replace(/[\\"]/g, '\\$&');
    lines.push(`  [${item}] = "${name}|${price}|${s.med}|${s.signal}|${s.buy}|${s.sell}|${s.prices.join(',')}|${s.blocks.join(',')}",`);
  }
  return lines.join('\n') + '\n}\n';
}

// ---------- Item names ----------

async function fetchNames(api, names, wanted, log) {
  const queue = wanted.filter(id => names[id] === undefined).slice(0, NAMES_PER_RUN);
  if (!queue.length) return;
  let found = 0;
  let failures = 0;
  const total = queue.length;
  await Promise.all(Array.from({ length: 15 }, async () => {
    while (queue.length && failures < 5) {
      const id = queue.pop();
      try {
        let name = '';
        for (const ns of STATIC) {
          const { json } = await api.get(`/data/wow/item/${id}`, ns);
          name = typeof json?.name === 'string' ? json.name : json?.name?.en_GB || '';
          if (name) break;
        }
        names[id] = name; // '' = Blizzard has no name, do not ask again
        if (name) found++;
      } catch {
        failures++;
      }
    }
  }));
  log(`Item names: ${found} of ${total} looked up`);
}

// ---------- Main ----------

export async function run({ out, api, now = Math.floor(Date.now() / 1000), log = console.log }) {
  const dest = path.join(out, 'addon');
  fs.mkdirSync(dest, { recursive: true });
  const statePath = path.join(out, 'state.json.gz');
  const manifestPath = path.join(out, 'manifest.json');
  // A damaged state file must stop the run: starting over would erase the price history.
  const state = fs.existsSync(statePath)
    ? JSON.parse(zlib.gunzipSync(fs.readFileSync(statePath)))
    : { houses: {}, names: {} };
  const oldManifest = fs.existsSync(manifestPath) ? JSON.parse(fs.readFileSync(manifestPath, 'utf8')) : { files: {} };
  const seed = JSON.parse(fs.readFileSync(path.join(ROOT, 'scripts', 'names.json'), 'utf8'));
  const names = { ...seed, ...state.names };

  const rulesets = (await api.get('/data/wow/ruleset/index', DYNAMIC)).json?.rulesets || [];
  if (!rulesets.length) throw new Error('Blizzard returned no WoW Forever rulesets; the API may have changed.');
  const ruleset = Math.min(...rulesets.map(r => r.id)); // the house id decides the data, not the ruleset
  const index = (await api.get(`/data/wow/ruleset/${ruleset}/auctions/index`, DYNAMIC)).json?.auctions || [];

  const fresh = [];
  const failed = [];
  for (const house of HOUSES) {
    const label = `${house.label} (${house.id})`;
    try {
      const listed = index.find(a => a.id === house.id);
      const listedName = typeof listed?.name === 'string' ? listed.name : Object.values(listed?.name || {}).join(' ');
      if (!listed) throw new Error('not in the auction house index');
      if (listedName && !listedName.includes(house.faction)) throw new Error(`index calls it "${listedName}"`);
      const prev = state.houses[house.id] || { history: {} };
      const base = `/data/wow/ruleset/${ruleset}/auctions/${house.id}`;
      const same = key => m => !(m && m === prev[key]);
      let items = await api.get(base, DYNAMIC, same('itemsModified'));
      if (items.status !== 200) throw new Error(`HTTP ${items.status}`);
      let goods = await api.get(`${base}/commodities`, DYNAMIC, same('goodsModified'));
      if (goods.status !== 200 && goods.status !== 404) throw new Error(`commodities HTTP ${goods.status}`);
      if (!items.json && !goods.json) {
        log(`${label}: no new snapshot since ${new Date(prev.updated * 1000).toISOString()}`);
        continue;
      }
      // One half changed: fetch the other half too, since prices are written together.
      if (!items.json) items = await api.get(base, DYNAMIC);
      if (!goods.json && goods.status === 200) goods = await api.get(`${base}/commodities`, DYNAMIC);
      const prices = lowestPrices([...(items.json?.auctions || []), ...(goods.json?.auctions || [])]);
      if (!prices.size) throw new Error('empty response');
      // Label data with its oldest part, so its age is never understated.
      const stamps = [items.modified, goods.modified].filter(Boolean);
      const updated = stamps.length ? Math.min(...stamps) : now;
      record(prev.history, prices, updated);
      state.houses[house.id] = { itemsModified: items.modified, goodsModified: goods.modified, updated, history: prev.history };
      fresh.push({ house, prices, updated });
      log(`${label}: ${prices.size} items, snapshot ${new Date(updated * 1000).toISOString()}`);
    } catch (err) {
      // The previous file stays in place and keeps its own, older timestamp.
      failed.push(house.id);
      log(`${label}: FAILED, keeping previous prices (${err.message})`);
    }
  }
  if (failed.length === HOUSES.length) throw new Error('Every auction house failed.');

  if (fresh.length) {
    await fetchNames(api, names, [...new Set(fresh.flatMap(f => [...f.prices.keys()]))], log);
    state.names = names;
    for (const f of fresh) {
      fs.writeFileSync(path.join(dest, `MarketData_${f.house.id}.lua`), renderLua(f.house, f.prices, state.houses[f.house.id].history, names, f.updated));
    }
    fs.writeFileSync(statePath, zlib.gzipSync(JSON.stringify(state)));
  }
  for (const f of fs.readdirSync(ADDON)) {
    if (!f.startsWith('MarketData_')) fs.copyFileSync(path.join(ADDON, f), path.join(dest, f));
  }

  const files = {};
  for (const f of fs.readdirSync(dest).sort()) files[f] = sha256(fs.readFileSync(path.join(dest, f)));
  const changed = JSON.stringify(files) !== JSON.stringify(oldManifest.files);
  if (changed) {
    const houses = Object.fromEntries(Object.entries(state.houses).map(([id, h]) => [id, new Date(h.updated * 1000).toISOString()]));
    fs.writeFileSync(manifestPath, JSON.stringify({ houses, files }, null, 1) + '\n');
  }
  log(changed ? 'changed' : 'unchanged');
  return { changed, failed };
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const i = process.argv.indexOf('--out');
  const { BNET_CLIENT_ID: id, BNET_CLIENT_SECRET: secret } = process.env;
  try {
    if (i < 0) throw new Error('Usage: node scripts/update.mjs --out <dir>');
    if (!id || !secret) throw new Error('BNET_CLIENT_ID and BNET_CLIENT_SECRET are not set.');
    await run({ out: path.resolve(process.argv[i + 1]), api: new Blizzard({ id: id.trim(), secret: secret.trim() }) });
  } catch (err) {
    console.error(`ERROR: ${err.message}`);
    process.exitCode = 1;
  }
}
