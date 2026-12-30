// The walk of tests/trek in headless Chromium: what a run of it measures. `walk` opens the page
// and plays to the last step of the pilot. Options:
// - `speed`: how much faster than real time the clock of the page runs,
// - `late`: each answer of the cell services waits this many ms, `[least, most]`,
// - `cut`: `[from, to]` in ms of real time from the first job: answers in it come empty, as those
//   of a load that fails.
// - `init`: scripts that run first in the page, and `serve`: see `open`.
import { open, sleep, until } from '../dots/page.mjs';

function probe({ speed, late, cut }) {
  const p = (window.probe = { turns: [], cells: 0, failed: 0, allocs: 0 });
  const raf = window.requestAnimationFrame.bind(window);
  const now = performance.now.bind(performance);
  const start = now();
  const clock = (t) => start + (t - start) * speed;
  if (speed !== 1) performance.now = () => clock(now());
  window.requestAnimationFrame = (f) => raf((t) => f(clock(t)));
  // The answers of a service, in their order, later or empty.
  const slot = Object.getOwnPropertyDescriptor(Worker.prototype, 'onmessage');
  let first = 0;
  Object.defineProperty(Worker.prototype, 'onmessage', {
    get() {
      return slot.get.call(this);
    },
    set(f) {
      let before = Promise.resolve();
      slot.set.call(this, f && function (e) {
        if (!e.data?.bytes || e.data.ms === undefined) return void (before = before.then(() => f.call(this, e)));
        first ||= now();
        const since = now() - first;
        const lost = cut && since > cut[0] && since < cut[1];
        if (lost) p.failed++;
        else p.cells++;
        const answer = lost ? { data: { ...e.data, bytes: new Uint8Array(0) } } : e;
        const wait = late ? new Promise((r) => setTimeout(r, late[0] + Math.random() * (late[1] - late[0]))) : null;
        before = Promise.all([before, wait]).then(() => f.call(this, answer));
      });
    },
  });
  const real = WebAssembly.instantiate;
  const wrap = (r) => {
    const x = (r.instance ?? r).exports;
    if (!x.frame) return r;
    const frame = (v) => {
      const t = now();
      const out = x.frame(v);
      p.turns.push([t, now() - t, x.stat_allocs?.() ?? -1]);
      p.memory = x.memory.buffer.byteLength;
      return out;
    };
    const instance = { exports: { ...x, frame } };
    return r.instance ? { module: r.module, instance } : instance;
  };
  WebAssembly.instantiate = async (m, i) => wrap(await real(m, i));
  const streaming = WebAssembly.instantiateStreaming;
  WebAssembly.instantiateStreaming = async (m, i) => wrap(await streaming(m, i));
}

export async function walk(dist, options = {}) {
  const o = { speed: 1, late: null, cut: null, init: [], width: 1280, height: 860, ...options };
  const game = await open(dist, { width: o.width, height: o.height, init: [...o.init, { content: `(${probe})(${JSON.stringify(o)})` }], serve: o.serve });
  return { ...game, state: async () => (await game.text('state')).split(' ') };
}
export { sleep, until };
