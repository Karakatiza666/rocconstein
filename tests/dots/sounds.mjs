// The sounds of tests/dots/sounds in a browser. A worklet between the mixer and the output records
// all samples. Each click starts on the sample of its step: 735 samples to a step at 44.1 kHz.
//   node sounds.mjs <dist>
import { check, failed, open, sleep, until } from './page.mjs';

const recorder = `registerProcessor('recorder', class extends AudioWorkletProcessor {
  constructor() { super(); this.n = 0; this.b = new Float32Array(2400); }
  process([input]) {
    for (let i = 0; i < 128; i++) {
      this.b[this.n++] = input[0]?.[i] ?? 0;
      if (this.n === 2400) { this.port.postMessage([currentFrame + i - 2399, this.b]); this.b = new Float32Array(2400); this.n = 0; }
    }
    return true;
  }
});`;
const listen = () => {
  window.heard = [];
  window.rate = 0;
  const { connect } = AudioNode.prototype;
  AudioNode.prototype.connect = function (to, ...rest) {
    if (!(to instanceof AudioDestinationNode)) return connect.call(this, to, ...rest);
    window.rate = this.context.sampleRate;
    this.context.audioWorklet.addModule('/recorder.js').then(() => {
      const r = new AudioWorkletNode(this.context, 'recorder', { outputChannelCount: [2] });
      r.port.onmessage = ({ data }) => heard.push(data);
      connect.call(this, r);
      connect.call(r, to);
    });
  };
};

const t = await open(process.argv[2], { width: 320, height: 240, init: [listen], files: { '/recorder.js': recorder } });
check(await until(async () => (await t.text('status')) === 'ready'), 'the game starts');
await t.page.click('canvas');
check(await until(() => t.page.evaluate(() => heard.some(([, b]) => b.some((v) => v)))), 'a click on the page turns the sound on');
// The mixer sets its clock in the first second.
await sleep(1500);
const mark = await t.page.evaluate(() => heard.length);
await sleep(6000);
const parts = await t.page.evaluate((m) => heard.slice(m).map(([at, b]) => [at, [...b]]), mark);
check(parts.length > 100 && parts.every(([at], i) => i === 0 || at === parts[i - 1][0] + 2400), `the recording has no gap (${parts.length} parts)`);

// The first sample of each click after silence, and the height of the click. The mixer raises a
// voice from 0 in its first samples.
const all = parts.flatMap(([, b]) => b);
const starts = [];
for (let i = 1, quiet = 0; i < all.length - 240; i++) {
  if (Math.abs(all[i]) > 1e-5 && quiet > 240) starts.push([i, Math.max(...all.slice(i, i + 240).map(Math.abs))]);
  quiet = Math.abs(all[i]) > 1e-5 ? 0 : quiet + 1;
}
const loud = Math.max(...starts.map(([, h]) => h));
const kind = starts.map(([, h]) => (h > loud * 0.6 ? 'high' : 'low'));
check(starts.length >= 28 && kind.every((k, i) => i === 0 || k !== kind[i - 1]), `the two clicks take turns (${starts.length} clicks)`);
const step = (await t.page.evaluate(() => rate)) / 60;
// How far each distance of two clicks in a row is from that of their steps. The clock of the mixer
// corrects itself when the machine is late, which moves one distance and not those after it.
const off = starts.slice(1).map(([at], i) => Math.round(at - starts[i][0] - (kind[i] === 'low' ? 7 : 17) * step));
const exact = off.filter((n) => Math.abs(n) <= 1).length;
check(off.length > 0 && exact >= off.length * 0.75, `the clicks start on the sample of their step (${exact} of ${off.length} distances, off by ${off.join(' ')})`);
check(t.errors.length === 0 && t.missing.size === 0, `no error (${[...t.errors, ...t.missing].join('; ')})`);
await t.close();
process.exit(failed() ? 1 : 0);
