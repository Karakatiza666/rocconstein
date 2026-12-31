// The match of examples/prophunt3d over a real relay, with players on slow lines: two pages in headless
// Chromium, and with DVUI=PROGRAM a third player in an app for the desktop (no window).
// Usage: node tests/prophunt3d/match.mjs RELAY DIST [SECONDS]. DELAY=50 and JITTER=50 are the milliseconds
// of one direction between a player and the relay. SHOTS=<folder> keeps a picture.
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { slowLine } from '../herd/slow_line.mjs';

const { browserEnv } = await import(path.join(process.env.BOINK, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(process.env.BOINK, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
const [relayProgram, dist, seconds = '20'] = process.argv.slice(2);
const [DELAY, JITTER] = [Number(process.env.DELAY ?? 50), Number(process.env.JITTER ?? 50)];
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};

const relay = spawn(relayProgram, ['--port', '0', '--site', dist], { stdio: ['ignore', 'pipe', 'inherit'] });
const port = await new Promise((done, no) => {
  let text = '';
  relay.stdout.on('data', (b) => {
    text += b;
    const m = /http:\/\/localhost:(\d+)\//.exec(text);
    if (m) done(Number(m[1]));
  });
  relay.on('exit', (code) => no(new Error(`the relay ended with ${code}`)));
});
const browsers = [];
const lines = [];
const line = async () => {
  const l = await slowLine(port, () => DELAY + Math.random() * JITTER);
  lines.push(l);
  return l;
};

// The stand-in for a canvas on the screen does not wait for the GPU. Without this, a slow machine gets more
// and more frames that wait, and a read of the picture comes minutes late.
const paced = () => {
  let waits = 0;
  const { submit } = GPUQueue.prototype;
  GPUQueue.prototype.submit = function (...a) {
    submit.apply(this, a);
    waits++;
    this.onSubmittedWorkDone().then(() => waits--);
  };
  const next = window.requestAnimationFrame.bind(window);
  window.requestAnimationFrame = (f) => {
    const go = (t) => (waits > 4 ? next(go) : f(t));
    return next(go);
  };
};

// A page in the background of a browser would stand still, so each player has a browser.
class Player {
  static async open(name) {
    const p = new Player();
    p.name = name;
    p.line = await line();
    const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', '--autoplay-policy=no-user-gesture-required'], env: browserEnv() });
    browsers.push(browser);
    p.page = await browser.newPage({ viewport: { width: 480, height: 600 } });
    p.errors = [];
    p.page.on('pageerror', (e) => p.errors.push(e.message));
    p.page.on('console', (m) => m.type() === 'error' && p.errors.push(m.text()));
    await p.page.addInitScript(present);
    await p.page.addInitScript(paced);
    await p.page.goto(`http://127.0.0.1:${p.line.port}/`);
    if (!(await p.shows('#make', '', 120000))) throw new Error(`${name}: the page does not start: ${await p.text('#status')} ${p.errors}`);
    await p.page.fill('#name', name);
    return p;
  }

  text = async (at) => (await this.page.locator(at).count()) ? this.page.locator(at).first().innerText() : null;

  async shows(at, what, ms = 20000) {
    for (const end = Date.now() + ms; Date.now() < end; await sleep(100)) if ((await this.text(at))?.includes(what)) return true;
    return false;
  }

  // The colours, in steps of 16, that fill at least 1 % of the picture.
  colours = () =>
    this.page.evaluate(async () => {
      const { hex, width, height } = await window.boinkPixels();
      const count = new Map();
      for (let i = 0; i < hex.length; i += 8) {
        const colour = hex[i] + hex[i + 2] + hex[i + 4];
        count.set(colour, (count.get(colour) ?? 0) + 1);
      }
      return [...count.values()].filter((n) => n >= (width * height) / 100).length;
    });

  // A screenshot has nothing at the place of a WebGPU canvas, so a picture of the pixels goes over it.
  async picture(file) {
    await this.page.evaluate(async () => {
      const { hex, width, height } = await window.boinkPixels();
      const swaps = navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm';
      const bytes = new Uint8ClampedArray(width * height * 4);
      for (let i = 0; i < bytes.length; i++) bytes[i] = parseInt(hex.substr(2 * i, 2), 16);
      for (let i = 0; i < bytes.length; i += 4) {
        if (swaps) [bytes[i], bytes[i + 2]] = [bytes[i + 2], bytes[i]];
        bytes[i + 3] = 255;
      }
      const game = document.querySelector('canvas[data-gpu]');
      const over = Object.assign(document.createElement('canvas'), { id: 'picture', width, height });
      over.style.cssText = `position:absolute;left:${game.offsetLeft}px;top:${game.offsetTop}px;width:${game.clientWidth}px;height:${game.clientHeight}px`;
      over.getContext('2d').putImageData(new ImageData(bytes, width, height), 0, 0);
      game.after(over);
    });
    await this.page.screenshot({ path: file });
    await this.page.evaluate(() => document.getElementById('picture').remove());
  }

  async walk(ms) {
    await this.page.locator('canvas').focus();
    for (const end = Date.now() + ms; Date.now() < end; ) {
      const key = ['w', 'a', 's', 'd'][Math.floor(Math.random() * 4)];
      await this.page.keyboard.down(key);
      await this.page.keyboard.down('ArrowLeft');
      await sleep(400);
      await this.page.keyboard.press('f');
      await this.page.keyboard.up('ArrowLeft');
      await this.page.keyboard.up(key);
    }
  }
}

const late = async (p) => {
  const m = /others (\d+) ms late, and your steps are there after (\d+) ms/.exec((await p.text('#report')) ?? '');
  return m ? { behind: Number(m[1]), trip: Number(m[2]) } : null;
};

try {
  const [ann, ben] = [await Player.open('Ann'), await Player.open('Ben')];
  await ann.page.click('#hider');
  await ann.page.click('#make');
  check(await ann.shows('#status', 'In the room'), 'the first player makes a room');
  await ann.page.click('#start');
  check(await ann.shows('#status', 'You are a crate'), `and starts alone: ${await ann.text('#seats')}`);
  check((await ann.text('#report')).includes('When you leave, it is over for all'), 'the page of the owner says what happens when they leave');

  await ben.page.click('#hunter');
  await ben.page.click('#join');
  check(await ben.shows('#status', 'You hunt'), 'the second player joins the match that runs');
  check(await ann.shows('#seats', 'Ben: hunter'), 'and the owner sees that');

  let app = null;
  if (process.env.DVUI) {
    const l = await line();
    const folder = mkdtempSync(path.join(os.tmpdir(), 'hunt-'));
    writeFileSync(
      path.join(folder, 'steps.txt'),
      ['until 60000 expect text button#join "Join"', 'click button#join', 'until 60000 expect text button#quit "Leave"', 'wait 8000', 'expect text button#quit "Leave"', 'click button#quit', 'wait 2000', 'expect text button#join "Join"', 'close'].join('\n') + '\n',
    );
    app = spawn(process.env.DVUI, ['--input', path.join(folder, 'steps.txt'), `ws://127.0.0.1:${l.port}/relay`], { env: { ...process.env, SDL_VIDEO_DRIVER: 'offscreen', SDL_AUDIO_DRIVER: 'dummy', BOINK_GPU_FALLBACK: '1', BOINK_CHECK: '0' }, stdio: ['ignore', 'pipe', 'pipe'] });
    app.said = '';
    for (const s of [app.stdout, app.stderr]) s.on('data', (d) => (app.said += d));
    app.ended = new Promise((r) => app.on('exit', r));
    app.folder = folder;
    check(await (async () => { for (let i = 0; i < 600; i++, await sleep(100)) if ((await ann.text('#seats')).split('Ann').length === 3) return true; return false; })(), `the app for the desktop joins as the third player: ${await ann.text('#seats')}`);
  }

  await sleep(3000);
  const start = [ann, ben].map((p) => ({ up: p.line.up, down: p.line.down }));
  const began = Date.now();
  const said = [];
  const walks = Promise.all([ann.walk(Number(seconds) * 1000), ben.walk(Number(seconds) * 1000)]);
  while (Date.now() - began < Number(seconds) * 1000) {
    await sleep(500);
    const l = await late(ben);
    if (l) said.push(l);
    // One look can meet a wall, so the best one of the walk counts.
    for (const p of [ann, ben]) p.seen = Math.max(p.seen ?? 0, await p.colours());
  }
  await walks;
  for (const p of [ann, ben]) {
    check(p.seen >= 4, `${p.name} sees the hall (${p.seen} colours that fill 1 % of the picture or more)`);
    if (process.env.SHOTS) await p.picture(path.join(process.env.SHOTS, `match-${p.name}.png`));
  }
  const took = (Date.now() - began) / 1000;
  const rate = (p, i, way) => (p.line[way] - start[i][way]) / took / 1000;
  const half = (list) => list.toSorted((x, y) => x - y)[list.length >> 1];
  const [behind, trip] = [half(said.map((l) => l.behind)), half(said.map((l) => l.trip))];
  check(rate(ben, 1, 'down') <= 13 && rate(ben, 1, 'up') <= 2.6, `a player: ${rate(ben, 1, 'up').toFixed(2)} kB/s up, ${rate(ben, 1, 'down').toFixed(2)} kB/s down. The owner: ${rate(ann, 0, 'up').toFixed(2)} kB/s up`);
  check(said.length > 5 && behind >= 100 && behind <= 500 && trip >= 4 * DELAY, `the others are ${behind} ms late, and a step is at the owner and back after ${trip} ms (${4 * DELAY} to ${4 * (DELAY + JITTER)} ms on the lines)`);

  if (app) {
    const code = await Promise.race([app.ended, sleep(60000).then(() => 'none')]);
    if (code === 'none') app.kill();
    const good = code === 0 && app.said.includes('\npassed: ');
    check(good, `the app played its script to the end${good ? '' : ` (${code}): ${app.said.slice(-1500)}`}`);
    rmSync(app.folder, { recursive: true });
  }

  ben.isCut = true;
  ben.line.cut();
  check(await ben.shows('#status', 'No word from Ann'), `a lost line: ${await ben.text('#status')}`);
  check(await ann.shows('#seats', 'line lost for', 25000), 'the owner sees it');
  ben.line.mend();
  check(await ben.shows('#status', 'You hunt', 30000), 'the line comes back, and the match goes on');

  await ben.page.click('#quit');
  check(await ben.shows('#status', 'You left'), 'a player leaves');
  check(await (async () => { for (let i = 0; i < 50; i++, await sleep(100)) if (!(await ann.text('#seats')).includes('Ben')) return true; return false; })(), 'and is gone for the others');
  await ben.page.click('#join');
  check(await ben.shows('#status', 'You hunt'), 'and can come back');
  await ann.page.click('#quit');
  check(await ben.shows('#status', 'Ann left. The match ran on their machine'), `the owner leaves: ${await ben.text('#status')}`);

  const bytes = ben.line.up;
  await ben.page.click('#alone');
  check(await ben.shows('#status', 'You hunt'), 'alone with the computer');
  await ben.walk(2000);
  check(ben.line.up === bytes, 'no byte goes to the relay');
  for (const p of [ann, ben]) {
    // The browser reports each try on a line that is cut.
    const errors = p.errors.filter((e) => !(p.isCut && e.startsWith('WebSocket connection to ')));
    check(errors.length === 0, `${p.name}: no error in the page ${errors.slice(0, 3)}`);
  }
} catch (e) {
  check(false, e.stack);
} finally {
  relay.removeAllListeners('exit');
  relay.kill();
  for (const b of browsers) await b.close();
  for (const l of lines) l.stop();
}
process.exit(fails ? 1 : 0);
