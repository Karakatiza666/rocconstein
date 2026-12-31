// examples/overhead in headless Chromium with WebGPU (SwiftShader), on a check build of the
// roc-boink web host. Run by tests/overhead/run.sh:
//   node overhead_web.mjs <roc-boink checkout> <app.wasm> [folder for pictures]
// The mouse is that of Playwright; the fingers are touches of the DevTools protocol, which the
// page gets as the pointer events of a touch screen. The clock of the test drives the game, so a
// slow machine changes no gesture. Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import path from 'node:path';
import { deflateSync, inflateSync, crc32 } from 'node:zlib';
import { fileURLToPath } from 'node:url';

const [boink, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
const shots = process.argv[4] || '';
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
const { clock } = await import(path.join(boink, 'tests/e2e/game_page.mjs'));
const { chromium } = await import(process.env.PW);
const dir = path.join(boink, 'platforms/web/www');
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
  return ok;
}

const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const file = p === '/' ? path.join(dir, 'index.html') : p === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(p) ? path.join(dir, p.slice(1)) : null;
  try {
    res.writeHead(200, { 'content-type': { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' }[path.extname(file || '')] ?? 'text/html', 'cache-control': 'no-store' }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

// For each turn: the allocations of the host.
function probe() {
  const p = (window.probe = { turns: [] });
  const real = WebAssembly.instantiate;
  WebAssembly.instantiate = async (m, imports) => {
    const r = await real(m, imports);
    const x = r?.exports;
    if (!x || typeof x.frame !== 'function') return r;
    const frame = (v) => {
      const out = x.frame(v);
      if (v > 1) p.turns.push({ allocs: x.stat_allocs?.() ?? -1, bytes: x.stat_alloc_bytes?.() ?? -1 });
      return out;
    };
    return r instanceof WebAssembly.Instance ? { exports: { ...x, frame } } : { ...r, exports: { ...x, frame } };
  };
}

const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
const context = await browser.newContext({ viewport: { width: 980, height: 800 }, hasTouch: true });
const page = await context.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => (m.type() === 'error' || /CommandInvalid|PassInvalid/.test(m.text())) && errors.push(m.text()));
// The times of events are those of the clock of the test, which the ages of touches are read from.
const eventTimes = () => Object.defineProperty(Event.prototype, 'timeStamp', { get: () => performance.now() });
for (const script of [present, clock, eventTimes, probe]) await page.addInitScript(script);
await page.goto(`http://127.0.0.1:${server.address().port}/`);

// `ms` of game time. A picture after each 10 frames waits for the GPU, so frames do not pile up.
async function run(ms) {
  for (let left = Math.ceil((ms * 60) / 1000); left > 0; left -= 10) {
    await page.evaluate((n) => window.testFrames(n), Math.min(left, 10));
    await page.evaluate(() => window.boinkFrames && window.boinkPresented([[0, 0]]));
  }
}
const until = async (probe, ms = 180000) => {
  for (const end = Date.now() + ms; Date.now() < end; ) {
    if (await probe().catch(() => false)) return true;
    await run(100).catch(() => new Promise((r) => setTimeout(r, 100)));
  }
  return false;
};
const text = (id) => page.evaluate((id) => document.getElementById(id)?.textContent ?? '', id);
const report = async () => {
  const [, selected, houses, x, z, from, building] = /selected (\d+), houses (\d+), at (\d+) (\d+) from (\d+)(, building)?/.exec(await text('hud')) ?? [];
  return { selected: +selected, houses: +houses, x: +x, z: +z, from: +from, building: !!building };
};

check(await until(async () => (await text('status')) === 'ready'), `the app is ready (${await text('status')})`);
check(await until(async () => (await text('hud')).startsWith('selected'), 600000), `the land, the marks and the minimap are made (${await text('hud')}; ${await text('status')})`);
await run(1000);
const canvas = await page.$('canvas[data-gpu="camp"]');
const box = await canvas.boundingBox();
// A point of the picture, as fractions of its width and height.
const at = (u, v) => ({ x: box.x + u * box.width, y: box.y + v * box.height });

// The picture as RGB, and a PNG file of it.
const bgra = await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm');
async function pixels() {
  const { width, height, hex } = await page.evaluate(() => window.boinkPixels());
  const data = Buffer.from(hex, 'hex');
  const rgb = (x, y) => {
    const i = (y * width + x) * 4;
    return bgra ? [data[i + 2], data[i + 1], data[i]] : [data[i], data[i + 1], data[i + 2]];
  };
  return { width, height, rgb };
}
function png(px) {
  const part = (type, data) => {
    const body = Buffer.concat([Buffer.from(type), data]);
    const out = Buffer.alloc(12 + data.length);
    out.writeUInt32BE(data.length, 0);
    body.copy(out, 4);
    out.writeUInt32BE(crc32(body), 8 + data.length);
    return out;
  };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(px.width, 0);
  head.writeUInt32BE(px.height, 4);
  head.set([8, 2, 0, 0, 0], 8);
  const rows = Buffer.alloc((px.width * 3 + 1) * px.height);
  for (let y = 0; y < px.height; y++) for (let x = 0; x < px.width; x++) rows.set(px.rgb(x, y), y * (px.width * 3 + 1) + 1 + x * 3);
  return Buffer.concat([Buffer.from('\x89PNG\r\n\x1a\n', 'latin1'), part('IHDR', head), part('IDAT', deflateSync(rows)), part('IEND', Buffer.alloc(0))]);
}
function save(name, px) {
  if (!shots) return;
  mkdirSync(shots, { recursive: true });
  writeFileSync(path.join(shots, `${name}.png`), png(px));
}
// The start picture against golden/web.png, a file of `save`: rows with no filter. A pixel is off
// when a channel is off by more than 24, and 0.2 % of them may be. UPDATE=1 writes the golden.
function golden(px) {
  const file = path.join(path.dirname(fileURLToPath(import.meta.url)), 'golden/web.png');
  if (process.env.UPDATE) return writeFileSync(file, png(px)), check(true, 'golden/web.png is written');
  const data = readFileSync(file);
  const idat = [];
  for (let at = 8; at < data.length; at += 12 + data.readUInt32BE(at)) if (data.toString('latin1', at + 4, at + 8) === 'IDAT') idat.push(data.subarray(at + 8, at + 8 + data.readUInt32BE(at)));
  const rows = inflateSync(Buffer.concat(idat));
  const same = data.readUInt32BE(16) === px.width && data.readUInt32BE(20) === px.height;
  let off = 0;
  for (let y = 0; same && y < px.height; y++)
    for (let x = 0; x < px.width; x++) {
      const want = y * (px.width * 3 + 1) + 1 + x * 3;
      if (px.rgb(x, y).some((v, i) => Math.abs(v - rows[want + i]) > 24)) off++;
    }
  check(same && off <= (px.width * px.height) / 500, `the start picture is golden/web.png (${same ? `${off} pixels off` : `another size, ${px.width}x${px.height}`})`);
}

// The pixels of the rings: a bright green that no other part of the picture has.
const ringed = (px) => {
  let n = 0;
  for (let y = 0; y < px.height; y++)
    for (let x = 0; x < px.width; x++) {
      const [r, g, b] = px.rgb(x, y);
      if (g > 215 && r > 60 && r < 130 && b > 60 && b < 130) n++;
    }
  return n;
};
// How much of a part of the picture has a colour that `is` accepts.
const count = (px, is, [u0, v0, u1, v1] = [0, 0, 1, 1]) => {
  let n = 0;
  for (let y = Math.floor(v0 * px.height); y < v1 * px.height; y++) for (let x = Math.floor(u0 * px.width); x < u1 * px.width; x++) if (is(px.rgb(x, y))) n++;
  return n;
};
// The colours of the ghost of a building, lit.
const red = ([r, g]) => r > g + 60;
const green = ([r, g]) => g > 170 && g > r + 80;

const first = await pixels();
save('start', first);
golden(first);
let s = await report();
check(s.selected === 0 && s.houses === 0 && s.x === 128 && s.z === 128, `nothing is selected at the start (${JSON.stringify(s)})`);
// The minimap: green land, red and blue dots.
const map = [12 / box.width, 12 / box.height, 204 / box.width, 204 / box.height];
check(count(first, ([r, g, b]) => r > 180 && g < 90 && b < 90, map) > 50 && count(first, ([r, g, b]) => b > 180 && r < 80, map) > 50, 'the minimap shows the two kinds of soldiers');

// A box with the mouse.
const mouse = page.mouse;
const drag = async (from, to, button = 'left') => {
  await mouse.move(from.x, from.y);
  await mouse.down({ button });
  await run(50);
  for (let i = 1; i <= 5; i++) {
    await mouse.move(from.x + ((to.x - from.x) * i) / 5, from.y + ((to.y - from.y) * i) / 5);
    await run(50);
  }
};
await drag(at(0.3, 0.3), at(0.7, 0.75));
save('boxing', await pixels());
s = await report();
check(s.x === 128 && s.z === 128, `a box drag does not move the camera (${s.x} ${s.z})`);
await mouse.up();
await run(200);
s = await report();
const boxed = s.selected;
const rings = await pixels();
save('selected', rings);
check(boxed > 20 && boxed < 2000, `the box selects soldiers (${boxed})`);
check(ringed(rings) > ringed(first) + 200, `rings show under them (${ringed(rings)} pixels)`);

// No allocation that a turn without a new selection does not have: at most the two of the host.
await page.evaluate(() => (window.probe.turns = []));
await run(2000);
const turns = await page.evaluate(() => window.probe.turns);
const worst = turns.reduce((m, t) => (t.bytes > m.bytes ? t : m), { bytes: -1 });
console.log(`${turns.length} turns, the largest: ${JSON.stringify(worst)}`);
check(turns.length >= 100 && turns.every((t) => t.allocs >= 0 && t.allocs <= 2 && t.bytes < 16384), `no allocations in a turn with a selection but those of the check host (at most ${Math.max(...turns.map((t) => t.allocs))} a turn, ${worst.bytes} bytes)`);

// A click on nothing clears, a double click on a soldier selects all of its kind in the picture.
await mouse.click(at(0.5, 0.92).x, at(0.5, 0.92).y);
await run(200);
check((await report()).selected === 0, 'a click on the ground clears the selection');
// A soldier: the first pixel of a blue body from the middle of the picture.
const soldier = (px) => {
  for (let y = Math.floor(px.height * 0.35); y < px.height * 0.9; y++)
    for (let x = Math.floor(px.width * 0.25); x < px.width * 0.9; x++) {
      const blue = ([r, g, b]) => b > r + 60 && b > g + 20 && g < 160;
      if (blue(px.rgb(x, y)) && blue(px.rgb(x + 2, y + 2))) return at((x + 1) / px.width, (y + 1) / px.height);
    }
};
const one = soldier(await pixels());
await mouse.click(one.x, one.y);
await run(50);
check((await report()).selected === 1, 'a click on a soldier selects it');
await run(600);
await mouse.click(one.x, one.y);
await run(80);
await mouse.click(one.x, one.y);
await run(200);
const kind = (await report()).selected;
check(kind > 100 && kind <= 1000, `a double click selects the kind (${kind})`);

// The right button sends them.
const before = await pixels();
await page.evaluate(() => addEventListener('contextmenu', (e) => (window.menuOpen = !e.defaultPrevented), { once: true }));
await mouse.click(at(0.9, 0.5).x, at(0.9, 0.5).y, { button: 'right' });
await run(3000);
check((await page.evaluate(() => window.menuOpen)) === false, 'the right button opens no menu of the browser');
const walked = await pixels();
save('walked', walked);
check(ringed(walked) > 200 && count(walked, ([r, g, b]) => b > 150 && r < 100, [0.75, 0.35, 1, 0.65]) > count(before, ([r, g, b]) => b > 150 && r < 100, [0.75, 0.35, 1, 0.65]) + 50, 'the right button sends the selection there');

// The edge of the picture moves the camera while the pointer is over it, and not after it left.
await mouse.move(at(0.999, 0.5).x, at(0.999, 0.5).y);
await run(500);
const east = (await report()).x;
check(east !== 128, `the edge pans (${east})`);
await mouse.move(box.x + box.width + 6, at(0, 0.5).y);
await run(100);
const stopped = (await report()).x;
await run(500);
check((await report()).x === stopped, `the pan stops beside the picture (${stopped})`);

// The minimap: a click and a drag move the camera there.
const onMap = (u, v) => ({ x: box.x + 12 + u * 192, y: box.y + 12 + v * 192 });
await mouse.click(onMap(0.25, 0.25).x, onMap(0.25, 0.25).y);
await run(200);
s = await report();
check(Math.abs(s.x - 192) <= 2 && Math.abs(s.z - 192) <= 2 && s.selected === kind, `a click on the minimap goes there and keeps the selection (${s.x} ${s.z})`);
await drag(onMap(0.25, 0.25), onMap(0.5, 0.75));
await mouse.up();
await run(100);
s = await report();
check(Math.abs(s.x - 128) <= 2 && Math.abs(s.z - 64) <= 2 && s.selected === kind, `a drag on the minimap moves the camera (${s.x} ${s.z})`);
await mouse.click(onMap(0.5, 0.5).x, onMap(0.5, 0.5).y);
await run(200);

// A new building: it follows the pointer, is red on a slope and green on flat land, and a click
// places it. On hills with no soldiers, so that only the ghost changes the picture.
await mouse.click(onMap(0.2, 0.3).x, onMap(0.2, 0.3).y);
await page.keyboard.press('Escape');
await canvas.focus();
// A turn between: Escape and B of one turn would cancel the building that B starts.
await run(300);
const bare = await pixels();
await page.keyboard.press('KeyB');
await run(100);
check((await report()).building, 'the key B starts a building');
// The pixels that the ghost changed and that have a colour of `is`.
const ghost = (px, is) => {
  let n = 0;
  for (let y = 0; y < px.height; y++)
    for (let x = 0; x < px.width; x++) {
      const now = px.rgb(x, y);
      if (now.some((v, i) => Math.abs(v - bare.rgb(x, y)[i]) > 25) && is(now)) n++;
    }
  return n;
};
const seen = { red: null, green: null };
for (let i = 0; i < 42 && !(seen.red && seen.green); i++) {
  const p = at(0.25 + 0.1 * (i % 7), 0.25 + 0.11 * Math.floor(i / 7));
  await mouse.move(p.x, p.y);
  await run(50);
  const px = await pixels();
  if (!seen.red && ghost(px, red) > 500) (seen.red = p), save('ghost-red', px);
  if (!seen.green && ghost(px, green) > 500) (seen.green = p), save('ghost-green', px);
}
check(seen.red && seen.green, 'the ghost is red on a slope and green on flat land');
if (seen.red) await mouse.click(seen.red.x, seen.red.y);
await run(100);
check((await report()).houses === 0, 'a building is not placed on a slope');
if (seen.green) await mouse.click(seen.green.x, seen.green.y);
await run(100);
check((await report()).houses === 1, 'a click on flat land places it');

// Fingers, over the camp again.
await mouse.click(onMap(0.5, 0.5).x, onMap(0.5, 0.5).y);
await run(200);
const cdp = await context.newCDPSession(page);
const touch = async (type, points = []) => {
  await cdp.send('Input.dispatchTouchEvent', { type, touchPoints: points.map(([id, p]) => ({ id, x: p.x, y: p.y })) });
  await run(50);
};
const move = async (fingers) => {
  for (let i = 1; i <= 5; i++) await touch('touchMove', fingers.map(([id, a, b]) => [id, { x: a.x + ((b.x - a.x) * i) / 5, y: a.y + ((b.y - a.y) * i) / 5 }]));
};
await mouse.move(box.x + box.width + 6, box.y);
await run(200);

// One finger pans: the point of the land stays under it.
s = await report();
await touch('touchStart', [[1, at(0.5, 0.5)]]);
await move([[1, at(0.5, 0.5), at(0.7, 0.5)]]);
await touch('touchEnd');
await run(200);
let t = await report();
check(t.x > s.x + 3 && t.z === s.z, `one finger pans (${s.x} ${s.z} to ${t.x} ${t.z})`);

// A tap with a finger that moves a little selects and does not pan.
const tapped = soldier(await pixels());
if (tapped) {
  await touch('touchStart', [[1, tapped]]);
  await touch('touchMove', [[1, { x: tapped.x + 5, y: tapped.y + 4 }]]);
  await touch('touchEnd');
  await run(200);
}
const u = await report();
save('tapped', await pixels());
check(!!tapped && u.selected === 1 && u.x === t.x && u.z === t.z, `a tap within its tolerance selects (${JSON.stringify({ tapped, t, u })})`);

// A long press, then a drag, is a box.
await run(600);
// Beside the minimap.
await touch('touchStart', [[1, at(0.3, 0.2)]]);
await run(700);
await move([[1, at(0.3, 0.2), at(0.85, 0.85)]]);
await touch('touchEnd');
await run(200);
const v = await report();
check(v.selected > 100 && v.x === u.x && v.z === u.z, `a long press and a drag select a box (${v.selected})`);

// Two fingers: apart is closer, and the point between them stays.
await touch('touchStart', [[1, at(0.45, 0.5)], [2, at(0.55, 0.5)]]);
await move([[1, at(0.45, 0.5), at(0.35, 0.5)], [2, at(0.55, 0.5), at(0.65, 0.5)]]);
await touch('touchEnd');
await run(200);
save('pinched', await pixels());
const w = await report();
check(Math.abs(w.x - v.x) <= 1 && Math.abs(w.z - v.z) <= 1 && w.selected === v.selected, `a pinch about the middle does not move the camera or select (${w.x} ${w.z})`);
// The fingers go three times as far apart. The slop of the start is not part of the zoom.
check(w.from >= v.from / 3 - 1 && w.from < v.from / 2, `fingers apart come closer (from ${v.from} to ${w.from})`);

// The system takes a finger away: the gesture ends, and the next one works.
await touch('touchStart', [[1, at(0.5, 0.5)]]);
await move([[1, at(0.5, 0.5), at(0.6, 0.5)]]);
await touch('touchCancel');
await run(200);
const c1 = await report();
await run(300);
check((await report()).x === c1.x, 'a canceled touch ends the pan');
await touch('touchStart', [[2, at(0.5, 0.5)]]);
await move([[2, at(0.5, 0.5), at(0.4, 0.5)]]);
await touch('touchEnd');
await run(200);
check((await report()).x < c1.x, 'the next touch pans again');

check(errors.length === 0, `no page error (${errors.slice(0, 3).join('; ')})`);
await browser.close();
server.close();
console.log(fails ? `overhead: ${fails} checks failed` : 'overhead: all checks passed');
process.exit(fails ? 1 : 0);
