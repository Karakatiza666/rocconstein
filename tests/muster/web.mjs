// examples/muster in headless Chromium with WebGPU. Run by tests/muster/run.sh:
//   node web.mjs <checkout> <dist of examples/muster>
// On SwiftShader it draws 400 men and 300 bodies and checks that men and bodies of both sides are in the picture. With GPU=hw
// it takes the graphics card and prints the time of each pass, of the frame on the CPU and the load of the
// machine. FLAGS are those of app.roc. The pictures go to .tmp/muster. Exit 1 on a failed check.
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

const until = async (probe, ms = 60000) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 50))) if (await probe()) return true;
  return false;
};

const hw = process.env.GPU === 'hw';
const args = ['--enable-unsafe-webgpu', ...(hw ? ['--use-angle=vulkan', '--enable-features=Vulkan', '--ignore-gpu-blocklist', '--enable-dawn-features=allow_unsafe_apis'] : [])];

flags = process.env.FLAGS ?? (hw ? '10000 6000 middle' : '400 300 near');
const browser = await chromium.launch({ args, env: browserEnv() });
const errors = [];
const page = await browser.newPage({ viewport: hw ? { width: 1920, height: 1200 } : { width: 960, height: 640 } });
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && errors.push(`${m.text()} ${m.location().url}`));
await page.addInitScript(present);
await page.addInitScript(timed);
await page.goto(`http://127.0.0.1:${server.address().port}/`);
const status = () => page.evaluate(() => document.getElementById('status')?.textContent ?? '');
check(await until(async () => (await status()) === 'ready'), `the page starts (status "${await status()}")`);
const count = (d, f) => {
  let n = 0;
  for (let i = 0; i < d.length; i += 4) if (f(d[i], d[i + 1], d[i + 2])) n++;
  return n;
};
const read = async () => {
  const got = await page.evaluate(() => window.boinkPixels());
  const data = Buffer.from(got.hex, 'hex');
  if (await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm')) for (let i = 0; i < data.length; i += 4) [data[i], data[i + 2]] = [data[i + 2], data[i]];
  return { width: got.width, height: got.height, data };
};
let shot = null;
const blue = () => count(shot.data, (r, g, b) => b > 70 && b > 1.4 * r && b > 1.2 * g);
const red = () => count(shot.data, (r, g, b) => r > 70 && r > 1.8 * g && r > 1.8 * b);
await until(async () => {
  shot = await read().catch(() => null);
  return shot && red() > 100;
}, 30000);
await new Promise((r) => setTimeout(r, Number(process.env.WAIT ?? 4) * 1000));
shot = await read();
check(red() > 300 && blue() > 300, `${red()} pixels of the red army and ${blue()} of the blue one`);
check(errors.length === 0, `no error (${errors.slice(0, 3).join('; ')})`);
png(`.tmp/muster/${flags.replaceAll(' ', '-')}.png`, shot);
if (hw) {
  await page.evaluate(() => {
    window.gpuTimes = [];
    window.cpuTimes = [];
  });
  await new Promise((r) => setTimeout(r, 8000));
  const { name, gpu, cpu } = await page.evaluate(() => ({ name: window.gpuName, gpu: window.gpuTimes, cpu: window.cpuTimes }));
  const at = (list, part) => (list.sort((a, b) => a - b)[Math.floor(list.length * part)] ?? NaN).toFixed(2);
  console.log(`${name}; ${shot.width} x ${shot.height}; flags ${flags}; load ${loadavg().map((x) => x.toFixed(1)).join(' ')}; ${gpu.length} frames`);
  for (let i = 0; i < (gpu[0]?.names.length ?? 0); i++) console.log(`  pass ${i} ${gpu[0].names[i]}: median ${at(gpu.map((g) => g.ms[i]), 0.5)} ms, least ${at(gpu.map((g) => g.ms[i]), 0)} ms`);
  console.log(`  all passes: median ${at(gpu.map((g) => g.all), 0.5)} ms, least ${at(gpu.map((g) => g.all), 0)} ms, 95 of 100 ${at(gpu.map((g) => g.all), 0.95)} ms`);
  console.log(`  frame on the CPU: median ${at(cpu, 0.5)} ms, 95 of 100 ${at(cpu, 0.95)} ms`);
}
await browser.close();
server.close();
console.log(fails === 0 ? 'muster: all checks passed' : `muster: ${fails} checks failed`);
process.exit(fails === 0 ? 0 : 1);
