// A tape of a built game in headless Chromium with WebGPU: record from the start of the page, with
// the load and the menu, play the tape in a new page, and compare the hash of each command list.
//   node tape.mjs <checkout> <dist> <cove|dots> <tape file> [tape of another build]
// Exit 1 when a turn differs, when the tape has more than 100 KB a minute, or when the page plays the
// tape of another build.
import http from 'node:http';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';

const [boink, dist, game, tapeFile, otherTape] = process.argv.slice(2).map((a, i) => (i === 2 ? a : path.resolve(a)));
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

const launch = () => chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
let browser = await launch();
const errors = [];
// `before`: a script of the page that runs before the hook, with its argument.
async function open(who, before, arg) {
  const page = await browser.newPage({ viewport: { width: 1000, height: 760 } });
  page.on('pageerror', (e) => errors.push(`${who}: ${e.message}`));
  page.on('console', (m) => m.type() === 'error' && errors.push(`${who}: ${m.text()}`));
  await page.addInitScript(present);
  await page.addInitScript(before, arg);
  for (const js of ['tape.js', 'test-tape.js']) await page.addInitScript({ path: path.join(boink, 'platforms/web/www', js) });
  await page.goto(url);
  return page;
}

const hold = (page, key, ms) => page.keyboard.down(key).then(() => page.waitForTimeout(ms)).then(() => page.keyboard.up(key));
const moves = {
  cove: [['KeyW', 900], ['Space', 150], ['KeyF', 100], ['KeyA', 500], ['KeyD', 500], ['KeyS', 400], ['Space', 150]],
  dots: [['ArrowLeft', 400], ['Space', 100], ['ArrowUp', 600], ['Space', 100], ['ArrowRight', 500], ['ArrowDown', 300], ['Space', 100]],
}[game];

const recorder = await open('record', () => (window.tapeAtOnce = true));
const ready = game === 'cove' ? () => document.querySelector('#status')?.textContent === 'ready' : () => !!document.querySelector('#play');
await recorder.waitForFunction(ready, null, { timeout: 600000 });
if (game === 'dots') {
  // The menu of the page: another language, and Play.
  await recorder.click('button[lang=ar]');
  await recorder.waitForFunction(() => document.querySelector('#play')?.textContent === 'ابدأ', null, { timeout: 60000 });
  await recorder.waitForTimeout(500);
  await recorder.click('#play');
  await recorder.waitForFunction(() => !document.querySelector('#play'), null, { timeout: 60000 });
}
await recorder.evaluate(() => document.activeElement?.blur());
const loaded = await recorder.evaluate(() => testTape.turns());
for (let i = 0; (await recorder.evaluate(() => testTape.turns())) < loaded + TURNS; i++) {
  await hold(recorder, ...moves[i % moves.length]);
  await recorder.waitForTimeout(100);
}
const hex = await recorder.evaluate(() => testTape.save());
writeFileSync(tapeFile, Buffer.from(hex, 'hex'));
recorder.removeAllListeners('console');
recorder.removeAllListeners('pageerror');
// A software GPU can have minutes of frames of the recording left, so the replay gets a new browser.
await browser.close();
browser = await launch();

const bytes = Buffer.from(hex, 'hex');
const player = await open('play', (t) => (window.tapeToPlay = t), bytes.toString('base64'));
await player.waitForFunction(() => window.testTape, null, { timeout: 60000 });
let left = -1;
for (;;) {
  await player.waitForTimeout(20000);
  const now = await player.evaluate(() => testTape.left());
  if (now === 0 || now === left) break;
  left = now;
}
const [played, still, waits, differs] = await player.evaluate(() => [testTape.turns(), testTape.left(), testTape.waits(), testTape.refused() || testTape.result()]);
const perMinute = (bytes.length / played) * 3600;
const failed = still !== 0 || differs !== '' || played < TURNS || perMinute > 100000 || errors.length > 0;
console.log(`${failed ? 'FAIL' : 'PASS'} tape of ${game}: ${played} turns played (${loaded} in the load and the menu), ${still} left${still ? `, it waits for ${waits || 'a turn'}` : ''}, ${differs || 'all hashes equal'}, ${bytes.length} bytes, ${Math.round(perMinute / 1000)} KB a minute at 60 turns a second${errors.length ? `, errors: ${errors.slice(0, 3).join(' | ')}` : ''}`);
await player.close();

let taken = false;
if (otherTape) {
  const page = await open('other build', (t) => (window.tapeToPlay = t), readFileSync(otherTape).toString('base64'));
  await page.waitForFunction(() => window.testTape?.refused(), null, { timeout: 60000 }).catch(() => {});
  const [turns, refused] = await page.evaluate(() => [testTape.turns(), testTape.refused()]);
  taken = turns !== 0 || !refused.startsWith('the tape is of another build of the game (');
  console.log(`${taken ? 'FAIL' : 'PASS'} a tape of another build on ${game}: ${turns} turns played, ${refused || 'not refused'}`);
}
await browser.close();
server.close();
process.exit(failed || taken ? 1 : 0);
