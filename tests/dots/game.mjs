// examples/dots in a browser, played with a keyboard and a simulated gamepad, and judged by its
// pixels, its page and the motors of the gamepad.
// The clock of the test drives the game (clock of roc-boink's tests/e2e/game_page.mjs): a picture that
// takes seconds on a busy machine passes no game time.
//   node game.mjs <dist> [seconds of the long run] [folder for pictures]
import path from 'node:path';
import { check, failed, open, until } from './page.mjs';

const { clock } = await import(path.join(process.env.BOINK, 'tests/e2e/game_page.mjs'));

const [dist, seconds = '60', pictures] = process.argv.slice(2);
const init = [
  clock,
  () => {
    window.pads = [];
    window.rumbles = [];
    navigator.getGamepads = () => pads;
    window.connect = () =>
      (pads = [
        {
          index: 0,
          id: 'DualSense (STANDARD GAMEPAD Vendor: 054c Product: 0ce6)',
          mapping: 'standard',
          connected: true,
          timestamp: 0,
          axes: [0, 0, 0, 0],
          buttons: Array.from({ length: 17 }, () => ({ pressed: false, value: 0 })),
          vibrationActuator: { playEffect: (_, o) => (rumbles.push(o), Promise.resolve()), reset: () => Promise.resolve() },
        },
      ]);
    window.button = (b, down) => (pads[0].buttons[b] = { pressed: down, value: down ? 1 : 0 });
    // The memory of the app.
    const { instantiate, instantiateStreaming } = WebAssembly;
    const keep = (made) => {
      const { memory, render_page } = (made.instance ?? made).exports;
      if (memory && render_page) window.appMemory = memory;
      return made;
    };
    WebAssembly.instantiate = async (...a) => keep(await instantiate.apply(WebAssembly, a));
    WebAssembly.instantiateStreaming = async (...a) => keep(await instantiateStreaming.apply(WebAssembly, a));
  },
];
const t = await open(dist, { width: 960, height: 540, init });
const { page } = t;
// `ms` of game time. A picture after each 10 frames waits for the GPU, so frames do not pile up.
async function run(ms) {
  for (let left = Math.ceil((ms * 60) / 1000); left > 0; left -= 10) {
    await page.evaluate((n) => window.testFrames(n), Math.min(left, 10));
    await page.evaluate(() => window.boinkFrames && window.boinkPresented([[0, 0]]));
  }
}
// `probe` within `ms` of real time, with frames between its tries.
const reach = (probe, ms) => until(async () => (await run(100), probe()), ms);
const [CROSS, START, UP, DOWN] = [0, 9, 12, 13];
const press = async (b) => {
  await page.evaluate((b) => button(b, true), b);
  await run(100);
  await page.evaluate((b) => button(b, false), b);
  await run(100);
};
const title = () => page.evaluate(() => document.querySelector('h1')?.textContent ?? '');
const focus = () => page.evaluate(() => document.activeElement.id || document.activeElement.lang || document.activeElement.tagName);
const picture = async (name) => pictures && (await t.shot(`${pictures}/${name}.png`));
const is = (p, [r, g, b]) => p[0] === r && p[1] === g && p[2] === b;
// How many pixels of a part of the picture have a colour, and their middle.
function find(px, colour, [x0, y0, x1, y1]) {
  let [n, x, y] = [0, 0, 0];
  for (let j = y0; j < y1; j++) for (let i = x0; i < x1; i++) if (is(px.at(i, j), colour)) (n++, (x += i), (y += j));
  return { n, x: x / n, y: y / n };
}
const SKY = [16, 14, 28];
const HEART = [255, 0, 68];
const HEARTS = [840, 0, 960, 50];
// The pixels with the light grey of the ship, in the part of the field where it starts.
const ship = async () => find(await t.pixels(), [192, 203, 220], [0, 400, 960, 500]);
// The number of pixels that differ in a part of two pictures.
function changed(a, b, [x0, y0, x1, y1]) {
  let n = 0;
  for (let j = y0; j < y1; j++) for (let i = x0; i < x1; i++) if (!is(a.at(i, j), b.at(i, j))) n++;
  return n;
}
const hearts = (px) => Math.round(find(px, HEART, HEARTS).n / 171);

// ---- the menu, with the gamepad

check(await reach(async () => (await page.$('#play')) && (await focus()) === 'play'), 'the title: Play has the focus');
// The page can be ready before the first picture is.
const drawn = () => page.evaluate(() => window.boinkFrames?.length > 0);
check(await reach(drawn, 30000), 'the title has its first picture');
const sky = find(await t.pixels(), SKY, [0, 0, 960, 540]).n;
check(sky > 480000, `the clear colour comes back equal in ${sky} pixels`);
await picture('title');
await page.evaluate(() => connect());
await run(200);
await press(DOWN);
check((await focus()) === 'ar' || (await focus()) === 'en', `the gamepad moves the focus down to the languages (${await focus()})`);
await page.focus('button[lang=ar]');
await press(CROSS);
check(await reach(async () => (await t.text('play')) === 'ابدأ'), 'the gamepad presses a button: the menu is in Arabic');
await press(UP);
check((await focus()) === 'play', 'the gamepad moves the focus up to Play');
await press(CROSS);
check(await reach(async () => (await title()) === ''), 'and starts the game');
await run(300);

// ---- the game

const HELP = [200, 495, 760, 535];
const arabic = await t.pixels();
// The same picture as for the help line: on a busy machine a CPU takes seconds for a picture, and
// the rocks hit the ship while the test waits for one more.
check(hearts(arabic) === 3, 'three hearts, in the colours of the image');
check(find(arabic, [255, 255, 255], HELP).n > 300, 'the help line has ink');
await picture('arabic');
const start = await ship();
await page.evaluate(() => (pads[0].axes = [1, 0, 0, 0]));
await run(400);
await page.evaluate(() => (pads[0].axes = [0, 0, 0, 0]));
await run(100);
const right = await ship();
check(start.n > 50 && right.x > start.x + 50, `the stick moves the ship (${start.x.toFixed()} to ${right.x.toFixed()})`);
await page.keyboard.down('ArrowLeft');
await run(400);
await page.keyboard.up('ArrowLeft');
await run(100);
const left = await ship();
check(left.x < right.x - 50, `an arrow key moves it back (${left.x.toFixed()})`);
check(changed(arabic, await t.pixels(), HELP) > 300, 'the help line is that of the keyboard after a key');
const BOLT = [44, 232, 245];
await page.evaluate((b) => button(b, true), CROSS);
check(await reach(async () => find(await t.pixels(), BOLT, [0, 60, 960, 400]).n > 10, 5000), 'the button shoots');
await page.evaluate((b) => button(b, false), CROSS);

// ---- a pause

await press(START);
check((await title()) === 'متوقف', 'Start pauses the game');
const still = await t.pixels();
await run(300);
check(changed(still, await t.pixels(), [0, 0, 960, 540]) === 0, 'nothing moves in a pause');
await page.click('button[lang=en]');
check(await reach(async () => (await title()) === 'Paused' && changed(still, await t.pixels(), [0, 0, 300, 50]) > 100), 'the page and the picture change the language in a pause');
await picture('pause');
await page.keyboard.press('Escape');
check(await reach(async () => (await title()) === ''), 'Escape goes on');
await run(200);
check(changed(still, await t.pixels(), [0, 60, 960, 480]) > 1000, 'and the game moves');
await page.evaluate(() => (pads = []));
check(await reach(async () => (await title()) === 'Paused'), 'a gamepad that is gone pauses the game');
await page.evaluate(() => connect());
await run(200);
await press(CROSS);
check((await focus()) === 'play' && (await title()) === 'Paused', `the first press shows the focus (${await focus()})`);
await press(CROSS);
check(await reach(async () => (await title()) === ''), 'the second one resumes');

// ---- a long run with 1,000 stars, the rocks and the shots

await page.keyboard.down('Space');
await run(5000);
await picture('play');
const cdp = await page.context().newCDPSession(page);
const heap = async () => {
  await cdp.send('HeapProfiler.collectGarbage');
  return (await cdp.send('Runtime.getHeapUsage')).usedSize;
};
const measured = async () => ({ ...(await page.evaluate(() => ({ at: Date.now(), frames: boinkFrames.length, memory: appMemory.buffer.byteLength }))), heap: await heap() });
// One second of the game. On the GPU of the machine it runs at the rate of the screen, which is
// then the rate that counts.
const second = () =>
  process.env.GPU === 'hw'
    ? page.evaluate(
        () =>
          new Promise((done) => {
            const end = Date.now() + 1000;
            const next = () => (Date.now() < end ? window.testRaf(() => window.testFrames(1).then(next)) : done());
            next();
          }),
      )
    : run(1000);
const a = await measured();
let restarts = 0;
for (let i = 0; i < Number(seconds); i++) {
  const key = i % 2 ? 'ArrowLeft' : 'ArrowRight';
  await page.keyboard.down(key);
  await second();
  await page.keyboard.up(key);
  if ((await title()) === 'Game over') (restarts++, await press(START));
}
const b = await measured();
const rate = ((b.frames - a.frames) * 1000) / (b.at - a.at);
const line = `${rate.toFixed(1)} frames per second for ${((b.at - a.at) / 1000).toFixed()} s, ${restarts} new games`;
if (process.env.GPU === 'hw') check(rate > 58, line);
else console.log(`     ${line} (measured only: a CPU draws)`);
check(a.memory > 0 && b.memory === a.memory, `the memory of the app stays at ${(b.memory / 1048576).toFixed(1)} MB`);
check(b.heap - a.heap < 1 << 20, `the heap of the page grows by ${((b.heap - a.heap) / 1024).toFixed()} KB`);
await page.keyboard.up('Space');
check((await page.evaluate(() => rumbles.length)) > 0, 'the gamepad shook');

// ---- the end

await page.evaluate(() => (rumbles.length = 0));
// The ship goes from side to side in the path of the rocks.
let side = false;
const lost = await reach(async () => {
  await page.keyboard.up(side ? 'ArrowRight' : 'ArrowLeft');
  side = !side;
  await page.keyboard.down(side ? 'ArrowRight' : 'ArrowLeft');
  await run(1500);
  return (await title()) === 'Game over';
}, 240000);
await page.keyboard.up('ArrowRight');
await page.keyboard.up('ArrowLeft');
check(lost, 'without shots the game ends');
check((await page.evaluate(() => rumbles.filter((o) => o.strongMagnitude === 1).length)) > 0, 'a hit shakes the gamepad with full force');
await picture('over');
await press(START);
check((await reach(async () => (await title()) === '')) && hearts(await t.pixels()) === 3, 'Start begins a new game with three hearts');
check(t.errors.length === 0 && t.missing.size === 0, `no error (${[...t.errors, ...t.missing].join('; ')})`);
await t.close();
process.exit(failed() ? 1 : 0);
