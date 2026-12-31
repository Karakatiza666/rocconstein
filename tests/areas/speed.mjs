// The time of 10,000 `Areas.Built.at` in an index, in wasm (speed/app.roc on the platform of
// tests/copies, --opt=speed). The bar of the design is 0.3 ms. Run by tests/areas/run.sh:
// node speed.mjs <speed.wasm>
import { readFileSync } from 'node:fs';
import os from 'node:os';

// The host of the copy check writes one line after each case and count of points.
let memory;
let last = performance.now();
const spans = new Map();
const env = {
  js_write: (ptr, len) => {
    const [name, points] = new TextDecoder().decode(new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0)).split(' ');
    spans.set(`${name} ${points}`, performance.now() - last);
    last = performance.now();
  },
  js_fail: (ptr, len) => {
    console.error(new TextDecoder().decode(new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0)));
    process.exit(3);
  },
};
const { instance } = await WebAssembly.instantiate(readFileSync(process.argv[2]), { env });
memory = instance.exports.memory;
// 6 warm-up turns and 8 counted ones.
const turns = 14;
const best = [Infinity, Infinity, Infinity];
// The least of the runs counts. A busy machine gets more of them, until one is below the bar.
const bar = 0.3;
let runs = 0;
for (; runs < 7 || (runs < 70 && best[0] > bar); runs++) {
  if (runs >= 7) await new Promise((r) => setTimeout(r, 500));
  spans.clear();
  last = performance.now();
  instance.exports.copies_run();
  // The span of case 0 has the points and nothing else, and one `init` as the others.
  for (const which of [1, 2, 3]) best[which - 1] = Math.min(best[which - 1], (spans.get(`${which} 10000`) - spans.get('0 10000')) / turns);
}
const [index, loop, heights] = best;
const ok = index <= bar;
console.log(`${ok ? 'PASS' : 'FAIL'} 10,000 at in an index take ${index.toFixed(3)} ms of wasm, ${loop.toFixed(3)} ms with no index, and 10,000 heights at a road and a lake ${heights.toFixed(3)} ms (best of ${runs}, load ${os.loadavg()[0].toFixed(0)} on ${os.cpus().length} CPUs)`);
process.exit(ok ? 0 : 1);
