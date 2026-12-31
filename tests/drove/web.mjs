// examples/drove in headless Chromium with WebGPU. Run by tests/drove/web.sh:
//   node web.mjs <checkout> <dist of examples/drove>
// It opens the page a moment before the rocks fall, checks that sheep are in the picture and that each key of the player
// changes the land, and that the script goes on. With GPU=hw it takes the graphics card and prints the times of the GPU
// and of the frame. Without a card the software GPU is far behind the page, and a look at the picture waits for it: there
// it looks once, and the keys are checked by the line of the state. FLAGS are those of app.roc. The pictures go to .tmp/drove. Exit 1 on a failed check.
import { loadavg } from 'node:os';
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { png, timed } from '../gpu_page.mjs';

const [boink, dist] = process.argv.slice(2).map((p) => path.resolve(p));
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const until = async (probe, ms = 60000) => {
  for (const end = Date.now() + ms; Date.now() < end; await wait(50)) if (await probe()) return true;
  return false;
};

const hw = process.env.GPU === 'hw';
// Without a graphics card the picture is small and shows one flock. The rocks of the seed 1 fall between the steps 1560 and 1760.
const flags = process.env.FLAGS ?? (hw ? '3 1700 215 255 190' : '3 1700 200 200 60');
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

const args = ['--enable-unsafe-webgpu', ...(hw ? ['--use-angle=vulkan', '--enable-features=Vulkan', '--ignore-gpu-blocklist', '--enable-dawn-features=allow_unsafe_apis'] : [])];
const browser = await chromium.launch({ args, env: browserEnv() });
const errors = [];
const page = await browser.newPage({ viewport: hw ? { width: 1920, height: 1200 } : { width: 480, height: 330 } });
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && errors.push(`${m.text()} ${m.location().url}`));
await page.addInitScript(present);
if (hw) await page.addInitScript(timed);
await page.goto(`http://127.0.0.1:${server.address().port}/`);
const status = () => page.evaluate(() => document.getElementById('status')?.textContent ?? '');
check(await until(async () => (await status()).startsWith('ready'), 120000), `the page starts (status "${await status()}")`);
check(await until(async () => (await status()).includes('the pass is closed'), 180000), 'the script lets the rocks fall');

const read = async () => {
  const got = await page.evaluate(() => window.boinkPixels());
  const data = Buffer.from(got.hex, 'hex');
  if (await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm')) for (let i = 0; i < data.length; i += 4) [data[i], data[i + 2]] = [data[i + 2], data[i]];
  return { width: got.width, height: got.height, data };
};
const share = ({ data }, f) => {
  let n = 0;
  for (let i = 0; i < data.length; i += 4) if (f(data[i], data[i + 1], data[i + 2])) n++;
  return (400 * n) / data.length;
};
// The dyes on the backs, which no ground has.
const dye = (r, g, b) => (r > 150 && r > 1.7 * g && r > 1.5 * b) || (b > 130 && b > 1.6 * r) || (r > 120 && b > 120 && g < 0.75 * r);
const white = (r, g, b) => r > 170 && g > 170 && b > 170;
const step = async () => Number((await status()).match(/step (\d+)/)?.[1] ?? 0);

let shot = null;
await until(async () => (shot = await read().catch(() => null)) && share(shot, dye) > 0.1, 60000);
if (hw) await wait(1500);
const before = hw ? await read() : shot;
png('.tmp/drove/before.png', before);
check(share(before, dye) > 0.1, `dyed sheep are in the picture (${share(before, dye).toFixed(2)} % of it)`);

const times = async (what) => {
  await page.evaluate(() => {
    window.gpuTimes = [];
    window.cpuTimes = [];
  });
  await wait(8000);
  const { name, gpu, cpu } = await page.evaluate(() => ({ name: window.gpuName, gpu: window.gpuTimes, cpu: window.cpuTimes }));
  const at = (list, part) => (list.sort((a, b) => a - b)[Math.floor(list.length * part)] ?? NaN).toFixed(2);
  console.log(`${what}: ${name}; ${before.width} x ${before.height}; load ${loadavg()[0].toFixed(1)}; ${cpu.length} frames in 8 s`);
  for (let i = 0; i < (gpu[0]?.names.length ?? 0); i++) console.log(`  pass ${i} ${gpu[0].names[i]}: median ${at(gpu.map((g) => g.ms[i]), 0.5)} ms`);
  console.log(`  all passes: median ${at(gpu.map((g) => g.all), 0.5)} ms, 95 of 100 ${at(gpu.map((g) => g.all), 0.95)} ms`);
  console.log(`  frame on the CPU: median ${at(cpu, 0.5)} ms, 95 of 100 ${at(cpu, 0.95)} ms, the longest ${at(cpu, 0.9999)} ms`);
};

const picture = async (name) => hw && png(`.tmp/drove/${name}.png`, await read());
await wait(3000);
await picture('during');
if (hw) await times('the pass is closed');

// The player: the snow, the bridge, and the pass again.
await page.click('canvas');
await page.keyboard.press('Digit6');
check(await until(async () => (await status()).includes('snow lies')), 'snow falls at a key');
if (hw) check(await until(async () => share(await read(), white) > 8, 30000), 'the snow is in the picture');
check((await status()).includes('you play'), 'the script stops when the player begins');
await wait(1000);
await picture('snow');
await page.keyboard.press('Digit5');
check(await until(async () => (await status()).includes('the bridge is broken')), 'the bridge breaks at a key');
await page.keyboard.press('Digit4');
check(await until(async () => !(await status()).includes('the pass is closed')), 'the pass opens at a key');
await page.keyboard.press('Digit3');
const from = await step();
check(await until(async () => (await step()) > from + 40), 'the steps go on after thunder');
await picture('thunder');
if (hw) await times('all flee in the snow');
check(errors.length === 0, `no error (${errors.slice(0, 3).join('; ')})`);
await browser.close();
server.close();
console.log(fails === 0 ? 'drove: all checks passed' : `drove: ${fails} checks failed`);
process.exit(fails === 0 ? 0 : 1);
