// The pixels of actors from two stores in headless Chromium with WebGPU (SwiftShader). Run by
// tests/poses/run.sh:
//   node web.mjs <checkout> <dist of tests/poses>
// The upper half of the red bar at x = -2 lies to -x and that of the blue bar at x = 2 to +x, each
// with its shadow below. A bar with the pose of the other one, or in its rest pose, fails.
// Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';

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

// Where a point of the world is in the picture, as parts of its size: the camera of app.roc, at
// (0, 8, -9), that looks at the origin.
const at = (x, y, z) => {
  const far = Math.hypot(8, 9);
  const [dy, dz] = [y - 8, z + 9];
  const depth = (-8 * dy + 9 * dz) / far;
  const up = (9 * dy + 8 * dz) / far;
  const half = Math.tan(Math.PI / 6);
  return [0.5 - x / depth / half / (16 / 9) / 2, 0.5 - up / depth / half / 2];
};
// On the front of a bar, whose upper half is around y = 1 when it lies.
const places = {
  redArm: at(-2.7, 1, -0.25),
  redOther: at(-1.3, 1, -0.25),
  redTop: at(-2, 1.8, -0.25),
  redShadow: at(-2.7, 0, 0),
  redLit: at(-1.3, 0, 0),
  blueArm: at(2.7, 1, -0.25),
  blueOther: at(1.3, 1, -0.25),
  blueTop: at(2, 1.8, -0.25),
  blueShadow: at(2.7, 0, 0),
  blueLit: at(1.3, 0, 0),
};
const red = ([r, g, b]) => r > 60 && r > 1.5 * g && r > 1.5 * b;
const blue = ([r, g, b]) => b > 60 && b > 1.5 * r && b > 1.5 * g;
const green = ([r, g, b]) => g > 40 && g > 1.5 * r && g > 1.5 * b;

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
const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
for (const [flag, name] of [['', 'two draws, Hdr'], ['light', 'two draws, Direct'], ['one', 'one draw, Hdr']]) {
  flags = flag;
  const errors = [];
  const page = await browser.newPage({ viewport: { width: 640, height: 500 } });
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(`${m.text()} ${m.location().url}`));
  await page.addInitScript(present);
  await page.addInitScript(paced);
  await page.goto(`http://127.0.0.1:${server.address().port}/`);
  const status = () => page.evaluate(() => document.getElementById('status')?.textContent ?? '');
  check(await until(async () => (await status()) === 'ready'), `${name}: the page starts (status "${await status()}")`);
  const look = async () => {
    const pixels = await page.evaluate((l) => window.boinkPresented(l), Object.values(places));
    const bgra = await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm');
    return Object.fromEntries(Object.keys(places).map((k, i) => [k, bgra ? [pixels[i][2], pixels[i][1], pixels[i][0]] : pixels[i].slice(0, 3)]));
  };
  // The first picture can come after the packs are ready.
  let p = {};
  const shown = await until(async () => {
    p = await look().catch(() => ({}));
    return p.redLit !== undefined && green(p.redLit);
  });
  check(shown, `${name}: the floor is in the picture`);
  if (!shown) {
    await page.close();
    continue;
  }
  const say = (k) => `${name}: ${k} ${JSON.stringify(p[k])}`;
  check(red(p.redArm) && !red(p.redOther) && !red(p.redTop), `${say('redArm')}, ${say('redOther')}, ${say('redTop')}: the red bar has its own pose`);
  check(blue(p.blueArm) && !blue(p.blueOther) && !blue(p.blueTop), `${say('blueArm')}, ${say('blueOther')}, ${say('blueTop')}: the blue bar has its own pose`);
  for (const k of ['red', 'blue']) {
    const [dark, lit] = [p[`${k}Shadow`], p[`${k}Lit`]];
    check(green(dark) && green(lit) && dark[1] < 0.75 * lit[1], `${say(`${k}Shadow`)}, ${say(`${k}Lit`)}: the shadow of the ${k} bar has its pose`);
  }
  check(errors.length === 0, `${name}: no error (${errors.slice(0, 3).join('; ')})`);
  await page.close();
}
await browser.close();
server.close();
console.log(fails === 0 ? 'poses: all checks passed' : `poses: ${fails} checks failed`);
process.exit(fails === 0 ? 0 : 1);
