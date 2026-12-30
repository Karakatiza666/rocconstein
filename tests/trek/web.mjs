// The walk over streamed land in headless Chromium: node web.mjs <dist of the test app> [part]. The
// pilot of app.roc runs 2 km. `part` is `worlds` for the first two checks or `frames` for the third.
// `land` is for the app of the folder land, whose cells are files. It has the first two checks, with a
// server that is slow or cuts its answers.
// - the world at the last step has the same hash with fast cells, with slow ones, and after 5 s in
//   which every load fails. In that time the game stands still and shows its message,
// - the bottom of the picture, where the ground is, never has the colour of the sky,
// - no frame takes longer than two refreshes of 60 Hz on the walk in real time. This check needs
//   GPU=hw, because SwiftShader does not draw at the full rate.
// SwiftShader draws a small picture, and the clock of the page runs faster there.
import { check, failed } from '../dots/page.mjs';
import { sleep, until, walk } from './drive.mjs';

const [dist, part] = process.argv.slice(2);
const hardware = process.env.GPU === 'hw';
// A picture takes the page up to a second, so the walks at a higher speed draw small ones.
const quick = hardware ? { width: 640, height: 480, speed: 4 } : { width: 240, height: 300, speed: 8 };
const STEPS = 25200;
// Two refreshes of a 60 Hz screen, with 0.1 ms for the rounding of the clock.
const LONGEST = 33.4;

const tick = async (game) => Number((await game.state())[0]);
const near = (a, b) => a.every((v, i) => Math.abs(v - b[i]) < 6);

// The pixels with the colour of the sky in the lowest and in the highest fifth of the picture. The
// sky has the colour of the top left corner: `stage` maps its tone, so it is not that of the game.
const skies = async (game) => {
  const { width, height, at } = await game.pixels();
  const sky = at(0, 0).slice(0, 3);
  const count = (from) => {
    let n = 0;
    for (let y = from; y < from + Math.floor(height / 5); y++) for (let x = 0; x < width; x++) if (near(at(x, y).slice(0, 3), sky)) n++;
    return n;
  };
  return { low: count(Math.floor(height * 0.8)), high: count(0), all: width * Math.floor(height / 5), sky };
};

const run = async (name, options, pictures = true) => {
  const game = await walk(dist, options);
  check(await until(async () => (await game.text('status')) === 'ready', 120000), `${name}: the game loads ("${await game.text('status')}")`);
  // The first cells enter the simulation some steps after the start. Until then there is no land and
  // no walker, and the picture is all sky.
  await until(async () => Number((await game.state())[3]) > 0, 60000);
  // The simulation can have its cells before the page has its first picture.
  if (pictures) check(await until(() => game.page.evaluate(() => window.boinkFrames?.length > 0), 60000), `${name}: the first picture`);
  let [open, looks, clear] = [0, 0, 0];
  const done = await until(async () => {
    if (pictures) {
      const { low, high, all, sky } = await skies(game);
      // A picture whose highest fifth is not mostly one colour shows no sky in its corner.
      if (high > all / 2 && sky[2] > sky[0]) {
        clear++;
        open += low;
      }
      looks++;
    }
    for (let i = 0; i < 6; i++) {
      await sleep(500);
      if ((await tick(game)) >= STEPS) return true;
    }
    return false;
  }, 1500000);
  const state = await game.state();
  const seen = await game.page.evaluate(() => window.probe);
  check(done, `${name}: the walk ends (step ${state[0]}, ${Math.round(state[1])} m, ${state[2]} crates, ${state[3]} cells of ground, ${seen.cells} answers, ${seen.failed} failed)`);
  check(Number(state[1]) > 2000, `${name}: the walk is over 2 km`);
  check(Number(state[2]) > 0, `${name}: the crates of the cells are there`);
  if (pictures) {
    // SwiftShader draws slower than the walk runs, so few of its pictures get read.
    check(clear > looks / 2 && clear >= (hardware ? 20 : 1), `${name}: ${clear} of ${looks} pictures show the sky`);
    check(open === 0, `${name}: no sky where the ground is, in those pictures (${open} pixels)`);
  }
  // The browser writes a line for each request that fails.
  const errors = game.errors.filter((e) => !(options.cutsAreFine && /ERR_/.test(e)));
  check(errors.length === 0, `${name}: no error (${errors.slice(0, 3).join('; ')})`);
  return { game, state: state.join(' '), seen };
};

// The files of the cells: `answer(res, body, ms, seen, name)` sends one, `ms` after the first of
// them.
const server = (answer) => {
  const seen = { files: new Set(), bytes: 0, cut: 0 };
  let first = 0;
  const serve = (name, res, body) => {
    if (!name.endsWith('.cells')) return false;
    first ||= Date.now();
    if (!seen.files.has(name)) seen.bytes += body.length;
    seen.files.add(name);
    res.writeHead(200, { 'content-type': 'application/octet-stream', 'content-length': body.length, 'cache-control': 'no-store' });
    answer(res, body, Date.now() - first, seen, name);
    return true;
  };
  return { seen, serve };
};

if (part === 'land') {
  const plain = server((res, body) => res.end(body));
  const fast = await run('files', { ...quick, serve: plain.serve });
  const memory = await fast.game.page.evaluate(() => window.probe.memory);
  console.log(`${plain.seen.files.size} files, ${(plain.seen.bytes / 1000).toFixed(0)} KB, wasm memory ${(memory / 1e6).toFixed(1)} MB`);
  await fast.game.close();

  const late = server((res, body) => setTimeout(() => res.end(body), 40 + Math.random() * 860));
  const slow = await run('slow files', { ...quick, serve: late.serve });
  check(slow.state === fast.state, `the same world with slow files (${slow.state}, ${fast.state})`);
  await slow.game.close();

  // The server sends the half of a file and closes the connection: at the first request for every
  // second file, and at each request for 5 s. The first answer for the other files has damaged bytes.
  // So no cell comes without a second try.
  const asked = new Set();
  const broken = server((res, body, ms, seen, name) => {
    const again = asked.has(name);
    asked.add(name);
    const isQuiet = ms < 6000 || ms > 11000;
    if (again && isQuiet) return void res.end(body);
    if (isQuiet && asked.size % 2 === 0) return void res.end(body.map((b) => b ^ 0x55));
    seen.cut++;
    res.write(body.subarray(0, body.length >> 1), () => res.destroy());
  });
  const cut = await run('cut files', { ...quick, serve: broken.serve, cutsAreFine: true });
  check(broken.seen.cut > 0, `the server cut ${broken.seen.cut} answers`);
  check(cut.state === fast.state, 'the same world after the cut answers');
  await cut.game.close();
} else if (part !== 'frames') {
  const fast = await run('fast cells', quick);
  await fast.game.close();
  const slow = await run('slow cells', { ...quick, late: [40, 900] });
  check(slow.state === fast.state, `the same world with slow cells (${slow.state}, ${fast.state})`);
  await slow.game.close();

  const cut = await walk(dist, { ...quick, cut: [15000, 20000] });
  let still = 0;
  let most = 0;
  let last = -1;
  let told = false;
  await until(async () => {
    const now = await tick(cut);
    const seen = await cut.page.evaluate(() => window.probe.failed);
    if (seen > 0 && now === last) still++;
    most = Math.max(most, still);
    if (now !== last) still = 0;
    last = now;
    if (still === 8 && !told) {
      told = true;
      await cut.shot(`${process.env.SHOTS ?? '.tmp/trek'}/trouble.png`);
    }
    return now >= STEPS;
  }, 1500000);
  check(most >= 8, `the game stands still while no cell loads (${most} looks)`);
  check((await cut.state()).join(' ') === fast.state, 'the same world after 5 s without cells');
  await cut.close();
}

if (hardware && part !== 'worlds' && part !== 'land') {
  // A read of the picture stops the page, so this walk has none.
  const real = await run('real time', {}, false);
  const times = real.seen.turns.map(([t]) => t);
  const gaps = times.slice(1).map((t, i) => t - times[i]).slice(120);
  const over = gaps.filter((g) => g > LONGEST).length;
  check(over === 0, `no frame over ${LONGEST} ms on 2 km (${over} of ${gaps.length}, longest ${Math.max(...gaps).toFixed(1)} ms)`);
  const cpu = real.seen.turns.map(([, ms]) => ms).slice(120).sort((a, b) => a - b);
  console.log(`cpu of a turn: median ${cpu[cpu.length >> 1].toFixed(2)} ms, 99 % ${cpu[Math.floor(cpu.length * 0.99)].toFixed(2)} ms, most ${cpu.at(-1).toFixed(2)} ms; wasm memory ${(real.seen.memory / 1e6).toFixed(1)} MB`);
  await real.game.close();
}
console.log(failed() === 0 ? 'trek: all checks passed' : `trek: ${failed()} checks failed`);
process.exit(failed() === 0 ? 0 : 1);
