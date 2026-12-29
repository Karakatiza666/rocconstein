// tests/save/worker.roc in headless Chromium: a physics world in a real Web Worker, chosen by
// phys-auto, saved to the IndexedDB of the page.
//   node worker.mjs <checkout> <dist of worker.roc>
// Checks: after a load, on the same page and after a reload, the world has at each step the hash
// that it had before, and it has one rope. 20 loads start no worker and keep the memory of the
// browser flat. A world that moves to a new service leaves no worker behind. Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';

const [boink, dist] = process.argv.slice(2).map((p) => path.resolve(p));
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { chromium } = await import(process.env.PW);
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};

const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json' };
const server = http.createServer((req, res) => {
  const { pathname } = new URL(req.url, 'http://x');
  const file = path.posix.normalize(pathname.endsWith('/') ? `${pathname}index.html` : pathname);
  let body;
  try {
    body = readFileSync(path.join(dist, file));
  } catch {
    return res.writeHead(404).end();
  }
  res.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-store' }).end(body);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const url = `http://127.0.0.1:${server.address().port}/`;

const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
page.setDefaultTimeout(600000);
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && errors.push(`${m.text()} ${m.location().url}`));
let workers = 0;
// Every worker sends each message 60 ms late, so that answers come after the turn that needs
// them and the game holds.
page.on('worker', (w) => {
  workers++;
  w.evaluate(() => {
    const send = self.postMessage.bind(self);
    self.postMessage = (...args) => setTimeout(() => send(...args), 60);
  }).catch(() => {});
});

const textIn = (id) => page.evaluate((i) => document.getElementById(i)?.textContent ?? '', id);
// The numbers of the line: `step 12 compared 0 .. at 123`.
const state = async () => Object.fromEntries([...(await textIn('line')).matchAll(/(\w+) (\d+|-)/g)].map(([, k, v]) => [k, v]));
const until = async (probe, ms = 600000) => {
  for (const end = Date.now() + ms; Date.now() < end; await page.waitForTimeout(100)) if (await probe()) return true;
  return false;
};
const step = async (n) => until(async () => +(await state()).step >= n);
const note = (want) => until(async () => want.test(await textIn('note')));

await page.goto(url);
check(await note(/^ready$/), `the world starts in its Worker ("${await textIn('note')}", ${workers} workers)`);
await step(100);
await page.click('#save');
check(await note(/^saved \d/), `a save is stored ("${await textIn('note')}")`);
// The view, which has the hashes, is some steps behind.
await step(420);
const before = (await state()).at;
check(before !== '-', `the world has the hash ${before} at step 400`);
await page.click('#load');
check(await note(/^loaded at step \d/), `the save loads into the running world ("${await textIn('note')}")`);
await step(460);
let now = await state();
check(+now.compared > 100 && now.different === '0', `${now.compared} steps after the load have the hashes of before, ${now.different} differ`);
check(+now.holds > 0, `answers came late: the game held ${now.holds} times`);
check(now.joints === '1', `the world has one rope (a new joint takes slot ${now.joints})`);
// A second load while the answer for the last step is on its way.
await page.click('#load');
await note(/^loaded at step \d/);
await until(async () => (await state()).loads === '2');
await step(460);
now = await state();
check(now.different === '0' && now.joints === '1', `after a second load, ${now.compared} steps compared, ${now.different} differ, ${now.holds} holds`);

// The memory of the browser and its workers: the resident size of the processes under this one.
const residentMb = () => {
  const procs = readdirSync('/proc').filter((d) => /^\d+$/.test(d)).flatMap((pid) => {
    try {
      const status = readFileSync(`/proc/${pid}/status`, 'utf8');
      return [{ pid: +pid, parent: +status.match(/^PPid:\s+(\d+)/m)[1], kb: +(status.match(/^VmRSS:\s+(\d+)/m)?.[1] ?? 0) }];
    } catch {
      return [];
    }
  });
  const under = (parent) => procs.filter((p) => p.parent === parent).reduce((sum, p) => sum + p.kb + under(p.pid), 0);
  return under(process.pid) / 1024;
};
const loads = async (to) => {
  for (let n = +(await state()).loads + 1; n <= to; n++) {
    await page.click('#load');
    await until(async () => +(await state()).loads >= n);
    await step(+(await state()).step + 30);
  }
};
// The first loads grow the heaps to their size.
await loads(7);
const [workersBefore, mbBefore] = [page.workers().length, residentMb()];
await loads(27);
now = await state();
const [workersAfter, mbAfter] = [page.workers().length, residentMb()];
check(now.loads === '27' && workersAfter === workersBefore, `20 loads keep the workers: ${workersBefore} before, ${workersAfter} after`);
check(mbAfter - mbBefore < 50, `20 loads keep the memory: ${mbBefore.toFixed(0)} MB before, ${mbAfter.toFixed(0)} MB after`);
check(now.different === '0' && now.joints === '1', `after ${now.loads} loads, ${now.compared} steps compared, ${now.different} differ`);

for (let n = 28; n <= 30; n++) {
  await page.click('#move');
  await until(async () => +(await state()).loads >= n);
  await step(150);
}
now = await state();
check(await until(async () => page.workers().length === workersAfter, 10000), `3 worlds in new services leave no worker behind: ${page.workers().length} run`);
check(now.different === '0' && now.joints === '1', `the new worlds have the hashes of the first one (${now.compared} steps compared, ${now.different} differ)`);

await page.reload();
check(await note(/^ready$/), 'after a reload of the page, the world starts');
await page.click('#load');
check(await note(/^loaded at step \d/), `the stored save loads ("${await textIn('note')}")`);
await step(420);
now = await state();
check(now.at === before && now.joints === '1', `after a reload, the hash at step 400 is ${now.at} (${before} before)`);
check(errors.length === 0, `no error on the page (${[...new Set(errors)].slice(0, 5).join('; ')})`);
await browser.close();
server.close();
console.log(fails === 0 ? 'worker save: all checks passed' : `worker save: ${fails} checks failed`);
process.exit(fails === 0 ? 0 : 1);
