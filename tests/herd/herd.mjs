// examples/herd over a real relay, with players on slow lines: two pages in headless Chromium, and
// with DVUI=PROGRAM a third player in an app for the desktop (no window: the offscreen driver of SDL).
// Usage: node tests/herd/herd.mjs RELAY DIST [SECONDS]. ONLY=match,flip,line,alone chooses parts.
// DELAY=100 and JITTER=60 are the milliseconds of one direction. SHOTS=<folder> keeps a picture of the match.
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { slowLine, turnOf } from './slow_line.mjs';

const { browserEnv } = await import(path.join(process.env.BOINK, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(process.env.BOINK, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
const [relayProgram, dist, seconds = '30'] = process.argv.slice(2);
const only = process.env.ONLY?.split(',');
const [DELAY, JITTER] = [Number(process.env.DELAY ?? 100), Number(process.env.JITTER ?? 60)];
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
// Two browsers: a page in the background of one browser would stand still.
const browsers = [];
const lines = [];
const line = async () => {
  const l = await slowLine(port, () => DELAY + Math.random() * JITTER);
  lines.push(l);
  return l;
};

class Player {
  static async open(name) {
    const p = new Player();
    p.name = name;
    p.line = await line();
    const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', '--autoplay-policy=no-user-gesture-required'], env: browserEnv() });
    browsers.push(browser);
    p.page = await browser.newPage({ viewport: { width: 960, height: 760 } });
    p.errors = [];
    p.page.on('pageerror', (e) => p.errors.push(e.message));
    p.page.on('console', (m) => m.type() === 'error' && p.errors.push(m.text()));
    await p.page.addInitScript(present);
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

  async enter(room, how) {
    await this.page.fill('#room', room);
    await this.page.click(how);
    if (!(await this.shows('#status', 'In the room'))) throw new Error(`${this.name} is not in the room: ${await this.text('#status')} ${this.errors}`);
    await this.page.click('#ready');
  }

  order = async () => {
    const box = await this.page.locator('canvas').boundingBox();
    await this.page.mouse.click(box.x + (0.05 + Math.random() * 0.9) * box.width, box.y + (0.05 + Math.random() * 0.9) * box.height);
  };

  turn = async () => Number(/turn (\d+)/.exec((await this.text('#report')) ?? '')?.[1] ?? -1);
}

const begin = async (room, players, more = 0) => {
  await players[0].enter(room, '#make');
  for (const p of players.slice(1)) await p.enter(room, '#join');
  for (const p of players) await p.shows('#seats', ': ready');
  for (const end = Date.now() + 60000; Date.now() < end; await sleep(200)) if (((await players[0].text('#seats')) ?? '').split(': ready').length - 1 === players.length + more) break;
  await players[0].page.click('#start');
  for (const p of players) if (!(await p.shows('#report', 'turn', 20000))) throw new Error(`${p.name}: no match: ${await p.text('#status')} ${await p.text('#seats')} ${p.errors}`);
};
const leave = async (players) => {
  for (const p of players) if ((await p.text('#quit')) !== null) await p.page.click('#quit');
};

// The hashes that the players said, by number.
const compare = (all) => {
  let [common, different] = [0, 0];
  for (const [n, hash] of all[0].prints) {
    const others = all.slice(1).map((l) => l.prints.get(n));
    if (others.some((h) => h === undefined)) continue;
    common++;
    if (others.some((h) => h !== hash)) different++;
  }
  return { common, different };
};

const parts = {
  async match([a, b]) {
    const dvui = process.env.DVUI;
    const all = [a.line, b.line];
    let app = null;
    let folder = null;
    if (dvui) {
      const l = await line();
      all.push(l);
      folder = mkdtempSync(path.join(os.tmpdir(), 'herd-'));
      const script = ['until 60000 expect text button#join "Join"', 'click button#join', 'until 60000 expect text button#ready "Ready"', 'click button#ready', 'until 60000 expect text button#pause "Pause"'];
      for (let i = 0; i < Number(seconds) / 3; i++) {
        const at = `${50 + Math.floor(Math.random() * 850)} ${40 + Math.floor(Math.random() * 300)}`;
        script.push('wait 3000', `drag canvas ${at} ${at}`);
      }
      script.push('wait 2000', 'expect text button#pause "Pause"', 'click button#quit', 'wait 2000', 'close');
      writeFileSync(path.join(folder, 'steps.txt'), script.join('\n') + '\n');
      l.start = () => {
        app = spawn(dvui, ['--input', path.join(folder, 'steps.txt'), `ws://127.0.0.1:${l.port}/relay`], { env: { ...process.env, SDL_VIDEO_DRIVER: 'offscreen', SDL_AUDIO_DRIVER: 'dummy', BOINK_GPU_FALLBACK: '1', BOINK_CHECK: '0' }, stdio: ['ignore', 'pipe', 'pipe'] });
        app.said = '';
        for (const s of [app.stdout, app.stderr]) s.on('data', (d) => (app.said += d));
        app.ended = new Promise((r) => app.on('exit', r));
      };
    }
    await a.enter('meadow', '#make');
    await b.enter('meadow', '#join');
    if (dvui) all[2].start();
    const want = all.length;
    for (const end = Date.now() + 90000; ; await sleep(200)) {
      if (((await a.text('#seats')) ?? '').split(': ready').length - 1 === want) break;
      if (Date.now() > end) throw new Error(`not all are ready: ${await a.text('#seats')} ${app?.said}`);
    }
    await a.page.click('#start');
    if (!(await a.shows('#report', 'turn'))) throw new Error('no match');
    const start = all.map((l) => ({ up: l.up, down: l.down }));
    const began = Date.now();
    let worst = 0;
    const waits = [];
    for (let i = 0; Date.now() - began < Number(seconds) * 1000; i++) {
      await sleep(500 + Math.random() * 1500);
      for (const p of [a, b]) waits.push(Number(/ran after (\d+)/.exec((await p.text('#report')) ?? '')?.[1] ?? NaN));
      await (i % 2 ? a : b).order();
      const said = `${await a.text('#seats')} ${await b.text('#seats')}`;
      for (const m of said.matchAll(/waits (\d+) s/g)) worst = Math.max(worst, Number(m[1]));
      if ((await a.text('#status')).includes('differ')) break;
      if (i === 8 && process.env.SHOTS) await a.page.screenshot({ path: path.join(process.env.SHOTS, 'match.png') });
    }
    const took = (Date.now() - began) / 1000;
    const frame_ms = await a.page.evaluate(() => new Promise((done) => {
      const start = performance.now();
      let left = 60;
      const next = () => (left-- ? requestAnimationFrame(next) : done((performance.now() - start) / 60));
      next();
    }));
    const turns = await a.turn();
    const { common, different } = compare(all);
    check(different === 0 && common > (took * 20) / 20 / 1.5, `${all.length} players for ${took.toFixed()} s: ${common} hashes of all of them, ${different} different (turn ${turns}, ${((turns / 20 / took) * 100).toFixed()} % of the full speed)`);
    all.forEach((l, i) => {
      const [up, down] = [(l.up - start[i].up) / took / 1000, (l.down - start[i].down) / took / 1000];
      const middle = l.ahead.toSorted((x, y) => x - y)[l.ahead.length >> 1];
      check(up <= 2 && down <= 8, `player ${i + 1}: ${up.toFixed(2)} kB/s up, ${down.toFixed(2)} kB/s down, ${middle} turns ahead in the middle`);
    });
    const known = waits.filter((ms) => ms >= 0).sort((x, y) => x - y);
    const [half, slow] = [0.5, 0.95].map((part) => known[Math.floor(known.length * part)]);
    check(half <= 2 * (DELAY + JITTER) + 150, `an order ran after ${half} ms in the middle, and 95 % of them within ${slow} ms (${2 * DELAY} to ${2 * (DELAY + JITTER)} ms from player to player)`);
    console.log(`     a frame takes ${frame_ms.toFixed()} ms; the longest wait that a page showed: ${worst} s; ${await a.text('#report')}`);
    if (app) {
      const code = await Promise.race([app.ended, sleep(60000).then(() => 'none')]);
      if (code === 'none') app.kill();
      const good = code === 0 && app.said.includes('\npassed: ');
      check(good, `the app on DVUI played its script to the end${good ? '' : ` (${code}): ${app.said.slice(-1500)}`}`);
      check((await a.shows('#seats', 'left')) && (await a.turn()) > turns, 'the others see that it left, and play on');
      rmSync(folder, { recursive: true });
    }
    await leave([a, b]);
  },

  // One bit of one order is another one for one player.
  async flip([a, b]) {
    await begin('flip', [a, b]);
    let done = null;
    a.line.change = (seat, payload) => {
      const t = turnOf(payload);
      if (done || !t || t.orders >= payload.length) return;
      // The key "x" of the order and its number.
      const at = payload.indexOf(Buffer.from([0xa1, 0x78, 0xca]), t.orders);
      if (at < 0) return;
      payload[at + 5] ^= 1;
      done = t.turn;
    };
    await sleep(1500);
    await b.order();
    check((await a.shows('#status', 'worlds of the players differ')) && (await b.shows('#status', 'worlds of the players differ')), 'a changed bit of an order stops the match for both');
    a.line.change = null;
    const report = await a.text('#report');
    const step = Number(/step (\d+)/.exec(report)?.[1]);
    check(step - done >= 0 && step - done <= 20 && /`sheep`/.test(report) && /entity \d+ \(generation 0\)/.test(report), `within 20 steps of the order in step ${done}: ${report}`);
    check((await b.text('#report')) === report, 'both have the same report');
    await leave([a, b]);
  },

  // A line that breaks and comes back, a pause, and a player who leaves.
  async line([a, b]) {
    await begin('line', [a, b]);
    await a.page.click('#pause');
    check(await b.shows('#status', 'Paused by'), 'a pause stops the match for both, with the name of the player');
    await sleep(500);
    const still = await b.turn();
    await sleep(1000);
    check((await b.turn()) === still, 'and it stands');
    await b.page.click('#pause');
    check(await a.shows('#status', 'Click on the meadow'), 'the other player goes on');
    b.isCut = true;
    b.line.cut();
    check(await a.shows('#seats', 'line lost for', 25000), `the other player sees the lost line: ${await a.text('#seats')}`);
    await sleep(3000);
    b.line.mend();
    const at = await a.turn();
    check(await (async () => { for (let i = 0; i < 200; i++, await sleep(100)) if ((await a.turn()) > at + 40 && (await b.turn()) > at + 40) return true; return false; })(), 'the line comes back, and the match goes on for both');
    await a.order();
    await sleep(1500);
    const { common, different } = compare([a.line, b.line]);
    check(common > 3 && different === 0, `the hashes are equal (${common})`);
    await b.page.click('#quit');
    check(await a.shows('#seats', 'left'), `who leaves is gone: ${await a.text('#seats')}`);
    const later = await a.turn();
    await sleep(1500);
    check((await a.turn()) > later, 'and the match goes on');
    await a.page.click('#quit');
  },

  // A match against the computer, at three times the speed, and its replay.
  async alone([a]) {
    await a.page.click('#alone');
    await a.shows('#report', 'turn');
    for (let i = 0; i < 3; i++) (await a.order(), await sleep(700));
    const rate = async () => {
      const [from, t] = [await a.turn(), Date.now()];
      await sleep(3000);
      return ((await a.turn()) - from) / ((Date.now() - t) / 1000);
    };
    const one = await rate();
    await a.page.click('#faster');
    const three = await rate();
    check(one > 14 && three > one * 2, `3x runs faster: ${one.toFixed(1)} and ${three.toFixed(1)} turns in a second (20 is 1x)`);
    const before = a.line.turns;
    await a.page.click('#quit');
    const end = await a.shows('#watch', '');
    check(end && a.line.turns === before, 'no byte goes to the relay');
    await a.page.click('#watch');
    check(await a.shows('#report', ' of '), `the replay: ${await a.text('#report')}`);
    await a.page.click('#pause');
    await sleep(300);
    const from = await a.turn();
    await sleep(700);
    check((await a.turn()) === from, 'a pause stops it');
    await a.page.click('#pause');
    await a.page.click('#jump');
    check(await (async () => { for (let i = 0; i < 30; i++, await sleep(100)) if ((await a.turn()) >= from + 100) return true; return false; })(), 'a jump of 10 s ends within 3 s');
    await a.page.click('#faster');
    check(await a.shows('#status', 'The replay is over', 60000), `it runs to its end with the same hashes: ${await a.text('#status')}`);
  },
};

try {
  const players = [await Player.open('Ann'), await Player.open('Ben')];
  for (const [name, part] of Object.entries(parts)) {
    if (only && !only.includes(name)) continue;
    console.log(`-- ${name}`);
    for (const p of players) p.line.prints.clear();
    await part(players);
  }
  for (const p of players) {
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
