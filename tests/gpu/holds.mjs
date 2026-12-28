// The rules that the frames of a case keep on every GPU, whatever its rounding. The cases give
// them in Roc (Holds.roc). A rule reads records of `stride` bytes in `buffer`, `count` of them
// from record `first`, and in each the `words` F32 at byte `at`. `live` leaves out the records
// whose word at `live.at` is below `live.low` or above `live.high`, as F32 or (`live.whole`) as U32.
// A record with NaN there stays, so that it breaks the rule.

// Why each frame breaks its rules, and how many rules were read.
export function broken(c, frames) {
  let count = 0;
  const problems = [];
  c.frames.forEach((frame, i) => {
    for (const rule of frame.holds ?? []) {
      count++;
      const gpu = records(rule, Buffer.from(frames[i][rule.buffer], 'hex'));
      const cpu = records(rule, Buffer.from(frame.expect[rule.buffer], 'hex'));
      const problem = RULES[rule.rule](rule, gpu, cpu);
      if (problem) problems.push(`frame ${i + 1}, ${rule.name}: ${problem}`);
    }
  });
  return { count, problems };
}

function records({ stride, first, count, at, words, live }, bytes) {
  const out = [];
  for (let i = first; i < first + count; i++) {
    const own = i * stride;
    if (live) {
      const v = live.whole ? bytes.readUInt32LE(own + live.at) : bytes.readFloatLE(own + live.at);
      if (v < live.low || v > live.high) continue;
    }
    out.push({ i, v: Array.from({ length: words }, (_, k) => bytes.readFloatLE(own + at + 4 * k)) });
  }
  return out;
}

const length = (v) => Math.hypot(...v);
const minus = (a, b) => a.map((x, k) => x - b[k]);
// NaN is not within any limits.
const within = (x, { low, high }) => x >= low && x <= high;
const limits = ({ low, high }) => `not from ${low} to ${high}`;

// The first record of a rule that `measure` finds outside of the limits.
const each = (measure) => (rule, gpu) => {
  for (const r of gpu) {
    const x = measure(r.v);
    if (!within(x, rule)) return `${x} at record ${r.i}, ${limits(rule)}`;
  }
};

const RULES = {
  // The least and the largest of the words.
  range: (rule, gpu) => each((v) => v.find((x) => !within(x, rule)) ?? rule.low)(rule, gpu),
  // The length of the words as a vector.
  length: each(length),
  // The gap of every two balls: record i has the radius sizes[i - first]. Below 0 they overlap.
  gaps(rule, gpu) {
    for (const a of gpu) for (const b of gpu) {
      if (b.i <= a.i) continue;
      const gap = length(minus(a.v, b.v)) - rule.sizes[a.i - rule.first] - rule.sizes[b.i - rule.first];
      if (!within(gap, rule)) return `${gap} between ${a.i} and ${b.i}, ${limits(rule)}`;
    }
  },
  // Every record is within `high` of the same record of the CPU, and the same records are live.
  place(rule, gpu, cpu) {
    if (gpu.map((r) => r.i).join() !== cpu.map((r) => r.i).join()) return 'other records are live than on the CPU';
    for (let k = 0; k < gpu.length; k++) {
      const d = length(minus(gpu[k].v, cpu[k].v));
      if (!(d <= rule.high)) return `record ${gpu[k].i} is ${d} from its place on the CPU, above ${rule.high}`;
    }
  },
  // The mean of the vectors is within `high` of that of the CPU: the momentum of equal masses.
  mean(rule, gpu, cpu) {
    const mean = (rs) => rs.reduce((sum, r) => sum.map((x, k) => x + r.v[k] / rs.length), Array(rule.words).fill(0));
    if (!gpu.length || !cpu.length) return 'no record is live';
    const d = length(minus(mean(gpu), mean(cpu)));
    if (!(d <= rule.high)) return `the mean is ${d} from that of the CPU, above ${rule.high}`;
  },
  // The mean of the squares, over that of the CPU: the energy of equal masses.
  energy(rule, gpu, cpu) {
    const mean = (rs) => rs.reduce((sum, r) => sum + length(r.v) ** 2 / rs.length, 0);
    const share = mean(gpu) / mean(cpu);
    if (!within(share, rule)) return `the energy is ${share} of that of the CPU, ${limits(rule)}`;
  },
};
