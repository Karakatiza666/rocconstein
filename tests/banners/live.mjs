// examples/banners under `boink dev` in headless Chromium: the running game takes a changed table.
//   node tests/banners/live.mjs BOINK ROC [PORT]     PW names Playwright
//
// The game has no GPU here. It steps and draws nothing, and the page has the state as text: for
// each nation the food that a peasant costs and the hash of its numbers.
//
// | Change | Expected |
// | --- | --- |
// | the cost of a peasant in Rules.rocl | no build. The same page goes on with the new cost and new hashes |
// | a share of Karsk in Nations.rocl | no build. Only the hash of Karsk changes |
// | a map in Maps.rocl | no build, and the same hashes |
// | a level in Plans.rocl | no build, and the same hashes |
// | a unit with `hp` 0 | a build that fails at Rules.rocl:LINE. The game goes on |
// | the unit is right again | a build. The game goes on |
import { spawn } from 'node:child_process';
import { cpSync, existsSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '../..');
const [boink, roc] = process.argv.slice(2, 4).map((p) => path.resolve(p));
const port = process.argv[4] ?? '8961';
const host = path.join(root, '.tmp/roc-boink');
const { browserEnv } = await import(path.join(host, 'scripts/browser-env.mjs'));
const { chromium } = await import(process.env.PW);
// Two folders below the root, as examples/banners, so that the paths of the headers stay.
const app = path.join(root, '.tmp/banners-live');
rmSync(app, { recursive: true, force: true });
cpSync(path.join(root, 'examples/banners'), app, { recursive: true, filter: (p) => !['.boink', 'dist'].includes(path.basename(p)) });
const file = (name) => {
  const at = path.join(app, name);
  let text = readFileSync(at, 'utf8');
  return (from, to) => {
    if (!text.includes(from)) throw new Error(`${name} has no ${from}`);
    text = text.replace(from, to);
    writeFileSync(at, text);
    return Date.now();
  };
};
const rules = file('Rules.rocl');
const nations = file('Nations.rocl');
const maps = file('Maps.rocl');
const plans = file('Plans.rocl');

let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};
const until = async (probe, ms) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 20))) if (await probe()) return true;
  return false;
};

let log = '';
const dev = spawn(boink, ['dev', `--roc=${roc}`, '-j1', `--port=${port}`, '--max-seconds=1200', path.join(app, 'app.roc')], { cwd: host });
for (const out of [dev.stdout, dev.stderr]) out.on('data', (d) => (log += d));
const builds = () => [...log.matchAll(/build (\d+) (ok|failed) in (\d+) ms/g)].length;
const browser = await chromium.launch({ env: browserEnv() });
try {
  check(await until(() => / ok in /.test(log) && existsSync(path.join(app, '.boink/app/Rules.roc')), 900000), 'the first build');
  const page = await browser.newPage();
  page.on('console', (m) => (log += `page: ${m.text()}\n`));
  await page.goto(`http://localhost:${port}/`);
  const seen = async () => {
    const text = (await page.evaluate(() => document.getElementById('status')?.textContent).catch(() => '')) ?? '';
    const [, state, steps] = /^(.*) steps=(\d+)/.exec(text) ?? [];
    const sides = [...text.matchAll(/peasant=(\d+) hash=(\d+)/g)].map((m) => ({ food: Number(m[1]), hash: m[2] }));
    return { text, state, steps: Number(steps), sides };
  };
  const mark = () => page.evaluate(() => (window.same = true));
  const same = () => page.evaluate(() => window.same === true).catch(() => false);
  check(await until(async () => (await seen()).state === 'ready' && (await seen()).steps > 0, 120000), `the game runs: ${(await seen()).text}`);
  await mark();

  // No build, the same page, and `changed` holds.
  const values = async (what, saved, changed) => {
    const old = builds();
    const before = await seen();
    const ok = await until(async () => changed(await seen(), before), 90000);
    const ms = Date.now() - saved;
    check(ok && builds() === old && (await same()), `${what}: no build, the same page: ${(await seen()).text} (${ms} ms)`);
  };
  let before = await seen();
  let saved = rules('cost: { food: 50 }, eats: 1, capture', 'cost: { food: 60 }, eats: 1, capture');
  await values('a peasant costs more', saved, (s) => s.sides.every((x, i) => x.food === 60 && x.hash !== before.sides[i].hash) && s.steps >= before.steps);
  before = await seen();
  saved = nations('Rules.names.pikeman, 15', 'Rules.names.pikeman, 30');
  await values('a share of Karsk', saved, (s) => s.sides[0].hash === before.sides[0].hash && s.sides[1].hash !== before.sides[1].hash);
  before = await seen();
  saved = maps('seed: 7', 'seed: 8');
  await new Promise((r) => setTimeout(r, 3000));
  await values('a map', saved, (s) => s.sides[1].hash === before.sides[1].hash && s.steps > before.steps);
  before = await seen();
  saved = plans('think: 60', 'think: 80');
  await new Promise((r) => setTimeout(r, 3000));
  await values('a level of the computer', saved, (s) => s.sides[1].hash === before.sides[1].hash && s.steps > before.steps);

  const old = builds();
  rules('hp: 40, speed: 1.4', 'hp: 0, speed: 1.4');
  check((await until(() => builds() === old + 1, 600000)) && /Rules\.rocl:\d+:\d+/.test(log), `a unit with no hp is an error at its line: ${/Rules\.rocl:\d+:\d+.*/.exec(log)?.[0]}`);
  check((await same()) && (await seen()).state === 'ready', 'the page goes on');
  before = await seen();
  rules('hp: 0, speed: 1.4', 'hp: 41, speed: 1.4');
  check(await until(async () => builds() === old + 2 && !(await same()) && (await seen()).state === 'ready', 900000), 'the repaired file builds');
  check(await until(async () => (await seen()).steps >= before.steps && (await seen()).sides[0]?.food === 60 && (await seen()).sides[0]?.hash !== before.sides[0].hash, 60000), `the game goes on with the new rules: ${(await seen()).text}`);
} finally {
  writeFileSync(path.join(app, 'dev.log'), log);
  await browser.close();
  dev.kill('SIGTERM');
}
if (fails) console.log(log);
process.exit(fails ? 1 : 0);
