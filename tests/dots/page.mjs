// A built site of `boink build` in headless Chromium with WebGPU, for the tests of this folder.
// SwiftShader draws, or with GPU=hw the Vulkan device of the machine.
import http from 'node:http';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';

const boink = process.env.BOINK;
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.wasm': 'application/wasm' };

let fails = 0;
export function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}
export const failed = () => fails;
export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Wait for `probe` to answer true. A probe that throws counts as false.
export async function until(probe, ms = 30000) {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(50)) {
    try {
      if (await probe()) return true;
    } catch {}
  }
  return false;
}

// Serve the site in `dir` and open it. `init` are scripts that run before those of the page, and
// `files` are scripts that the server has besides the site: path to text. `serve(name, res, body)` can
// answer in the place of the server, and then returns true.
export async function open(dir, { width, height, init = [], args = [], files = {}, serve = () => false }) {
  const missing = new Set();
  const server = http.createServer((req, res) => {
    const name = decodeURIComponent(new URL(req.url, 'http://x').pathname);
    const file = path.join(dir, name.endsWith('/') ? `${name}index.html` : name);
    try {
      const body = files[name] ?? readFileSync(file);
      if (serve(name, res, body)) return;
      res.writeHead(200, { 'content-type': TYPES[path.extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-store' }).end(body);
    } catch {
      missing.add(name);
      res.writeHead(404).end('no');
    }
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const hardware = process.env.GPU === 'hw' ? ['--use-angle=vulkan', '--enable-features=Vulkan'] : [];
  const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', ...hardware, ...args], env: browserEnv() });
  const page = await browser.newPage({ viewport: { width, height } });
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && !/404/.test(m.text()) && errors.push(m.text()));
  for (const script of [present, ...init]) await page.addInitScript(script);
  await page.goto(`http://127.0.0.1:${server.address().port}/`);
  return {
    page,
    errors,
    missing,
    text: (id) => page.evaluate((i) => document.getElementById(i)?.textContent ?? '', id),
    // The pixels of the last frame of the canvas: `at(x, y)` gives [r, g, b, a] in device pixels.
    async pixels() {
      const { width: w, height: h, hex } = await page.evaluate(() => window.boinkPixels());
      const bytes = Buffer.from(hex, 'hex');
      const swap = (await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat())) === 'bgra8unorm';
      if (swap) for (let i = 0; i < bytes.length; i += 4) [bytes[i], bytes[i + 2]] = [bytes[i + 2], bytes[i]];
      return { width: w, height: h, bytes, at: (x, y) => [...bytes.subarray(4 * (y * w + x), 4 * (y * w + x) + 4)] };
    },
    // A picture of the page. The headless browser does not show a WebGPU canvas, so a copy of
    // its last frame lies over it for the time of the picture.
    async shot(file) {
      const { width: w, height: h, bytes } = await this.pixels();
      await page.evaluate(
        ({ w, h, data }) => {
          const from = document.querySelector('canvas[data-gpu]');
          const copy = document.createElement('canvas');
          [copy.id, copy.width, copy.height] = ['boink-shot', w, h];
          const raw = Uint8ClampedArray.from(atob(data), (c) => c.charCodeAt(0));
          for (let i = 3; i < raw.length; i += 4) raw[i] = 255;
          copy.getContext('2d').putImageData(new ImageData(raw, w, h), 0, 0);
          const box = from.getBoundingClientRect();
          copy.style.cssText = `position:absolute;left:${box.left + scrollX}px;top:${box.top + scrollY}px;width:${box.width}px;height:${box.height}px;pointer-events:none`;
          from.after(copy);
        },
        { w, h, data: bytes.toString('base64') },
      );
      writeFileSync(file, await page.screenshot());
      await page.evaluate(() => document.getElementById('boink-shot').remove());
    },
    async close() {
      await browser.close();
      server.close();
    },
  };
}
