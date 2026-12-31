// Runs the program of tests/drove (a file for x64 or wasm32) with each argument and judges its sums.
// Usage: node judge.mjs FILE JOBS ARGUMENT... An argument is 100 * the interruption + the seed.
// With WORDS=<file>, it writes the hashes of the places there, one line for each argument.
import { execFile } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { Worker, isMainThread, parentPort, workerData } from "node:worker_threads";

const kinds = ["cross", "wolf", "thunder", "slide", "bridge", "snow", "change"];
const animals = 10000;
// How many must flee at once.
const flee = { wolf: 200, thunder: 9900, slide: 1 };

function judge(arg, words) {
  const kind = kinds[Math.floor(arg / 100)];
  const [walked, turns, seen, close, inside, stuck, stuckLong, walls, wallsStuck, longest, , home, strays, scared, idle] =
    words.filter((w) => w >> 56n === 7n).map((w) => Number(w & 0xffffffffffffffn));
  const share = (a, b) => (100 * a) / b;
  const limits = [
    ["they come home", home, ">=", animals - 10],
    ["animals far from their flock at the end", strays, "<=", 20],
    ["steps straight back, in percent", share(turns, walked), "<=", 0.1],
    ["animals closer than 0.7 m to another, in percent", share(close, seen), "<=", 20],
    ["animals closer than 0.45 m to another, in percent", share(inside, seen), "<=", 1],
    ["the longest stand on the way, in s", longest * 5, "<=", 10],
    ["animals that stood for 10 s", stuckLong, "<=", 10],
    // A queue at the bridge, the ford or the pass holds one for that long. Free ground beside it must not.
    ["animals that stood 5 s beside free ground toward their goal", idle, "<=", 0],
    ["animals without a way for 5 s, in 1,000 checks", (1000 * stuck) / seen, "<=", 0.5],
    ["animals that stand in a wall", wallsStuck, "<=", 0],
    ["animals that flee at once", scared, ">=", kind === "slide" && arg % 2 === 0 ? 0 : (flee[kind] ?? 0)],
  ];
  const broken = limits.filter(([, value, sign, limit]) => !(sign === "<=" ? value <= limit : value >= limit));
  const line = `${kind} ${arg % 100}: home ${home}, far ${strays}, back ${share(turns, walked).toFixed(3)} %, near ${share(close, seen).toFixed(1)} %, inside ${share(inside, seen).toFixed(2)} %, stood 5 s ${stuck} (${idle} beside free ground), 10 s ${stuckLong}, longest ${longest * 5} s, walls ${walls}, fled ${scared}`;
  console.log(`${broken.length ? "FAIL" : "PASS"} drove ${line}`);
  for (const [what, value, sign, limit] of broken) console.log(`  ${what}: ${value}, limit ${sign} ${limit}`);
  return broken.length === 0;
}

async function runWasm(file, arg) {
  const words = [];
  let memory;
  const env = {
    js_emit: (w) => void words.push(BigInt.asUintN(64, w)),
    js_fail: (p, n) => {
      throw new Error(new TextDecoder().decode(new Uint8Array(memory.buffer, p >>> 0, n >>> 0)));
    },
  };
  const { instance } = await WebAssembly.instantiate(readFileSync(file), { env });
  memory = instance.exports.memory;
  instance.exports.det_run(arg);
  return words.filter((w) => w >> 56n > 2n);
}

// The host for x64 takes the count of its arguments as the number.
const runNative = (file, arg) =>
  new Promise((done, fail) =>
    execFile(file, Array(arg).fill("x"), { maxBuffer: 1 << 30 }, (error, out) =>
      error ? fail(error) : done(out.trim().split("\n").map((l) => BigInt("0x" + l)).filter((w) => w >> 56n > 2n)),
    ),
  );

const inWorker = (file, arg) =>
  new Promise((done, fail) => {
    const worker = new Worker(new URL(import.meta.url), { workerData: { file, arg } });
    worker.on("message", done);
    worker.on("error", fail);
  });

if (isMainThread) {
  const [file, jobs, ...rest] = process.argv.slice(2);
  const args = rest.map(Number);
  const results = new Map();
  const queue = [...args];
  await Promise.all(
    Array.from({ length: Number(jobs) }, async () => {
      for (let arg = queue.shift(); arg !== undefined; arg = queue.shift())
        results.set(arg, await (file.endsWith(".wasm") ? inWorker(file, arg) : runNative(file, arg)));
    }),
  );
  const good = args.map((arg) => judge(arg, results.get(arg)));
  if (process.env.WORDS)
    writeFileSync(process.env.WORDS, args.map((arg) => `${arg} ${results.get(arg).filter((w) => w >> 56n === 4n).map((w) => w.toString(16)).join(" ")}\n`).join(""));
  process.exit(good.every(Boolean) ? 0 : 1);
} else parentPort.postMessage(await runWasm(workerData.file, workerData.arg));
