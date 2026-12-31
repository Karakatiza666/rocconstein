// Saves of a texture of cove under `boink dev`, in headless Chromium. Run by tests/cove/dev.sh:
//   node dev.mjs <checkout> <roc> <copy of examples/cove>
//
// | Save | Checks |
// | --- | --- |
// | a texture of 256, then of 1024 texels | no frame shows a box, only the layers that change are encoded, the new sheets take the place of the old ones |
// | half of the file | the page shows the report, and the picture stays |
// | the whole file again, other texels | the report goes, no build, and the new sheets take the place of the old ones |
// | half of the file, and the bytes of before | the report goes with no new file |
// No save loads the page again or starts a build. A box of a model has 12 triangles, so a frame with fewer
// triangles than usual has boxes. The times are for the reader, and no check. Exit 1 on a failed check.
import { execFileSync, spawn } from 'node:child_process';
import { copyFileSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { loadavg } from 'node:os';
import path from 'node:path';

const [boink, roc, app] = process.argv.slice(2).map((p) => path.resolve(p));
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { chromium } = await import(process.env.PW);
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const until = async (probe, ms) => {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(20)) if (await probe()) return true;
  return false;
};

const glb = path.join(app, 'art/props/kit.glb');
const made = Object.fromEntries([['first', 256, 1], ['large', 1024, 2], ['mended', 256, 3]].map(([name, side, seed]) => {
  const file = path.join(app, `${name}.tmp`);
  execFileSync('python3', ['-I', path.join(import.meta.dirname, 'texture.py'), glb, file, side, seed]);
  return [name, readFileSync(file)];
}));

let log = '';
const port = 8900 + (process.pid % 90);
const dev = spawn(path.join(boink, 'zig-out/bin/boink'), ['dev', `--roc=${roc}`, `--port=${port}`, '--max-seconds=800', path.join(app, 'app.roc')], { cwd: path.join(app, '../..') });
for (const out of [dev.stdout, dev.stderr]) out.on('data', (d) => { log += d; });
const started = await until(() => /build 1 (ok|failed)/.test(log), 600000);
if (!started || !/build 1 ok/.test(log)) {
  console.log(log);
  dev.kill('SIGTERM');
  process.exit(1);
}

const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', '--use-angle=vulkan', '--enable-features=Vulkan', '--ignore-gpu-blocklist'], env: browserEnv() });
const page = await browser.newPage({ viewport: { width: 1280, height: 720 } });
let loads = 0;
page.on('framenavigated', () => loads++);
const asked = [];
page.on('requestfinished', (r) => asked.push(r.url().split('/').pop()));
await page.addInitScript(() => {
  const p = GPURenderPassEncoder.prototype;
  const draw = p.drawIndexed;
  let triangles = 0;
  window.seen = [];
  p.drawIndexed = function (count, instances = 1, ...rest) {
    triangles += (count / 3) * instances;
    return draw.call(this, count, instances, ...rest);
  };
  // The old sheets go when the new ones are in the picture.
  window.gone = 0;
  const destroy = GPUTexture.prototype.destroy;
  GPUTexture.prototype.destroy = function () {
    if (this.depthOrArrayLayers > 1) window.gone++;
    return destroy.call(this);
  };
  const frame = requestAnimationFrame;
  const tick = () => {
    window.seen.push([Date.now(), triangles]);
    triangles = 0;
    frame(tick);
  };
  frame(tick);
});
await page.goto(`http://127.0.0.1:${port}/`);
const ready = await until(() => page.evaluate(() => document.querySelector('#status')?.textContent === 'ready' && window.seen.length > 200), 120000);
check(ready, 'the game starts');
await sleep(4000);

const ops = () => readdirSync(path.join(app, '.boink/plugin-ops')).length;
const report = () => page.evaluate(() => document.querySelector('#boink-dev-overlay')?.textContent.includes('kit.glb') ?? false);
/// Save `bytes`, wait for `done`, and give what the page did until 1.5 s after it.
const save = async (name, bytes, done) => {
  await page.evaluate(() => { window.seen = []; window.gone = 0; });
  asked.length = 0;
  const before = { ops: ops(), loads, log: log.length };
  const from = Date.now();
  writeFileSync(glb, bytes);
  const ok = await until(done, 60000);
  const ms = Date.now() - from;
  await sleep(1500);
  const frames = await page.evaluate(() => window.seen);
  const usual = frames[0][1];
  const text = log.slice(before.log);
  const boxes = frames.filter(([, n]) => n < usual * 0.98).length;
  console.log(`     ${name}: ${ms} ms, ${text.match(/in \d+ ms/)?.[0]} for the files, load ${loadavg()[0].toFixed(0)}, ${frames.length} frames, ${usual} triangles, ${boxes} frames with boxes`);
  check(ok, `${name}: done`);
  check(usual > 1000 && boxes === 0, `${name}: no frame with boxes`);
  check(loads === before.loads && !/build \d+ /.test(text), `${name}: no build and no page load`);
  return { ops: ops() - before.ops, text };
};
const swapped = () => page.evaluate(() => window.gone > 0);

// Each layer of a sheet has the same size, so a larger texture makes the 3 layers of its sheet larger.
for (const [name, count] of [['first', 1], ['large', 3]]) {
  const r = await save(name, made[name], swapped);
  check(r.ops === count, `${name}: only the layers that change are encoded (${r.ops} of ${count})`);
  check(asked.every((f) => !/^(knight|sounds)[-.]/.test(f)), `${name}: no file of another pack is read (${asked.join(' ')})`);
}
const half = made.first.subarray(0, made.first.length >> 1);
await save('half', half, report);
await save('mended', made.mended, async () => (await swapped()) && !(await report()));
await save('half again', half, report);
await save('back', made.mended, async () => !(await report()));

await browser.close();
dev.kill('SIGTERM');
if (fails) console.log(log);
console.log(fails ? `cove-dev: ${fails} failed` : 'cove-dev: pass');
process.exit(fails ? 1 : 0);
