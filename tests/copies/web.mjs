// The copy checks of the browser checks (T2 and T3 of the perf-010 review), shared by
// tests/<check>/*_web.mjs. A check adds `copyProbe` as an init script after its own probe and
// calls `copyChecks` at the end of its measured turns (from its last `probeStats(100)`):
//
// | Check | Bar |
// | --- | --- |
// | bytes | each turn with at most `allocs` allocations (2: the model box and the reports list of the check host; 5 in a game on `Kit`, whose turn has 3 more) requests at most `bytes` bytes: one store copy inside that allowance fails |
// | largest | the largest single request since the reset (frame counter `largest`, `stat_all(29)`) is at most `bytes`; skipped on a host with no such counter (roc-boink 0.0.9) |
// | catch-up | (`catchUp`) a turn that owes 5 steps or more (the time of the turn moved on) allocates as a turn of one step: `max_steps` runs and nothing is copied |
//
// The bounds are for --opt=speed builds; with `log: true` (dev builds) the numbers are logged only.

// The most bytes of one turn with at most `allocs` allocations (2 if not given), per check: the bytes measured on
// 2026-12-26 (roc-boink 0.0.9 web check host, --opt=speed; the same in every turn: the model box
// and the reports list) and 25 % more, up to a multiple of 256. A copy of a store of 1,000
// entities is above each. Raise a bound only with the approval of the maintainer.
export const BOUNDS = {
  b0: { bytes: 1024, measured: 772 },
  cloth: { bytes: 2560, measured: 1924 },
  crowd: { bytes: 1280, measured: 980 },
  cull: { bytes: 1280, measured: 820 },
  fluid: { bytes: 1536, measured: 1060 },
  // The allowance of 5 allocations (before: 2) waits for the user.
  pile: { bytes: 3584, measured: 2740, allocs: 5 },
  prophunt: { bytes: 5120, measured: 3892, allocs: 5 },
  prophunt3d: { bytes: 7168, measured: 5572 },
  rays: { bytes: 1024, measured: 772 },
  smoke: { bytes: 1024, measured: 676 },
  solid: { bytes: 1280, measured: 884 },
  sparks: { bytes: 1280, measured: 884, allocs: 5 },
};

// An init script (runs in the page). It wraps the `frame` export that the check's own probe
// gives (so it must be added after that probe) and keeps, for each turn, the allocations and
// bytes of the host (`stat_allocs`, `stat_alloc_bytes`). `probeStats(100)` of the check also
// clears its turns. `jump(ms)` moves the time of every later turn on by `ms` (word 4 and 5 of
// the turn's `fixed` list: `now_ns`), so the next turn owes that much more.
export function copyProbe() {
  const cp = (window.copyProbe = { turns: [], offset: 0n, pending: 0n, take: () => cp.turns.splice(0), jump: (ms) => (cp.pending += BigInt(Math.round(ms * 1e6))) });
  const real = WebAssembly.instantiate;
  WebAssembly.instantiate = async (m, imports) => {
    const r = await real(m, imports);
    const x = r?.exports;
    if (!x || typeof x.frame !== 'function' || !x.memory) return r;
    if (window.probeStats) {
      const stats = window.probeStats;
      window.probeStats = (k) => {
        if (k >= 100) cp.turns = [];
        return stats(k);
      };
    }
    const inner = x.frame;
    const frame = (v) => {
      if (v <= 1) return inner(v);
      const jumped = cp.pending > 0n;
      cp.offset += cp.pending;
      cp.pending = 0n;
      if (cp.offset > 0n) {
        const fixed = new Uint32Array(x.memory.buffer, v, 2)[0];
        const view = new DataView(x.memory.buffer, fixed + 16, 8);
        view.setBigUint64(0, view.getBigUint64(0, true) + cp.offset, true);
      }
      const out = inner(v);
      cp.turns.push({ allocs: x.stat_allocs?.() ?? -1, bytes: x.stat_alloc_bytes?.() ?? -1, jumped });
      return out;
    };
    return r instanceof WebAssembly.Instance ? { exports: { ...x, frame } } : { ...r, exports: { ...x, frame } };
  };
}

const histogram = (l) => [...l.reduce((m, v) => m.set(v, (m.get(v) ?? 0) + 1), new Map())].sort((a, b) => b[1] - a[1]);

// The bytes and largest checks over the turns since the check's last reset. `check(ok, what)`
// is the check's own. Gives { base, most } for a later compare.
export async function copyChecks(page, check, name, { log = false, from = null, largest: withLargest = true } = {}) {
  const bound = BOUNDS[name].bytes;
  const turns = from ?? (await page.evaluate(() => window.copyProbe.take()));
  const largest = await page.evaluate(() => window.probeStats(29));
  const few = BOUNDS[name].allocs ?? 2;
  const base = turns.filter((t) => !t.jumped && t.allocs >= 0 && t.allocs <= few);
  const most = base.reduce((m, t) => Math.max(m, t.bytes), 0);
  const known = base.length > 0 && base.every((t) => t.bytes >= 0);
  console.log(`copies ${name}: ${turns.length} turns, ${base.length} with at most ${few} allocations; bytes of those ${JSON.stringify(histogram(base.map((t) => t.bytes)).slice(0, 6))}, most ${most} (bound ${bound}); largest request since the reset ${largest}`);
  if (log) return { base, most };
  check(known, `copies: the host gives the bytes of each turn (stat_alloc_bytes) for ${base.length} turns`);
  check(most <= bound, `copies: a turn with at most ${few} allocations requests at most ${bound} bytes (most ${most})`);
  // An old host (roc-boink 0.0.9) has no counter 29: stat_all gives 0 while turns allocate.
  if (!withLargest) console.log(`copies ${name}: largest is logged only here (a snapshot turn requests the snapshot bytes)`);
  else if (largest === 0 && most > 0) console.log(`copies ${name}: SKIP largest: this host has no frame counter "largest" (roc-boink after 0.0.9)`);
  else check(largest <= bound, `copies: the largest single request since the reset is at most ${bound} bytes (${largest})`);
  return { base, most };
}

// The catch-up check: move the time on by `ms` (5 steps or more), wait for that turn, and
// compare it with the turns of one step before it.
export async function catchUp(page, check, name, ms, { log = false } = {}) {
  const sleep = (t) => new Promise((r) => setTimeout(r, t));
  await page.evaluate(() => window.copyProbe.take());
  await sleep(500);
  await page.evaluate((m) => window.copyProbe.jump(m), ms);
  await sleep(500);
  const turns = await page.evaluate(() => window.copyProbe.take());
  const jump = turns.find((t) => t.jumped);
  const before = turns.filter((t) => !t.jumped && t.allocs >= 0);
  const most = before.reduce((m, t) => Math.max(m, t.allocs), 0);
  const few = BOUNDS[name].allocs ?? 2;
  const bytes = before.filter((t) => t.allocs <= few).reduce((m, t) => Math.max(m, t.bytes), 0);
  console.log(`copies ${name}: catch-up turn of ${ms} ms: ${JSON.stringify(jump)}; other turns: allocations ${JSON.stringify(histogram(before.map((t) => t.allocs)).slice(0, 4))}, most bytes of a turn with at most ${few} allocations ${bytes}`);
  if (log) return;
  if (!check(jump !== undefined, `copies: a turn after the time moved on by ${ms} ms`)) return;
  check(jump.allocs >= 0 && jump.allocs <= Math.max(most, few), `copies: the catch-up turn allocates as a turn of one step (${jump.allocs}, others at most ${most})`);
  check(jump.bytes <= Math.max(bytes, BOUNDS[name].bytes), `copies: the catch-up turn requests no more bytes than the bound (${jump.bytes}, bound ${Math.max(bytes, BOUNDS[name].bytes)})`);
}
