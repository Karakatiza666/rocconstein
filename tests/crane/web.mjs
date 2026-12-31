// The yard of examples/crane in headless Chromium with WebGPU (SwiftShader). Run by run.sh:
//   node web.mjs <checkout> <dist of examples/crane> [folder for pictures]
// A walker steps on the platform of the crane, rides up and over the tower, and steps off on its
// roof. The walker keeps its place on the platform, the pictures that the page presents change,
// and the turns in which the crane moves make no more allocations than those in which it stands.
// Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { crc32, deflateSync } from 'node:zlib';

const [boink, dist] = process.argv.slice(2, 4).map((p) => path.resolve(p));
const shots = process.argv[4];
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};

const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' };
const server = http.createServer((req, res) => {
  const { pathname } = new URL(req.url, 'http://x');
  const file = pathname === '/' ? '/index.html' : path.posix.normalize(pathname);
  try {
    const body = readFileSync(path.join(dist, file));
    res.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-store' }).end(body);
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

// An init script: the allocations of each turn. A frame waits for the GPU, as with a real canvas.
function probe() {
  const p = (window.probe = { turns: 0, allocs: [] });
  const raf = window.requestAnimationFrame.bind(window);
  const ask = GPUAdapter.prototype.requestDevice;
  let device = null;
  GPUAdapter.prototype.requestDevice = async function (d) {
    return (device = await ask.call(this, d));
  };
  window.requestAnimationFrame = (f) => raf(async () => {
    await device?.queue.onSubmittedWorkDone();
    f(performance.now());
  });
  const wrap = (r) => {
    const x = (r.instance ?? r).exports;
    if (!x.frame) return r;
    const frame = (v) => {
      const out = x.frame(v);
      if (v > 1) p.turns++, p.allocs.push(x.stat_allocs?.() ?? -1);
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
const errors = [];
const page = await browser.newPage({ viewport: { width: 640, height: 480 } });
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
await page.addInitScript(present);
await page.addInitScript(probe);
await page.goto(`http://127.0.0.1:${server.address().port}/`);

const textIn = (id) => page.evaluate((i) => document.getElementById(i)?.textContent ?? '', id);
const until = async (test, ms = 90000) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 15))) if (await test()) return true;
  return false;
};
const turns = () => page.evaluate(() => window.probe.turns);
const wait = async (n) => {
  const to = (await turns()) + n;
  return until(async () => (await turns()) >= to);
};
// In meters: the walker, and the platform of the crane.
const where = async () => {
  const [x, y, z, px, py, pz] = (await textIn('where')).match(/-?\d+/g).map((n) => n / 100);
  return { walker: { x, y, z }, platform: { x: px, y: py, z: pz } };
};
const hold = async (key, test) => {
  await page.keyboard.down(key);
  const ok = await until(async () => test(await where()));
  await page.keyboard.up(key);
  await wait(30);
  return ok;
};
// Taps of a key, because the walker goes far while one slow frame of the software adapter lasts.
const tap = async (key, test) => {
  for (let i = 0; i < 400; i++) {
    if (test(await where())) return true;
    await page.keyboard.down(key);
    await wait(2);
    await page.keyboard.up(key);
    await wait(2);
  }
  return false;
};
const points = [];
for (let y = 0.1; y < 1; y += 0.2) for (let x = 0.1; x < 1; x += 0.1) points.push([x, y]);
const picture = () => page.evaluate((l) => window.boinkPresented(l), points);
// A PNG file of the picture that the page presents. A screenshot of the page has no WebGPU canvas.
const shot = async (name) => {
  if (!shots) return;
  const { width, height, hex } = await page.evaluate(() => window.boinkPixels());
  const bgra = await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm');
  const from = Buffer.from(hex, 'hex');
  const rows = Buffer.alloc((width * 3 + 1) * height);
  for (let y = 0; y < height; y++)
    for (let x = 0; x < width; x++)
      for (let c = 0; c < 3; c++) rows[y * (width * 3 + 1) + 1 + x * 3 + c] = from[(y * width + x) * 4 + (bgra ? 2 - c : c)];
  const part = (kind, data) => {
    const body = Buffer.concat([Buffer.from(kind), data]);
    const out = Buffer.alloc(body.length + 8);
    out.writeUInt32BE(data.length);
    body.copy(out, 4);
    out.writeUInt32BE(crc32(body), body.length + 4);
    return out;
  };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(width);
  head.writeUInt32BE(height, 4);
  head.set([8, 2], 8);
  writeFileSync(path.join(shots, `${name}.png`), Buffer.concat([Buffer.from('\x89PNG\r\n\x1a\n', 'latin1'), part('IHDR', head), part('IDAT', deflateSync(rows)), part('IEND', Buffer.alloc(0))]));
};
const say = (o) => JSON.stringify(o);
const seat = ({ walker: w, platform: p }) => ({ up: w.y - p.y, away: Math.hypot(w.x - p.x, w.z - p.z) });

check(await until(async () => (await textIn('status')) === 'ready'), `the yard starts (${await textIn('status')})`);
check(await until(() => page.evaluate(() => window.boinkFrames?.length > 0)), 'the first picture');
await page.focus('canvas');
await wait(60);
await shot('1-start');
const first = await picture();

// The first turns fill the lists. The text of the page changes in the turns of both counts.
await page.evaluate(() => (window.probe.allocs = []));
check(await tap('KeyD', ({ walker }) => walker.x < -2.6), `the walker goes to the side of the platform ${say(await where())}`);
// Only some turns write the text of the page, which takes 1 allocation more.
await wait(120);
const walking = await page.evaluate(() => Math.max(...window.probe.allocs));
await tap('KeyW', ({ walker }) => walker.z > 4.5);
await wait(60);
const on = await where();
check(Math.abs(seat(on).up - 1.02) < 0.04 && seat(on).away < 1, `the walker stands on the platform ${say(on)}`);
await shot('2-on-platform');

await page.evaluate(() => (window.probe.allocs = []));
check(await hold('KeyE', ({ platform }) => platform.y > 4.8), `the platform goes up ${say(await where())}`);
const high = await where();
check(Math.abs(seat(high).up - seat(on).up) < 0.03 && Math.abs(seat(high).away - seat(on).away) < 0.05, `the walker rides up with it ${say(high)}`);
await shot('3-up');
check(await hold('ArrowRight', ({ platform }) => platform.x < -7), `the crane turns to the tower ${say(await where())}`);
await wait(60);
const over = await where();
check(Math.abs(seat(over).up - seat(on).up) < 0.03 && Math.abs(seat(over).away - seat(on).away) < 0.05, `the walker rides over the tower ${say(over)}`);
// A list that grows for the first time adds an allocation to one turn, a copy adds one to each.
const moving = await page.evaluate(() => window.probe.allocs);
const above = moving.filter((n) => n > walking).length;
check(walking >= 0 && moving.length > 50 && above <= 2, `at most ${walking} allocations in a turn while the walker walks, more in ${above} of ${moving.length} turns while the crane moves`);
await shot('4-over-tower');
check(await hold('KeyQ', ({ platform }) => platform.y < 4.3), `the platform goes down to the roof ${say(await where())}`);
check(await tap('KeyD', ({ walker }) => walker.x < -9.1), `the walker steps off ${say(await where())}`);
await wait(60);
const roof = await where();
check(Math.abs(roof.walker.y - 4.9) < 0.05, `the walker stands on the roof ${say(roof)}`);
await shot('5-roof');
const last = await picture();
const changed = last.filter((c, i) => Math.max(...c.map((v, k) => Math.abs(v - first[i][k]))) > 12).length;
check(changed > points.length / 4, `${changed} of ${points.length} points of the presented picture changed`);
check(errors.length === 0, `no error (${errors.slice(0, 3).join('; ')})`);

await browser.close();
server.close();
console.log(fails === 0 ? 'crane: all checks passed' : `crane: ${fails} checks failed`);
process.exit(fails === 0 ? 0 : 1);
