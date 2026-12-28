// A tape of a built game in headless Chromium with WebGPU: record turns from the first frame of
// the loaded game, play them in a new page, and compare the hash of each command list.
//   node tape.mjs <checkout> <dist> <cove|dots> <tape file>
// The drivers make no DOM event, which a tape does not hold. Exit 1 when a turn differs.
import http from 'node:http';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';

const [boink, dist, game, tapeFile] = process.argv.slice(2).map((a, i) => (i === 2 ? a : path.resolve(a)));
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
// Gives headless Chromium a canvas that presents. Without it the GPU device is lost.
const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
const TURNS = +(process.env.TURNS ?? 600);

const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.css': 'text/css', '.json': 'application/json' };
const server = http.createServer((req, res) => {
  const { pathname } = new URL(req.url, 'http://x');
  const file = path.posix.normalize(pathname.endsWith('/') ? `${pathname}index.html` : pathname);
  try {
    const body = readFileSync(path.join(dist, file));
    res.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-store' }).end(body);
  } catch {
    res.writeHead(404).end();
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const url = `http://127.0.0.1:${server.address().port}/`;

// A gamepad that the test presses: the input block of each turn holds it, so the tape does too.
function fakePad() {
  const buttons = Array.from({ length: 17 }, () => ({ pressed: false, touched: false, value: 0 }));
  const pad = { id: 'test (STANDARD GAMEPAD)', index: 0, connected: true, mapping: 'standard', timestamp: 0, axes: [0, 0, 0, 0], buttons };
  navigator.getGamepads = () => [pad];
  window.press = (i, down) => ((buttons[i] = { pressed: down, touched: down, value: down ? 1 : 0 }), (pad.timestamp = performance.now()));
  addEventListener('load', () => dispatchEvent(Object.assign(new Event('gamepadconnected'), { gamepad: pad })));
}

const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
const errors = [];
async function open(who) {
  const page = await browser.newPage({ viewport: { width: 1000, height: 760 } });
  page.on('pageerror', (e) => errors.push(`${who}: ${e.message}`));
  page.on('console', (m) => m.type() === 'error' && errors.push(`${who}: ${m.text()}`));
  await page.addInitScript(present);
  await page.addInitScript(fakePad);
  await page.addInitScript({ path: path.join(boink, 'platforms/web/www/test-tape.js') });
  await page.goto(url);
  // The tape starts when the game has loaded: the loop asks for turns long before.
  const ready = game === 'cove' ? () => document.querySelector('#status')?.textContent === 'ready' : () => !!document.querySelector('#play');
  await page.waitForFunction(ready, null, { timeout: 600000 });
  await page.waitForFunction(() => window.testTape?.started(), null, { timeout: 60000 });
  return page;
}

const hold = (page, key, ms) => page.keyboard.down(key).then(() => page.waitForTimeout(ms)).then(() => page.keyboard.up(key));
const pad = async (page, button) => {
  await page.evaluate((b) => window.press(b, true), button);
  await page.waitForTimeout(300);
  await page.evaluate((b) => window.press(b, false), button);
};
const moves = {
  cove: [['KeyW', 900], ['Space', 150], ['KeyF', 100], ['KeyA', 500], ['KeyD', 500], ['KeyS', 400], ['Space', 150]],
  dots: [['ArrowLeft', 400], ['Space', 100], ['ArrowUp', 600], ['Space', 100], ['ArrowRight', 500], ['ArrowDown', 300], ['Space', 100]],
}[game];

let failed = false;
const recorder = await open('record');
await recorder.evaluate(() => {
  document.activeElement?.blur();
  return testTape.record();
});
// Start of dots is on the pad: its button on the page is a DOM event.
if (game === 'dots') {
  // A turn under load can take longer than a press, and then the press is lost.
  for (let i = 0; (await recorder.evaluate(() => !!document.querySelector('#play'))) && i < 60; i++) await pad(recorder, 9);
}
for (let i = 0; (await recorder.evaluate(() => testTape.turns())) < TURNS; i++) {
  await hold(recorder, ...moves[i % moves.length]);
  await recorder.waitForTimeout(100);
}
const hex = await recorder.evaluate(() => testTape.save());
writeFileSync(tapeFile, Buffer.from(hex, 'hex'));
recorder.removeAllListeners('console');
recorder.removeAllListeners('pageerror');
await recorder.close();

const player = await open('play');
const refused = await player.evaluate((h) => testTape.load(h), hex);
let left = -1;
if (!refused) {
  for (;;) {
    const now = await player.evaluate(() => testTape.left());
    if (now === 0 || now === left) break;
    left = now;
    await player.waitForTimeout(20000);
  }
  left = await player.evaluate(() => testTape.left());
}
const played = await player.evaluate(() => testTape.turns());
const differs = refused || (await player.evaluate(() => testTape.result()));
failed = left !== 0 || differs !== '' || played < TURNS || errors.length > 0;
console.log(`${failed ? 'FAIL' : 'PASS'} tape of ${game}: ${played} turns played, ${left} left, ${differs || 'all hashes equal'}${errors.length ? `, errors: ${errors.slice(0, 3).join(' | ')}` : ''}`);
await browser.close();
server.close();
process.exit(failed ? 1 : 0);
