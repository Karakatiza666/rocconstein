// tests/areas/road in headless Chromium with WebGPU (SwiftShader): the picture against
// golden/web.png. Run by run.sh: node road_web.mjs <roc-boink checkout> <dist folder> <out.png>
import http from 'node:http';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { deflateSync, crc32 } from 'node:zlib';
import { pace } from '../../pace.mjs';

const [boink, dist, shot] = process.argv.slice(2, 5).map((f) => path.resolve(f));
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);

const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const file = path.join(dist, path.normalize(p === '/' ? '/index.html' : p));
  try {
    res.writeHead(200, { 'content-type': { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.svg': 'image/svg+xml' }[path.extname(file)] ?? 'application/octet-stream' }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
const page = await browser.newPage({ viewport: { width: 980, height: 400 } });
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => (m.type() === 'error' || /CommandInvalid|PassInvalid/.test(m.text())) && errors.push(m.text()));
await page.addInitScript(present);
await page.addInitScript(pace);
await page.goto(`http://127.0.0.1:${server.address().port}/`);
// Until the floor is made, the picture is black.
const bgra = await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm');
let px = null;
for (const end = Date.now() + 600000; Date.now() < end; ) {
  const got = await page.evaluate(() => window.boinkPixels?.()).catch(() => null);
  if (got) {
    const data = Buffer.from(got.hex, 'hex');
    if (data[(got.width * (got.height >> 1) + 20) * 4 + 1] > 40) {
      px = { width: got.width, height: got.height, data };
      break;
    }
  }
  await new Promise((r) => setTimeout(r, 500));
}
if (px) {
  const rows = Buffer.alloc((px.width * 4 + 1) * px.height);
  for (let y = 0; y < px.height; y++)
    for (let x = 0; x < px.width; x++)
      for (let c = 0; c < 4; c++) rows[y * (px.width * 4 + 1) + 1 + x * 4 + c] = px.data[(y * px.width + x) * 4 + (bgra && c < 3 ? 2 - c : c)];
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
  head.set([8, 6, 0, 0, 0], 8);
  writeFileSync(shot, Buffer.concat([Buffer.from('\x89PNG\r\n\x1a\n', 'latin1'), part('IHDR', head), part('IDAT', deflateSync(rows)), part('IEND', Buffer.alloc(0))]));
}
console.log(px && errors.length === 0 ? 'PASS the road is drawn' : `FAIL the road is not drawn ${errors.slice(0, 3).join(' | ')}`);
await browser.close();
server.close();
process.exit(px && errors.length === 0 ? 0 : 1);
