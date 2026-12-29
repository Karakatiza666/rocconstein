// tests/save/gpu.roc in headless Chromium with WebGPU: a save and a load of a game whose physics
// run on the GPU.
//   node gpu.mjs <checkout> <dist of gpu.roc>
// GPU=hw takes the Vulkan GPU of the machine, else SwiftShader.
// Checks: the balls fall. In each of 7 loads, also when one comes right after another, the balls go on
// along the path that they had before, with their velocity, at most 5 steps late (2 for the answers
// in the save, 1 for the new bodies, 2 for the answers of those). No ball jumps, as a late answer of
// the old world would make it. No error. Exit 1 on a failed check.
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
const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json' };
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
const gpu = process.env.GPU === 'hw' ? ['--use-angle=vulkan', '--enable-features=Vulkan', '--ignore-gpu-blocklist'] : [];
const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', ...gpu], env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
await page.addInitScript(present);
await page.goto(`http://127.0.0.1:${server.address().port}/`);
const text = (id) => page.evaluate((i) => document.getElementById(i)?.textContent ?? '', id);
const state = async () => Object.fromEntries([...(await text('line')).matchAll(/(\w+) (-?[\d.]+(?:e-?\d+)?)/g)].map(([, k, v]) => [k, Number(v)]));
const until = async (probe, ms = 180000) => {
  for (const end = Date.now() + ms; Date.now() < end; await page.waitForTimeout(20)) if (await probe()) return true;
  return false;
};
check(await until(async () => (await state()).step > 5), `the game starts on the GPU ("${await text('line')}")`);
// The balls fall from 14 to 16 above the floor, and land about 100 steps later.
check(await until(async () => (await state()).low < 12), 'the balls fall');
await page.click('#save');
const at = await state();
check((await text('note')) === 'saved', `the game is saved at step ${at.step} with the lowest ball at ${at.low}`);
check(await until(async () => (await state()).step > at.step + 120), 'the game goes on');
const landed = await state();
check(landed.low < 1 && landed.low > 0, `the balls lie on the floor (${landed.low})`);
for (let n = 1; n <= 5; n++) {
  await page.click('#load');
  check(await until(async () => (await state()).checked >= n), `load ${n}: the game ran 45 steps after the save`);
  if (n === 3) {
    // Two loads with the answers of the first one on their way.
    await page.click('#load');
    await page.waitForTimeout(50);
    await page.click('#load');
    await until(async () => (await state()).step > at.step + 20 && (await state()).loads === 5);
  }
}
const end = await state();
check(end.loads === 7 && end.balls === 12, `7 loads, ${end.balls} balls`);
check(end.far < 0.02, `after a load, the balls are at most ${end.far} from their path before it`);
check(end.late <= 5, `after a load, the balls are at most ${end.late} steps late on it`);
check(end.jump > 0.05 && end.jump < 0.6, `no ball jumps: at most ${end.jump} in a step`);
check(!/fault \S/.test(await text('line')), `no fault ("${await text('line')}")`);
check(errors.length === 0, `no error on the page (${[...new Set(errors)].slice(0, 5).join('; ')})`);
await browser.close();
server.close();
console.log(fails === 0 ? 'gpu save: all checks passed' : `gpu save: ${fails} checks failed`);
process.exit(fails === 0 ? 0 : 1);
