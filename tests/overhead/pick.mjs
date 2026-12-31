// The time of one `Overhead.pick` of 10,000 entities that are all in the box, in wasm (pick/app.roc
// on the platform of tests/copies, --opt=speed). The bar of the design is 1 ms. Run by
// tests/overhead/run.sh: node pick.mjs <pick.wasm>
import { readFileSync } from 'node:fs';
import os from 'node:os';

// The host of the copy check writes one line after each case and count of entities.
let memory;
let last = performance.now();
const spans = new Map();
const env = {
  js_write: (ptr, len) => {
    const line = new TextDecoder().decode(new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0));
    const [name, entities] = line.split(' ');
    spans.set(`${name} ${entities}`, performance.now() - last);
    last = performance.now();
  },
  js_fail: (ptr, len) => {
    console.error(new TextDecoder().decode(new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0)));
    process.exit(3);
  },
};
const { instance } = await WebAssembly.instantiate(readFileSync(process.argv[2]), { env });
memory = instance.exports.memory;
// 6 warm-up turns and 8 counted ones, of 200 picks.
const picks = 14 * 200;
let best = Infinity;
for (let run = 0; run < 5; run++) {
  spans.clear();
  last = performance.now();
  instance.exports.copies_run();
  best = Math.min(best, (spans.get('1 10000') - spans.get('0 10000')) / picks);
}
const ok = best <= 1;
console.log(`${ok ? 'PASS' : 'FAIL'} a pick of 10,000 entities takes ${best.toFixed(3)} ms of wasm (best of 5, load ${os.loadavg()[0].toFixed(0)} on ${os.cpus().length} CPUs)`);
process.exit(ok ? 0 : 1);
