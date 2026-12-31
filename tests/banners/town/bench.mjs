// The times of the steps of bench.roc in wasm: the milliseconds between two words of the program.
// A step has two parts: `Town.step`, and the work on the fields of paths that the game gives a budget.
// The simulation is the same in each run, so the shortest time of a step over the runs is its
// time without the other work of the machine.
import { readFileSync } from "node:fs";

const module = new WebAssembly.Module(readFileSync(process.argv[2]));
const runs = 7;

function run() {
  let memory;
  const at = [];
  const words = [];
  const env = {
    js_emit: (word) => {
      at.push(performance.now());
      words.push(BigInt.asUintN(64, word));
    },
    js_fail: (ptr, len) => {
      console.error(new TextDecoder().decode(new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0)));
      process.exit(3);
    },
  };
  const instance = new WebAssembly.Instance(module, { env });
  memory = instance.exports.memory;
  instance.exports.det_run(0);
  // The first word is after the start, the last two are counts.
  const steps = [];
  for (let i = 1; i < at.length - 2; i++) steps.push(at[i] - at[i - 1]);
  return { steps, peasants: words[1], houses: words[words.length - 2] };
}

const first = run();
const times = first.steps;
for (let n = 1; n < runs; n++) run().steps.forEach((ms, i) => (times[i] = Math.min(times[i], ms)));
function told(name, part) {
  const steps = times.filter((_, i) => i % 2 === part).sort((a, b) => a - b);
  const pick = (p) => steps[Math.min(steps.length - 1, Math.floor(steps.length * p))].toFixed(2);
  return `${name}: median ${pick(0.5)} ms, p90 ${pick(0.9)} ms, max ${pick(1)} ms`;
}
console.log(`${times.length / 2} steps, ${first.peasants} peasants, ${first.houses} buildings, least of ${runs} runs. ${told("town", 0)}. ${told("paths", 1)}`);
