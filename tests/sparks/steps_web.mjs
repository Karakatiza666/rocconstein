// Several steps in one turn, in headless Chromium on the web host of roc-boink. Run by
// tests/sparks/run.sh:
//   node steps_web.mjs <roc-boink checkout> <app.wasm of examples/sparks>
// The clock of the page stands still until the sparks are loaded. It then gives 1, 4 or 5 fixed steps
// to each turn. After STEPS steps every storage buffer of the GPU has the same words in the
// three runs, and all sparks of the bursts are there. GPU=hw uses the GPU of the machine.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
const [boink, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
// Of run.sh: the sparks of a burst and the slots. No spark dies in STEPS steps.
const BURST = 8, SLOTS = 2048, STEPS = 60;
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
const dir = path.join(boink, 'platforms/web/www');
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const file = p === '/' ? path.join(dir, 'index.html') : p === '/app.wasm' ? wasm : path.join(dir, path.basename(p));
  try {
    res.writeHead(200, { 'content-type': { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' }[path.extname(file)] ?? 'text/html' }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

// In the page: the clock, the storage buffers, and whether the sparks are drawn.
function clock({ each, steps, slots }) {
  const c = (window.clock = { buffers: [], device: null, now: 0n, ran: 0, turns: 0, run: false, drawn: false });
  const create = GPUDevice.prototype.createBuffer;
  GPUDevice.prototype.createBuffer = function (desc) {
    const storage = desc.usage & GPUBufferUsage.STORAGE;
    const buffer = create.call(this, storage ? { ...desc, usage: desc.usage | GPUBufferUsage.COPY_SRC } : desc);
    if (storage) c.buffers.push(buffer);
    c.device = this;
    return buffer;
  };
  // A frame waits for the GPU: SwiftShader draws slower than the page asks, and the reads of
  // `words` would wait for minutes.
  const raf = window.requestAnimationFrame.bind(window);
  window.requestAnimationFrame = (f) => {
    if (!c.device) return raf(f);
    c.device.queue.onSubmittedWorkDone().then(() => raf(f));
    return 0;
  };
  const real = WebAssembly.instantiate;
  WebAssembly.instantiate = async (m, imports) => {
    const r = await real(m, imports);
    if (!(r instanceof WebAssembly.Instance)) return r;
    const x = r.exports;
    const frame = (v) => {
      if (v <= 1) return x.frame(v);
      const fixed = new DataView(x.memory.buffer, new Uint32Array(x.memory.buffer, v, 1)[0], 56);
      // Word 13 is not 0 in an arrival turn, which runs no step.
      const vsync = fixed.getUint32(52, true) === 0;
      c.now ||= fixed.getBigUint64(16, true);
      if (c.run && vsync && c.ran < steps) {
        c.now += 16666667n * BigInt(each);
        c.ran += each;
        c.turns++;
      }
      fixed.setBigUint64(16, c.now, true);
      const out = x.frame(v);
      const [at, len] = new Uint32Array(x.memory.buffer, out, 2);
      const w = new Uint32Array(x.memory.buffer, at, len / 4);
      for (let i = 1; i < w.length; ) {
        const n = w[i] >>> 16;
        // Draw: 4 vertices for each slot.
        if (n && (w[i] & 0xffff) === 0x107 && w[i + 1] === 4 && w[i + 2] === slots) c.drawn = true;
        i += n || w[i + 1];
      }
      return out;
    };
    return { exports: { ...x, frame } };
  };
}

// The words of each storage buffer once all steps ran.
async function words() {
  const c = window.clock;
  const e = c.device.createCommandEncoder();
  const reads = c.buffers.map((b) => {
    const to = c.device.createBuffer({ size: b.size, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST });
    e.copyBufferToBuffer(b, 0, to, 0, b.size);
    return to;
  });
  c.device.queue.submit([e.finish()]);
  const out = [];
  for (const to of reads) {
    await to.mapAsync(GPUMapMode.READ);
    out.push([...new Uint32Array(to.getMappedRange())]);
    to.destroy();
  }
  return { turns: c.turns, out };
}

const hardware = process.env.GPU === 'hw';
const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', ...(hardware ? ['--use-angle=vulkan', '--enable-features=Vulkan'] : [])], env: browserEnv() });
async function run(each) {
  const page = await browser.newPage({ viewport: { width: 820, height: 700 } });
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  if (!hardware) await page.addInitScript(present);
  await page.addInitScript(clock, { each, steps: STEPS, slots: SLOTS });
  await page.goto(`http://127.0.0.1:${server.address().port}/`);
  const wait = { timeout: 300000, polling: 50 };
  await page.waitForFunction(() => window.clock.drawn, null, wait);
  await page.evaluate(() => { window.clock.run = true; });
  await page.waitForFunction((n) => window.clock.ran >= n, STEPS, wait);
  // Turns with no step follow, so that all runs end with the same picture.
  await page.evaluate(async () => { for (let i = 0; i < 3; i++) await new Promise(requestAnimationFrame); });
  const got = await page.evaluate(words);
  check(errors.length === 0, `${each} steps a turn: no page error (${errors.slice(0, 3).join('; ')})`);
  await page.close();
  return got;
}
const life = new Float32Array(1);
const live = (list) => list.filter((w, i) => i % 8 === 0 && ((new Uint32Array(life.buffer)[0] = w), life[0] > 0)).length;
const one = await run(1);
check(one.turns === STEPS, `1 step a turn: ${one.turns} turns`);
const full = one.out.filter((b) => b.length === 8 * SLOTS && live(b) === BURST * STEPS).length;
check(full >= 2, `${full} buffers have the ${BURST * STEPS} sparks of ${STEPS} bursts`);
for (const each of [4, 5]) {
  const many = await run(each);
  check(many.turns === STEPS / each, `${each} steps a turn: ${many.turns} turns`);
  const differ = one.out.map((b, i) => b.filter((w, j) => w !== many.out[i]?.[j]).length);
  check(many.out.length === one.out.length && differ.every((n) => n === 0), `${each} steps a turn: the buffers of the GPU are those of 1 step a turn (words that differ, by buffer: ${differ.join(' ')})`);
}
await browser.close();
server.close();
console.log(fails ? `sparks steps: ${fails} checks failed` : 'sparks steps: all checks passed');
process.exit(fails ? 1 : 0);
