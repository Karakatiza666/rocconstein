// The town in headless Chromium with WebGPU. SwiftShader draws, or with GPU=hw the Vulkan device
// of the machine, and then the frame rate counts.
//   node web.mjs <dist of walls.roc> <dist of app.roc> <folder for pictures>
// run.sh sets BOINK and PW and builds both.
import path from 'node:path';
import { check, failed, open, until, sleep } from '../../../tests/dots/page.mjs';

const [walls, town, shots] = process.argv.slice(2).map((p) => path.resolve(p));
const hw = process.env.GPU === 'hw';

// The allocations of each turn. A frame waits for the GPU, as with a real canvas, so the queue
// of a slow adapter does not grow.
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
  const real = WebAssembly.instantiate;
  WebAssembly.instantiate = async (m, i) => wrap(await real(m, i));
  const streaming = WebAssembly.instantiateStreaming;
  WebAssembly.instantiateStreaming = async (m, i) => wrap(await streaming(m, i));
}

// The pixels of rectangles of one frame that `kinds` take: for each their count, the middle of
// their columns, and the first and the last column. The page reads only these pixels, since a
// whole frame takes seconds to carry from SwiftShader.
async function read(page, size, rects, kinds) {
  const spots = rects.map(([left, top, right, bottom]) => {
    const out = [];
    for (let y = Math.max(0, Math.floor(top)); y < Math.min(size.height, bottom); y++) {
      for (let x = Math.max(0, Math.floor(left)); x < Math.min(size.width, right); x++) out.push([x, y]);
    }
    return out;
  });
  const all = spots.flat();
  const pixels = await page.evaluate((at) => window.boinkPresented(at), all.map(([x, y]) => [(x + 0.5) / size.width, (y + 0.5) / size.height]));
  const swap = (await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat())) === 'bgra8unorm';
  let next = 0;
  return spots.map((list, i) => {
    let [count, sum, first, last] = [0, 0, Infinity, -Infinity];
    for (const [x] of list) {
      const [r, g, b] = pixels[next++];
      if (!(swap ? kinds[i](b, g, r) : kinds[i](r, g, b))) continue;
      count++;
      sum += x + 0.5;
      first = Math.min(first, x);
      last = Math.max(last, x + 1);
    }
    return { count, middle: sum / count, first, last };
  });
}
const white = (r, g, b) => Math.min(r, g, b) > 140;
const red = (r, g, b) => r > 90 && r > 2 * g && r > 2 * b;
const green = (r, g, b) => g > 60 && g > 1.3 * r && g > 1.3 * b;

// Where a point of the world is in the picture of walls.roc: its camera is at (0, 2, -8) and
// looks at (0, 1.5, 0), with 60 degrees from the top to the bottom. +x is to the left.
const at = ({ width, height }, x, y, z) => {
  const far = Math.hypot(0.5, 8);
  const [dy, dz] = [y - 2, z + 8];
  const depth = (-0.5 * dy + 8 * dz) / far;
  const up = (8 * dy + 0.5 * dz) / far;
  const focal = height / 2 / Math.tan(Math.PI / 6);
  return [width / 2 - (x / depth) * focal, height / 2 - (up / depth) * focal];
};
// The rectangle of a name of 0.35 units whose anchor is at the point.
const around = (picture, x, y, z) => {
  const [left, top] = at(picture, x + 1.3, y + 0.34, z);
  const [right, bottom] = at(picture, x - 1.3, y - 0.12, z);
  return [left, top, right, bottom];
};

{
  const app = await open(walls, { width: 800, height: 600, init: [probe] });
  check(await until(async () => (await app.text('status')) === 'ready'), `walls: the scene starts ("${await app.text('status')}")`);
  await sleep(1500);
  const size = await app.page.evaluate(() => (({ width, height }) => ({ width, height }))(document.querySelector('canvas')));
  const here = around(size, 3.2, 2.3, 1);
  const [hidden, wall, open_] = await read(app.page, size, [here, here, around(size, -3.2, 2.3, 1)], [white, green, white]);
  check(open_.count > 80, `a name with no wall before it shows (${open_.count} pixels)`);
  check(hidden.count === 0 && wall.count > 500, `a wall before a name hides it (${hidden.count} white pixels, ${wall.count} of the wall)`);

  // A name must stay above its walker: the way from the middle of the body to the middle of the
  // name is the same in every frame.
  const ways = [];
  const places = [];
  const [, feet] = at(size, 0, -0.6, 0);
  const [, neck] = at(size, 0, 0.6, 0);
  const [left] = at(size, 2.2, 0, 0);
  const [right] = at(size, -2.2, 0, 0);
  const [, high] = at(size, 0, 1.45, 0);
  const [, low] = at(size, 0, 0.85, 0);
  for (let i = 0; i < 24; i++) {
    const [body, name] = await read(app.page, size, [[left, neck - 6, right, feet + 6], [left - 30, high, right + 30, low]], [red, white]);
    ways.push(name.middle - body.middle);
    places.push(body.middle);
    await sleep(90);
  }
  const spread = Math.max(...ways) - Math.min(...ways);
  const moved = Math.max(...places) - Math.min(...places);
  check(moved > 20 && spread <= 1.5, `the name stays over the walker: it moved ${moved.toFixed(1)} px, the name ${spread.toFixed(2)} px against it`);

  // The words on the screen are as wide as the canvas of the browser draws them, with its
  // kerning on. The canvas of the page is at 1 device pixel for a CSS pixel.
  const lines = [['AVATAR Tova', 40], ['Walter Watson', 80], ['سارة', 120], ['अनया', 160]];
  const wanted = await app.page.evaluate((texts) => {
    const c = document.createElement('canvas').getContext('2d');
    c.font = '700 32px Liberation Sans, DejaVu Sans, FreeSans, sans-serif';
    return texts.map((t) => Object.fromEntries(['normal', 'none'].map((kerning) => {
      c.fontKerning = kerning;
      c.direction = /[\u0590-\u08ff]/.test(t) ? 'rtl' : 'ltr';
      c.textAlign = 'left';
      const m = c.measureText(t);
      return [kerning, m.actualBoundingBoxLeft + m.actualBoundingBoxRight];
    })));
  }, lines.map(([t]) => t));
  const inks = await read(app.page, size, lines.map(([, baseline]) => [0, baseline - 30, 320, baseline + 9]), lines.map(() => white));
  lines.forEach(([text], i) => {
    const ink = inks[i];
    const got = ink.last - ink.first;
    const { normal, none } = wanted[i];
    check(Math.abs(got - normal) <= 3, `"${text}" is ${got} px wide, the canvas has ${normal.toFixed(1)} with kerning and ${none.toFixed(1)} without`);
  });
  await app.shot(path.join(shots, 'walls.png'));
  check(app.errors.length === 0, `walls: no error (${app.errors.slice(0, 3).join('; ')})`);
  await app.close();
}

{
  const app = await open(town, { width: 1304, height: 900, init: [probe] });
  check(await until(async () => (await app.text('status')) === 'ready', 90000), `town: it starts ("${await app.text('status')}")`);
  await sleep(2000);
  await app.shot(path.join(shots, 'town-start.png'));
  // Names lie in the picture: their glyphs are white, and nothing else of the town is.
  const size = await app.page.evaluate(() => (({ width, height }) => ({ width, height }))(document.querySelector('canvas')));
  const [all] = await read(app.page, size, [[0, 0, size.width, size.height]], [(r, g, b) => Math.min(r, g, b) > 200]);
  check(all.count > 500, `town: names show (${all.count} white pixels)`);
  await app.page.evaluate(() => ((window.probe.allocs = []), (window.boinkFrames = [])));
  const from = Date.now();
  await sleep(10000);
  const seconds = (Date.now() - from) / 1000;
  const { allocs, frames } = await app.page.evaluate(() => ({ allocs: window.probe.allocs, frames: window.boinkFrames.length }));
  const line = `town with 200 names: ${(frames / seconds).toFixed(1)} frames a second, ${allocs.length} turns with ${Math.min(...allocs)} to ${Math.max(...allocs)} allocations`;
  if (hw) check(frames / seconds > 58, line);
  else console.log(`     ${line}`);
  check(allocs.length > 10 && Math.min(...allocs) >= 0 && Math.max(...allocs) <= 8, `town: at most 8 allocations in a turn (${Math.max(...allocs)})`);

  // Up the middle street for 3 seconds of the game, to where the guard passes. It calls once and
  // follows. A frame takes at most 4 steps, so a slow adapter needs frames and not seconds. It can
  // miss the guard the first time, and the guard comes back after 40 seconds of the game.
  await app.page.focus('canvas');
  const first = await app.page.evaluate(() => window.probe.turns);
  await app.page.keyboard.down('KeyW');
  if (hw) await sleep(3000);
  else await until(async () => (await app.page.evaluate(() => window.probe.turns)) >= first + 45, 90000);
  await app.page.keyboard.up('KeyW');
  check(await until(async () => (await app.text('halts')) === 'halted 1 times', hw ? 60000 : 480000), `the guard sees the player and calls ("${await app.text('halts')}")`);
  await sleep(1500);
  await app.shot(path.join(shots, 'town-guard.png'));
  check(app.errors.length === 0, `town: no error (${app.errors.slice(0, 3).join('; ')})`);
  await app.close();
}
console.log(failed() === 0 ? 'town: all checks passed' : `town: ${failed()} checks failed`);
process.exit(failed() === 0 ? 0 : 1);
