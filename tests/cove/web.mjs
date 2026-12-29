// The 3D picture of `Kit` in headless Chromium with WebGPU (SwiftShader), in `Hdr` and in
// `Direct`. Run by tests/cove/run.sh:
//   node web.mjs <checkout> <scene.wasm> <dist of examples/cove>
// Checks of the scene (app.roc): a red box throws a shadow on the green floor, a sprite is before,
// behind or over a prop as its place and its phase say, and the picture follows a new size.
// Checks of cove: the packs load, the knight runs through three coins, and with a run, a strike
// and a jump no turn has more than 8 allocations. The game starts with the small levels of its
// textures, also when the file of the large ones is missing, asks for that file again, and brings
// the large levels in with small steps. Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';

const [boink, scene, dist] = process.argv.slice(2).map((p) => path.resolve(p));
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
const www = path.join(boink, 'platforms/web/www');
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};

const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' };
const serve = async (read) => {
  const server = http.createServer((req, res) => {
    const { pathname } = new URL(req.url, 'http://x');
    const file = pathname === '/' ? '/index.html' : path.posix.normalize(pathname);
    try {
      const body = read(file);
      res.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-store' }).end(body);
    } catch {
      res.writeHead(404).end('no');
    }
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  return { server, url: `http://127.0.0.1:${server.address().port}/` };
};
// The flags of the page that is open now.
let flags = '';
const scenes = await serve((p) => {
  if (p === '/index.html') return readFileSync(path.join(www, 'index.html'), 'utf8').replace("flags: ''", `flags: '${flags}'`);
  return readFileSync(p === '/app.wasm' ? scene : path.join(www, p));
});
// The requests for the files of the large levels, and whether the server has them.
const large = { asked: 0, missing: false };
const coves = await serve((p) => {
  if (p.endsWith('.tex')) {
    large.asked++;
    if (large.missing) throw new Error('missing');
  }
  const body = readFileSync(path.join(dist, p));
  return p.endsWith('/boot.js') ? body.toString().replace(/flags: ?(''|"")/, `flags:'${flags}'`) : body;
});

const until = async (probe, ms = 60000) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 50))) if (await probe()) return true;
  return false;
};

// An init script: the allocations of each turn. A frame waits for the GPU, as with a real canvas,
// so the queue of the slow adapter does not grow.
function probe() {
  const p = (window.probe = { turns: 0, allocs: [] });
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
  const real = WebAssembly.instantiate;
  const wrap = (r) => {
    const x = (r.instance ?? r).exports;
    if (!x.frame) return r;
    const frame = (v) => {
      const out = x.frame(v);
      if (v > 1) p.turns++, p.allocs.push(x.stat_allocs?.() ?? -1);
      return out;
    };
    const instance = { exports: { ...x, frame } };
    return r.instance ? { module: r.module, instance } : instance;
  };
  WebAssembly.instantiate = async (m, i) => wrap(await real(m, i));
  const streaming = WebAssembly.instantiateStreaming;
  WebAssembly.instantiateStreaming = async (m, i) => wrap(await streaming(m, i));
}

const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
const open = async (url, width) => {
  const errors = [];
  const page = await browser.newPage({ viewport: { width, height: 500 } });
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(`${m.text()} ${m.location().url}`));
  await page.addInitScript(present);
  await page.addInitScript(probe);
  await page.goto(url);
  return { page, errors };
};
const textIn = (page, id) => page.evaluate((i) => document.getElementById(i)?.textContent ?? '', id);
const turns = (page) => page.evaluate(() => window.probe.turns);
const wait = async (page, n) => {
  const to = (await turns(page)) + n;
  return until(async () => (await turns(page)) >= to);
};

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
const places = {
  floor: at(-0.8, 0, -3),
  box: at(2.5, 3, -0.7),
  // The sun is at (0.6, 0.8, 0), so the shadow of height 3 is 2.25 to the side.
  shadow: at(0.25, 0, 0),
  front: at(-3, 1, -1.7),
  prop: at(-2.2, 0.4, -1),
  behind: at(-3, 0.6, 2.5),
  over: at(-3, 1.6, 0.5),
};

const look = async (page) => {
  const pixels = await page.evaluate((l) => window.boinkPresented(l), Object.values(places));
  const bgra = await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm');
  return Object.fromEntries(Object.keys(places).map((k, i) => [k, bgra ? [pixels[i][2], pixels[i][1], pixels[i][0]] : pixels[i].slice(0, 3)]));
};
const judge = (name, p) => {
  const [r, g, b] = [(c) => c[0], (c) => c[1], (c) => c[2]];
  const say = (k) => `${name}: ${k} ${JSON.stringify(p[k])}`;
  check(g(p.floor) > 100 && g(p.floor) > 1.8 * r(p.floor) && g(p.floor) > 1.8 * b(p.floor), `${say('floor')} is green`);
  check(r(p.box) > 80 && r(p.box) > 2 * g(p.box) && r(p.box) > 2 * b(p.box), `${say('box')} is red`);
  check(g(p.shadow) > 1.5 * r(p.shadow) && g(p.shadow) < 0.75 * g(p.floor), `${say('shadow')} is a darker green`);
  check(b(p.front) > 100 && b(p.front) > 1.5 * r(p.front), `${say('front')}: a sprite before the prop is blue`);
  check(Math.max(...p.prop) < 1.25 * Math.min(...p.prop), `${say('prop')} is grey`);
  check(Math.max(...p.behind) < 1.25 * Math.min(...p.behind), `${say('behind')}: the prop hides the sprite behind it`);
  check(r(p.over) > 100 && r(p.over) > 2 * g(p.over) && b(p.over) > 2 * g(p.over), `${say('over')}: a mark in \`Over\` is purple`);
};

for (flags of ['', 'light']) {
  const name = flags === '' ? 'Hdr' : 'Direct';
  {
    const { page, errors } = await open(scenes.url, 640);
    check(await until(async () => (await textIn(page, 'status')) === 'ready'), `${name}: the scene starts`);
    await wait(page, 5);
    check(await until(() => page.evaluate(() => window.boinkFrames?.length > 0)), `${name}: the first picture`);
    judge(name, await look(page));
    const size = () => page.evaluate(() => (({ width, height }) => [width, height])(document.querySelector('canvas')));
    const [before] = await size();
    await page.setViewportSize({ width: 900, height: 600 });
    check(await until(async () => (await size())[0] > before + 200), `${name}: the canvas grows (${before} to ${(await size())[0]})`);
    await wait(page, 5);
    judge(`${name}, resized`, await look(page));
    check(errors.length === 0, `${name}: no error in the scene (${errors.slice(0, 3).join('; ')})`);
    await page.close();
  }
  {
    const { page, errors } = await open(coves.url, 360);
    check(await until(async () => (await textIn(page, 'status')) === 'ready'), `${name}: cove loads (status "${await textIn(page, 'status')}")`);
    await page.focus('canvas');
    // The first turns bring the level in and fill the lists.
    await wait(page, 30);
    await page.evaluate(() => (window.probe.allocs = []));
    await page.keyboard.down('KeyA');
    check(await until(async () => (await textIn(page, 'loot')) === 'coins 3'), `${name}: the knight takes three coins ("${await textIn(page, 'loot')}")`);
    await page.keyboard.press('KeyF', { delay: 300 });
    await page.keyboard.press('Space', { delay: 300 });
    await page.keyboard.up('KeyA');
    await wait(page, 30);
    const allocs = await page.evaluate(() => window.probe.allocs);
    check(allocs.length >= 30 && Math.min(...allocs) >= 0 && Math.max(...allocs) <= 8, `${name}: at most 8 allocations in ${allocs.length} turns of cove (${Math.min(...allocs)} to ${Math.max(...allocs)})`);
    check(errors.length === 0, `${name}: no error in cove (${errors.slice(0, 3).join('; ')})`);
    await page.close();
  }
}
flags = '';
large.missing = true;
large.asked = 0;
{
  const { page, errors } = await open(coves.url, 360);
  // The finest level that each sampler reads, in the order of the calls.
  await page.addInitScript(() => {
    const seen = (window.seen = { limits: [] });
    const sampler = GPUDevice.prototype.createSampler;
    GPUDevice.prototype.createSampler = function (d) {
      if (d?.lodMinClamp !== undefined) seen.limits.push(d.lodMinClamp);
      return sampler.call(this, d);
    };
  });
  await page.reload();
  // The page shows the fault of a game that runs in place of `ready`.
  check(await until(async () => /^[^ ]+\.tex: not found/.test(await textIn(page, 'status'))), `cove starts without its large levels (status "${await textIn(page, 'status')}")`);
  check(await until(() => large.asked >= 2), `it asks for them again (${large.asked} requests)`);
  const limits = () => page.evaluate(() => window.seen.limits.filter((n) => n > 0));
  const first = await limits();
  check(first.length > 0 && first.every((n) => Number.isInteger(n)), `the samplers stay off the missing levels (${first})`);
  large.missing = false;
  // Each set of maps ends one step above 0, and then takes the sampler of the whole texture.
  const ends = async () => (await limits()).slice(first.length);
  check(await until(async () => (await ends()).length > 0), 'the large levels come');
  await wait(page, 60);
  check(await until(async () => (await textIn(page, 'status')) === 'ready'), `the fault goes away (status "${await textIn(page, 'status')}")`);
  const steps = await ends();
  const most = Math.max(...first);
  check(steps.every((n) => n < most) && Math.min(...steps) <= most / 8 && new Set(steps).size >= 7, `they come in small steps (${[...new Set(steps)]})`);
  check(errors.length > 0 && errors.every((e) => e.includes('404') && e.includes('.tex')), `no error but the missing files (${errors.slice(0, 3).join('; ')})`);
  await page.close();
}
await browser.close();
scenes.server.close();
coves.server.close();
console.log(fails === 0 ? 'cove: all checks passed' : `cove: ${fails} checks failed`);
process.exit(fails === 0 ? 0 : 1);
