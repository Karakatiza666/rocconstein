// The figures of a crowd against `Models.actors` in headless Chromium with WebGPU (SwiftShader). Run
// by tests/troops/run.sh:
//   node web.mjs <checkout> <dist of tests/troops>
// app.roc draws the same poses with `Models.actors`, `Troops.batch` and `Troops.fallen`. All pixels are
// compared. The pictures go to .tmp/troops. Exit 1 on a failed check.
import http from 'node:http';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { crc32, deflateSync } from 'node:zlib';

const [boink, dist] = process.argv.slice(2).map((p) => path.resolve(p));
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};

let flags = '';
const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' };
const server = http.createServer((req, res) => {
  const { pathname } = new URL(req.url, 'http://x');
  const file = pathname === '/' ? '/index.html' : path.posix.normalize(pathname);
  try {
    const raw = readFileSync(path.join(dist, file));
    const body = file.endsWith('/boot.js') ? raw.toString().replace(/flags: ?(''|"")/, `flags:'${flags}'`) : raw;
    res.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-store' }).end(body);
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

// A picture as a PNG file, to look at.
const png = (name, { width, height, data }) => {
  const part = (type, body) => {
    const out = Buffer.alloc(12 + body.length);
    out.writeUInt32BE(body.length, 0);
    out.write(type, 4, 'latin1');
    body.copy(out, 8);
    out.writeUInt32BE(crc32(out.subarray(4, 8 + body.length)), 8 + body.length);
    return out;
  };
  const size = Buffer.from([0, 0, 0, 0, 0, 0, 0, 0, 8, 6, 0, 0, 0]);
  size.writeUInt32BE(width, 0);
  size.writeUInt32BE(height, 4);
  const rows = Buffer.alloc((width * 4 + 1) * height);
  for (let y = 0; y < height; y++) data.copy(rows, y * (width * 4 + 1) + 1, y * width * 4, (y + 1) * width * 4);
  mkdirSync('.tmp/troops', { recursive: true });
  writeFileSync(`.tmp/troops/${name}.png`, Buffer.concat([Buffer.from('\x89PNG\r\n\x1a\n', 'latin1'), part('IHDR', size), part('IDAT', deflateSync(rows)), part('IEND', Buffer.alloc(0))]));
};

const until = async (probe, ms = 60000) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 50))) if (await probe()) return true;
  return false;
};

// An init script: a frame waits for the GPU, as with a real canvas, so the queue of the slow
// adapter does not grow.
function paced() {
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
}
// How far a pixel may be from the one of `Models.actors` in a channel, and the part of the pixels of the
// figures that may be farther. A pose has 16 bits in one and 32 in the other, so an edge can fall on the next
// pixel. The shadow of a troop has one joint for each vertex and the nearest pose of the clip, so its edges differ
// by a few pixels, also where a figure shadows itself.
const NEAR = 6;
const EDGES = 0.005;
const SHADOWS = 0.08;
const differs = (a, b, most) => {
  let n = 0;
  for (let i = 0; i < a.length; i += 4) if (Math.max(Math.abs(a[i] - b[i]), Math.abs(a[i + 1] - b[i + 1]), Math.abs(a[i + 2] - b[i + 2])) > most) n++;
  return n;
};
const isFloor = (d, i) => d[i + 1] > 1.5 * d[i] && d[i + 1] > 1.5 * d[i + 2];
const count = (d, f) => {
  let n = 0;
  for (let i = 0; i < d.length; i += 4) if (f(d, i)) n++;
  return n;
};

const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
const picture = async (name) => {
  flags = name;
  const errors = [];
  const page = await browser.newPage({ viewport: { width: 960, height: 640 } });
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(`${m.text()} ${m.location().url}`));
  await page.addInitScript(present);
  await page.addInitScript(paced);
  await page.goto(`http://127.0.0.1:${server.address().port}/`);
  const status = () => page.evaluate(() => document.getElementById('status')?.textContent ?? '');
  check(await until(async () => (await status()) === 'ready'), `${name}: the page starts (status "${await status()}")`);
  const read = async () => {
    const got = await page.evaluate(() => window.boinkPixels());
    const data = Buffer.from(got.hex, 'hex');
    if (await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm')) for (let i = 0; i < data.length; i += 4) [data[i], data[i + 2]] = [data[i + 2], data[i]];
    return { width: got.width, height: got.height, data };
  };
  // The first pictures can come before the pack. Two equal ones with a floor are the result.
  let shot = null;
  await until(async () => {
    const next = await read().catch(() => null);
    const done = next && shot && next.data.equals(shot.data) && count(next.data, isFloor) > 1000;
    shot = next;
    if (!done) await new Promise((r) => setTimeout(r, 400));
    return done;
  });
  check(errors.length === 0, `${name}: no error (${errors.slice(0, 3).join('; ')})`);
  await page.close();
  png(name.replaceAll(' ', '-'), shot);
  return shot.data;
};
for (const light of ['', 'light ', 'shadows ', 'light shadows ']) {
  const most = light.includes('shadows') ? SHADOWS : EDGES;
  const wanted = await picture(`${light}actors`);
  const figures = count(wanted, (d, i) => !isFloor(d, i));
  check(figures > 5000, `${light}actors: the figures have ${figures} pixels`);
  for (const how of ['troops', 'fallen']) {
    const n = differs(wanted, await picture(light + how), NEAR);
    check(n <= most * figures, `${light}${how}: ${n} of ${figures} pixels are not those of the actors`);
  }
}
await browser.close();
server.close();
console.log(fails === 0 ? 'troops: all checks passed' : `troops: ${fails} checks failed`);
process.exit(fails === 0 ? 0 : 1);
