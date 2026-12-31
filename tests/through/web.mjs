// Light through surfaces in headless Chromium with WebGPU (SwiftShader). Run by tests/through/run.sh:
//   node web.mjs <checkout> <dist>
// The scene (app.roc) has the sun behind the shapes and to the right. The same picture without `Stage.light_through`
// is the control: there the side that looks at the camera gets only the light of the sky. SHOTS=FOLDER writes both.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { png } from '../gpu_page.mjs';
import { pace } from '../pace.mjs';

const [boink, dist] = process.argv.slice(2).map((p) => path.resolve(p));
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};
const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' };
let flags = '';
const server = http.createServer((req, res) => {
  const { pathname } = new URL(req.url, 'http://x');
  const file = pathname === '/' ? '/index.html' : path.posix.normalize(pathname);
  try {
    const body = readFileSync(path.join(dist, file));
    res.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-store' });
    res.end(file.endsWith('/boot.js') ? body.toString().replace(/flags: ?(''|"")/, `flags:'${flags}'`) : body);
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

// Where a point of the world is in the picture, as parts of its size: the camera of app.roc.
const eye = [0, 1.1, -4.4];
const at = (x, y, z) => {
  const far = Math.hypot(0.25, 4.4);
  const [dy, dz] = [y - eye[1], z - eye[2]];
  const depth = (-0.25 * dy + 4.4 * dz) / far;
  const up = (4.4 * dy + 0.25 * dz) / far;
  const half = Math.tan(Math.PI / 6);
  return [0.5 - x / depth / half / (16 / 9) / 2, 0.5 - up / depth / half / 2];
};
// On a ball of radius r at (x, y): the point `turn` degrees from the middle of its front, to the side of the sun.
const ball = (x, y, r, turn) => at(x - r * Math.sin((turn * Math.PI) / 180), y, -r * Math.cos((turn * Math.PI) / 180));
const places = {
  leaf: at(-1.4, 0.95, 0),
  wax: ball(0, 0.7, 0.3, 20),
  edge: ball(1.4, 0.85, 0.55, 42),
  dark: ball(1.4, 0.85, 0.55, -30),
  floor: at(0.7, 0, -1.2),
};

const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
const until = async (probe, ms = 60000) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 100))) if (await probe()) return true;
  return false;
};
const look = async (name) => {
  flags = name;
  const errors = [];
  const page = await browser.newPage({ viewport: { width: 1000, height: 640 } });
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  await page.addInitScript(present);
  await page.addInitScript(pace);
  await page.goto(`http://127.0.0.1:${server.address().port}/`);
  const status = () => page.evaluate(() => document.getElementById('status')?.textContent ?? '');
  check(await until(async () => (await status()) === 'ready'), `${name || 'through'}: the scene starts ("${await status()}")`);
  const count = () => page.evaluate(() => window.boinkFrames?.length ?? 0);
  const first = await count();
  await until(async () => (await count()) > first + 5);
  const pixels = await page.evaluate((l) => window.boinkPresented(l), Object.values(places));
  const bgra = await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm');
  if (process.env.SHOTS) {
    const { width, height, hex } = await page.evaluate(() => window.boinkPixels());
    const data = Buffer.from(hex, 'hex');
    if (bgra) for (let i = 0; i < data.length; i += 4) [data[i], data[i + 2]] = [data[i + 2], data[i]];
    png(path.join(process.env.SHOTS, `${name || 'through'}.png`), { width, height, data });
  }
  check(errors.length === 0, `${name || 'through'}: no error (${errors.slice(0, 3).join('; ')})`);
  await page.close();
  return Object.fromEntries(Object.keys(places).map((k, i) => [k, bgra ? [pixels[i][2], pixels[i][1], pixels[i][0]] : pixels[i].slice(0, 3)]));
};

const lit = await look('');
const solid = await look('solid');
const sum = (c) => c[0] + c[1] + c[2];
const say = (k) => `${k} ${JSON.stringify(solid[k])} to ${JSON.stringify(lit[k])}`;
check(sum(lit.leaf) > 1.5 * sum(solid.leaf) && lit.leaf[1] > lit.leaf[0] && lit.leaf[1] > 1.5 * lit.leaf[2], `${say('leaf')}: the sun behind makes it glow in green`);
check(sum(lit.wax) > 1.15 * sum(solid.wax) && lit.wax[0] > lit.wax[2], `${say('wax')}: light comes through the side in shadow`);
check(lit.edge[0] - solid.edge[0] > 2 * Math.max(3, lit.edge[2] - solid.edge[2]), `${say('edge')}: red goes over the line of the shadow on skin`);
check(Math.abs(sum(lit.dark) - sum(solid.dark)) <= 12, `${say('dark')}: the far side of the skin stays`);
check(Math.abs(sum(lit.floor) - sum(solid.floor)) <= 3, `${say('floor')}: a material with no type stays`);
await browser.close();
server.close();
console.log(fails === 0 ? 'through: all checks passed' : `through: ${fails} checks failed`);
process.exit(fails === 0 ? 0 : 1);
