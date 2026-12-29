// Saves of examples/cove/saves.roc in headless Chromium with WebGPU, in the IndexedDB of the page:
//   node web.mjs <checkout> <dist of saves.roc>
// Checks: a save in a jump and on the raft loads with the same bits of the player, the raft and
// the things, also after a reload of the page, and the lamps hang as before. A damaged file is
// refused and the game goes on. A save is written over several turns. Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';

const [boink, dist] = process.argv.slice(2).map((p) => path.resolve(p));
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
// Gives headless Chromium a canvas that presents. Without it the GPU device is lost.
const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};

const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.css': 'text/css', '.json': 'application/json' };
const server = http.createServer((req, res) => {
  const { pathname } = new URL(req.url, 'http://x');
  const file = path.posix.normalize(pathname.endsWith('/') ? `${pathname}index.html` : pathname);
  try {
    const body = readFileSync(path.join(dist, file));
    res.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-store' }).end(body);
  } catch {
    res.writeHead(404).end();
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const url = `http://127.0.0.1:${server.address().port}/`;

// The time and, on a check host, the allocations of each turn of the loop, and the texts of the note.
function probe() {
  // `notes`: every text that `#note` had.
  const p = (window.probe = { ms: [], allocs: [], notes: [] });
  new MutationObserver(() => {
    const note = document.getElementById('note')?.textContent;
    if (note && note !== p.notes.at(-1)) p.notes.push(note);
  }).observe(document, { subtree: true, childList: true, characterData: true });
  const wrap = (r) => {
    const x = (r.instance ?? r).exports;
    if (!x.frame) return r;
    const frame = (v) => {
      const from = performance.now();
      const out = x.frame(v);
      if (v > 1) p.ms.push(performance.now() - from);
      if (v > 1 && x.stat_allocs) p.allocs.push(x.stat_allocs());
      return out;
    };
    const instance = { exports: { ...x, frame } };
    return r.instance ? { module: r.module, instance } : instance;
  };
  const real = WebAssembly.instantiate;
  WebAssembly.instantiate = async (m, i) => wrap(await real(m, i));
  const streaming = WebAssembly.instantiateStreaming;
  WebAssembly.instantiateStreaming = async (m, i) => wrap(await streaming(m, i));
}

const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
const page = await browser.newPage({ viewport: { width: 640, height: 600 } });
// A machine under load takes longer than the default 30 s to load the page.
page.setDefaultTimeout(600000);
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && errors.push(`${m.text()} ${m.location().url}`));
await page.addInitScript(present);
await page.addInitScript(probe);

const textIn = (id) => page.evaluate((i) => document.getElementById(i)?.textContent ?? '', id);
const until = async (probe, ms = 120000) => {
  for (const end = Date.now() + ms; Date.now() < end; await page.waitForTimeout(50)) if (await probe()) return true;
  return false;
};
const turns = () => page.evaluate(() => window.probe.ms.length);
const wait = async (n) => {
  const to = (await turns()) + n;
  return until(async () => (await turns()) >= to);
};
const open = async () => {
  await page.goto(url);
  if (!(await until(async () => (await textIn('status')) === 'ready', 600000))) throw new Error(`cove does not load: ${await textIn('status')}`);
  // The first turns bring the level in.
  await wait(60);
  await page.focus('canvas');
};

// The line of a world (CoveSave.line) as numbers.
const floats = (bits) => bits.split(',').map((b) => new Float32Array(new Uint32Array([Number(b)]).buffer)[0]);
const parse = (line) => {
  const body = (name) => {
    const [, bits, rest] = line.match(new RegExp(`${name} ([0-9,]+) ?(\\w*)`));
    const [x, y, z, vx, vy, vz] = floats(bits);
    return { x, y, z, vx, vy, vz, rest };
  };
  return { player: body('player'), raft: body('raft'), hung: (line.match(/hung/g) ?? []).length };
};

// Press a button and give the first new note that matches `want`. The same note may come twice in
// a row, so the list is emptied first.
const press = async (button, want) => {
  await page.evaluate(() => (window.probe.notes = []));
  await page.click(button);
  const note = () => page.evaluate((w) => window.probe.notes.find((n) => new RegExp(w).test(n)) ?? '', want.source);
  if (!(await until(async () => (await note()) !== ''))) throw new Error(`${button}: "${await textIn('note')}"`);
  const out = await note();
  await page.focus('canvas');
  return out;
};
// Press `save` and give the line of the saved world.
const save = async () => {
  await press('#save', /^saved \d/);
  return textIn('saved');
};
// Press `load` and give the note.
const load = () => press('#load', /^(loaded |not a save|the save is damaged)/);
const hold = async (keys, ms) => {
  for (const k of keys) await page.keyboard.down(k);
  await page.waitForTimeout(ms);
  for (const k of keys) await page.keyboard.up(k);
};

// A save, then `play`, then a load: the note holds the line of the loaded world.
const round = async (name, line) => {
  await hold(['KeyS'], 700);
  await wait(60);
  const note = await load();
  check(note === `loaded ${line}`, `${name}: the load has the bits of the save${note === `loaded ${line}` ? '' : ` ("${note}" for "${line}")`}`);
  const next = await save();
  const after = parse(next);
  check(after.hung === parse(line).hung, `${name}: ${after.hung} lamps hang after the load and a step`);
  return next;
};

await open();

// A turn of `CoveSave.turn` with no save makes the allocations of a turn of `Kit.loop`: the model box
// and, on a check host, the list of its reports.
await page.evaluate(() => (window.probe.allocs = []));
await wait(120);
const allocs = await page.evaluate(() => window.probe.allocs);
if (allocs.length === 0) console.log('allocations of a turn: not counted, this is not a check host');
else check(Math.max(...allocs) <= 2, `a turn with no save makes at most 2 allocations (${JSON.stringify(Object.entries(Object.groupBy(allocs, (n) => n)).map(([n, l]) => [+n, l.length]))})`);

// In a jump with a run.
let jumped = '';
for (let i = 0; i < 6 && !jumped; i++) {
  await page.keyboard.down('KeyW');
  await page.keyboard.down('Space');
  await wait(4);
  const line = await save();
  await page.keyboard.up('Space');
  await page.keyboard.up('KeyW');
  if (parse(line).player.rest === 'air') jumped = line;
  else await wait(60);
}
check(jumped !== '', 'a save was made in a jump');
if (jumped) {
  const { player } = parse(jumped);
  // The engine keeps the speed of a fall in the state of its world, not in `Body.v`.
  check(player.y > 1.1, `the player of that save is above the ground, at ${player.y.toFixed(2)}`);
  check(parse(jumped).hung === 3, `three lamps hang (${parse(jumped).hung})`);
  const stored = await round('jump', jumped);
  // `open` loads the page again, so the game starts as after a reload.
  await open();
  const note = await load();
  check(note === `loaded ${stored}`, `after a reload of the page, the load has the bits of the last save${note === `loaded ${stored}` ? '' : ` ("${note}" for "${stored}")`}`);
}

// A damaged file. `change` gets the bytes of the save and gives those to store.
const store = (change) =>
  page.evaluate(async (change) => {
    const done = (r) => new Promise((ok, fail) => ((r.onsuccess = () => ok(r.result)), (r.onerror = () => fail(r.error))));
    const { name } = (await indexedDB.databases()).find((d) => d.name.startsWith('boink.saves'));
    const db = await done(indexedDB.open(name));
    const old = await done(db.transaction('values').objectStore('values').get('cove'));
    const bytes = new Uint8Array(old.buffer ?? old, old.byteOffset ?? 0, old.byteLength).slice();
    let next = bytes;
    if (change === 'flip') next[bytes.length >> 1] ^= 1;
    if (change === 'cut') next = bytes.slice(0, bytes.length - 9);
    if (change === 'junk') next = new TextEncoder().encode('not a save');
    const tx = db.transaction('values', 'readwrite');
    tx.objectStore('values').put(next, 'cove');
    await new Promise((ok, fail) => ((tx.oncomplete = ok), (tx.onabort = () => fail(tx.error))));
    db.close();
    return bytes.length;
  }, change);

await save();
const size = (await textIn('note')).match(/\d+/);
for (const [change, want] of [
  ['flip', /^the save is damaged: /],
  ['cut', /^the save is damaged: /],
  ['junk', /^not a save of this game$/],
]) {
  await save();
  await store(change);
  const note = await load();
  const went = await wait(30);
  const status = await textIn('status');
  check(want.test(note) && went && status === 'ready', `a file with "${change}" is refused ("${note}") and the game goes on (status "${status}", turns ${went})`);
}

// Writing: the turns of one save, against turns without one.
await wait(30);
await page.evaluate(() => (window.probe.ms = []));
await wait(120);
const quiet = await page.evaluate(() => window.probe.ms.splice(0));
await save();
const busy = await page.evaluate(() => window.probe.ms.splice(0));
const sorted = (xs) => [...xs].sort((a, b) => a - b);
const median = (xs) => sorted(xs)[xs.length >> 1];
console.log(`turn ms, quiet: median ${median(quiet).toFixed(2)}, max ${Math.max(...quiet).toFixed(2)} of ${quiet.length}; save: median ${median(busy).toFixed(2)}, max ${Math.max(...busy).toFixed(2)} of ${busy.length}${size ? `, ${size[0]} bytes` : ''}`);
check(busy.length > 2 && median(busy) < 16.7, 'a save is written over several turns, each shorter than a frame at 60 Hz');

// On the raft: walk to the bank, wait for the raft and step on it.
await open();
const where = async () => parse(await save());
const basis = {};
for (const key of ['KeyW', 'KeyD']) {
  const from = (await where()).player;
  await hold([key], 250);
  await wait(30);
  const to = (await where()).player;
  const len = Math.hypot(to.x - from.x, to.z - from.z) || 1;
  basis[key] = [(to.x - from.x) / len, (to.z - from.z) / len];
}
// Walk toward (x, z) with the 8 directions of the keys until `near` of it.
const walkTo = async (x, z, near, tries = 60) => {
  const ways = [];
  for (const [a, ka] of [[1, ['KeyW']], [0, []], [-1, ['KeyS']]])
    for (const [b, kb] of [[1, ['KeyD']], [0, []], [-1, ['KeyA']]])
      if (a || b) ways.push({ keys: [...ka, ...kb], dir: [a * basis.KeyW[0] + b * basis.KeyD[0], a * basis.KeyW[1] + b * basis.KeyD[1]] });
  for (let i = 0; i < tries; i++) {
    const { player } = await where();
    const [dx, dz] = [x - player.x, z - player.z];
    const far = Math.hypot(dx, dz);
    if (far < near) return true;
    const score = ({ dir: [u, v] }) => (u * dx + v * dz) / Math.hypot(u, v);
    const way = ways.reduce((best, w) => (score(w) > score(best) ? w : best));
    await hold(way.keys, Math.min(600, 80 + far * 120));
    await wait(15);
  }
  return false;
};
// The places of Arena.roc: the yard ends at x = 10, and the raft, 3 wide, goes from x = 11.7 to
// 18.7 and back. The player walks onto it while it is near the yard.
const BANK = { x: 9.2, z: 0 };
const NEAR = 12.2;
check(await walkTo(BANK.x, BANK.z, 0.7), 'the player walks to the bank');
let riding = '';
for (let i = 0; i < 200 && !riding; i++) {
  const { raft, player } = await where();
  if (raft.x < NEAR) {
    await walkTo(raft.x, BANK.z, 0.8, 8);
    const now = parse(await save());
    if (now.player.x > 10.2 && Math.abs(now.player.x - now.raft.x) < 1.4 && now.player.rest === 'ground') {
      // Save once the raft carries the player away from the yard.
      await wait(90);
      const line = await save();
      if (parse(line).player.x > 11.5 && Math.abs(parse(line).player.x - parse(line).raft.x) < 1.4) riding = line;
    }
  }
  if (player.y < -1) break;
  await wait(20);
}
check(riding !== '', 'a save was made on the raft');
if (riding) await round('raft', riding);

check(errors.length === 0, `no error on the page (${[...new Set(errors)].slice(0, 5).join('; ')})`);
await browser.close();
server.close();
console.log(fails === 0 ? 'save: all checks passed' : `save: ${fails} checks failed`);
process.exit(fails === 0 ? 0 : 1);
