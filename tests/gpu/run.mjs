// The GPU twin check: replays each case that the Roc modules here print on WebGPU (headless
// Chromium) and compares it with the CPU executor. Run by
// tests/gpu/run.sh: node run.mjs <roc-boink checkout> <dump of roc test>
//
// On SwiftShader, every word of the buffers of a case is that of the CPU after each frame:
// SwiftShader rounds each operation as the CPU does. The frames run once more with 4 and with 5 of
// them in one command list, as in a turn with several steps, and give the same words.
// GPU=hw runs on the Vulkan device of the machine. WGSL lets a GPU round in other ways, and a long
// run makes such a difference large, so the bits of a run are not compared there. Each dispatch
// is checked alone, from the state of the reference before it (steps.mjs).
// On both, the frames must also keep the rules of the case, such as the height of a floor
// or the speed limit of a crowd (holds.mjs).
//
// CONTROL='from=>to' changes that text in every kernel (with GPU=hw not in the reference): the
// cases that use it must then fail.
// CONTROL=early runs all writes of a list before its first dispatch, as `queue.writeBuffer` does
// before a submit: the cases that write other data in each frame must then fail with several
// frames in a list.
import http from 'node:http';
import { createReadStream } from 'node:fs';
import path from 'node:path';
import { createInterface } from 'node:readline';
import { broken } from './holds.mjs';
import { steps } from './steps.mjs';

const [boink, dump] = process.argv.slice(2, 4).map((f) => path.resolve(f));
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { chromium } = await import(process.env.PW);
// The limits of steps.mjs. `ulps` is about twice the most that RDNA 3 needs.
const LIMITS = { samples: 8, ulps: 16 };

// A `dbg` line holds the case as it is, or as a quoted string.
function parse(line) {
  const quoted = line.indexOf('"CASE {');
  const text = quoted >= 0 ? JSON.parse(line.slice(quoted, line.lastIndexOf('"') + 1)) : line.slice(line.indexOf('CASE {'));
  return JSON.parse(text.slice(5));
}

// The words of a `core.Encoder` list as the records of the other cases: WriteBuffer (0x0201),
// DispatchGroups (0x0205) and DispatchIndirect (0x0209) with their entries.
// No case of this repository prints a `list` or a `draw`: tests/rocco/web.sh of roc-boink runs
// this file from its pinned checkout of this repository on its particle cases
// (tests/rocco/particles). Keep this decoder and the particle draw check below.
function decode(hex, kernels) {
  const list = Buffer.from(hex, 'hex');
  const u = (i) => list.readUInt32LE(4 * i);
  const out = [];
  for (let i = 1; 4 * i < list.length; ) {
    const op = u(i) & 0xffff;
    let len = u(i) >>> 16;
    let a = i + 1;
    if (!len) { len = u(i + 1); a = i + 2; }
    if (op === 0x0201) {
      out.push(['write', u(a), u(a + 1), list.subarray(4 * (a + 4), 4 * (a + 4) + u(a + 3)).toString('hex')]);
    } else if (op === 0x0205) {
      const n = u(a + 4);
      if (n !== kernels[u(a) - 1].slots.length) throw new Error('dispatch entries do not match the kernel');
      out.push(['dispatch', u(a) - 1, u(a + 1), u(a + 2), u(a + 3)]);
      for (let j = 0; j < n; j++) { const e = a + 5 + 5 * j; out.push(['bind', u(e), u(e + 1), u(e + 3)]); }
    } else if (op === 0x0209) {
      const n = u(a + 4);
      if (n !== kernels[u(a) - 1].slots.length) throw new Error('dispatch entries do not match the kernel');
      out.push(['dispatch_indirect', u(a) - 1, u(a + 1), u(a + 2)]);
      for (let j = 0; j < n; j++) { const e = a + 5 + 5 * j; out.push(['bind', u(e), u(e + 1), u(e + 3)]); }
    } else throw new Error(`unknown record ${op.toString(16)}`);
    i += len;
  }
  return out;
}

// In the page: run the frames of a case and give the bytes of every buffer after each.
async function replay(c) {
  const adapter = await navigator.gpu.requestAdapter();
  const d = await adapter.requestDevice();
  const errors = [];
  d.onuncapturederror = (e) => errors.push(e.error.message);
  const bytesOf = (h) => Uint8Array.from(h.match(/../g) ?? [], (x) => parseInt(x, 16));
  const hexOf = (b) => Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('');
  const U = GPUBufferUsage;
  const bufs = new Map();
  for (const b of c.buffers) {
    const init = b.init === undefined ? null : bytesOf(b.init);
    const buf = d.createBuffer({ size: Math.max(4, init ? init.length : b.size), usage: U.STORAGE | U.COPY_SRC | U.COPY_DST | U.VERTEX | U.INDIRECT });
    if (init) d.queue.writeBuffer(buf, 0, init);
    bufs.set(b.id, buf);
  }
  const pipes = [];
  for (const k of c.kernels) pipes.push(await d.createComputePipelineAsync({ layout: 'auto', compute: { module: d.createShaderModule({ code: k.source }), entryPoint: k.entry } }));
  const frames = [];
  let dispatches = 0;
  for (const cmds of c.frames) {
    // The WriteBuffer rule of the hosts: every write of the list in one upload buffer, and a
    // copy from it at the place of each record, so the list order holds for writes too.
    const writes = cmds.filter(([op]) => op === 'write').map(([, , , h]) => bytesOf(h));
    const total = writes.reduce((n, b) => n + b.length, 0);
    const all = new Uint8Array(Math.max(4, total));
    let at = 0;
    for (const b of writes) { all.set(b, at); at += b.length; }
    const upload = d.createBuffer({ size: all.length, usage: U.COPY_SRC | U.COPY_DST });
    d.queue.writeBuffer(upload, 0, all);
    if (c.early) cmds.filter(([op]) => op === 'write').forEach(([, id, offset], k) => d.queue.writeBuffer(bufs.get(id), offset, writes[k]));
    at = 0;
    const enc = d.createCommandEncoder();
    for (let i = 0; i < cmds.length; i++) {
      const [op, ...a] = cmds[i];
      if (op === 'write') { if (c.early) continue; const n = a[2].length / 2; enc.copyBufferToBuffer(upload, at, bufs.get(a[0]), a[1], n); at += n; }
      else if (op === 'clear') enc.clearBuffer(bufs.get(a[0]), a[1], a[2] || undefined);
      else if (op === 'copy') enc.copyBufferToBuffer(bufs.get(a[0]), a[1], bufs.get(a[2]), a[3], a[4]);
      else if (op === 'dispatch' || op === 'dispatch_indirect') {
        const [pipe, x, y, z] = a;
        const entries = c.kernels[pipe].slots.map((binding, j) => { const [, id, offset, size] = cmds[i + 1 + j]; return { binding, resource: { buffer: bufs.get(id), offset, size: size || undefined } }; });
        i += entries.length;
        const pass = enc.beginComputePass();
        pass.setPipeline(pipes[pipe]);
        pass.setBindGroup(0, d.createBindGroup({ layout: pipes[pipe].getBindGroupLayout(0), entries }));
        // `dispatch_indirect`: the workgroups are three words of buffer x at byte y.
        if (op === 'dispatch_indirect') pass.dispatchWorkgroupsIndirect(bufs.get(x), y);
        else pass.dispatchWorkgroups(x, y, z);
        pass.end();
        dispatches++;
      }
    }
    const reads = [];
    for (const [id, buf] of bufs) {
      const tmp = d.createBuffer({ size: buf.size, usage: U.MAP_READ | U.COPY_DST });
      enc.copyBufferToBuffer(buf, 0, tmp, 0, buf.size);
      reads.push([id, tmp]);
    }
    d.queue.submit([enc.finish()]);
    const out = {};
    for (const [id, tmp] of reads) { await tmp.mapAsync(GPUMapMode.READ); out[id] = hexOf(new Uint8Array(tmp.getMappedRange().slice(0))); tmp.destroy(); }
    upload.destroy();
    frames.push(out);
  }

  // The draw of particles: its words on a 100 by 100 target with a white atlas. Every live
  // particle inside the target must light its pixel.
  let draw = null;
  if (c.draw) {
    const dl = new Uint32Array(bytesOf(c.draw).buffer);
    // Records: the contract word, BeginPass, SetPipeline, SetBindGroup, Draw, EndPass.
    const head = [dl[1], dl[10], dl[12], dl[16], dl[21]].map((w) => w & 0xffff);
    if (head.join() !== [0x101, 0x103, 0x104, 0x107, 0x102].join()) errors.push('draw ops ' + head);
    const view = d.createBuffer({ size: 16, usage: U.UNIFORM | U.COPY_DST });
    d.queue.writeBuffer(view, 0, new Float32Array([100, 100, 1, 0]));
    const atlas = d.createTexture({ size: [1, 1], format: 'rgba8unorm', usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST });
    d.queue.writeTexture({ texture: atlas }, new Uint8Array([255, 255, 255, 255]), { bytesPerRow: 4 }, [1, 1]);
    const target = d.createTexture({ size: [100, 100], format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC });
    const mod = d.createShaderModule({ code: c.drawSource });
    const rp = await d.createRenderPipelineAsync({ layout: 'auto', vertex: { module: mod, entryPoint: 'vertex' }, fragment: { module: mod, entryPoint: 'fragment', targets: [{ format: 'rgba8unorm' }] } });
    const group = d.createBindGroup({ layout: rp.getBindGroupLayout(0), entries: [{ binding: 0, resource: { buffer: view } }, { binding: 1, resource: { buffer: bufs.get(dl[14]) } }, { binding: 2, resource: atlas.createView() }, { binding: 3, resource: d.createSampler() }] });
    const enc = d.createCommandEncoder();
    const pass = enc.beginRenderPass({ colorAttachments: [{ view: target.createView(), loadOp: 'clear', storeOp: 'store', clearValue: [0, 0, 0, 1] }] });
    pass.setPipeline(rp);
    pass.setBindGroup(0, group);
    pass.draw(dl[17], dl[18], dl[19], dl[20]);
    pass.end();
    const pix = d.createBuffer({ size: 512 * 100, usage: U.MAP_READ | U.COPY_DST });
    enc.copyTextureToBuffer({ texture: target }, { buffer: pix, bytesPerRow: 512 }, [100, 100]);
    d.queue.submit([enc.finish()]);
    await pix.mapAsync(GPUMapMode.READ);
    const px = new Uint8Array(pix.getMappedRange());
    const f = new DataView(bytesOf(frames.at(-1)[dl[14]]).buffer);
    let live = 0, shown = 0;
    for (let k = 0; k < c.capacity; k++) {
      // A particle is 32 bytes: x, y at 0, 4; age, ttl at 16, 20.
      const [x, y, age, ttl] = [0, 4, 16, 20].map((o) => f.getFloat32(32 * k + o, true));
      if (age < ttl && x >= 0 && x < 100 && y >= 0 && y < 100 && (ttl - age) / ttl > 0.25) {
        live++;
        if (px[512 * Math.floor(y) + 4 * Math.floor(x)] > 40) shown++;
      }
    }
    draw = { live, shown };
  }
  await d.queue.onSubmittedWorkDone();
  d.destroy();
  return { frames, errors, dispatches, draw, info: `${adapter.info.vendor} ${adapter.info.architecture}` };
}

// The frames of a case, `n` in one list, with the buffers after the last of them.
function together(frames, n) {
  const lists = [];
  for (let i = 0; i < frames.length; i += n) lists.push(frames.slice(i, i + n));
  return lists;
}

// The words of a run that are not those of the CPU, and the largest relative difference.
function compare(c, got) {
  let equal = 0, differ = 0, maxRel = 0, first = '';
  c.frames.forEach((frame, step) => {
    for (const [id, hex] of Object.entries(frame.expect)) {
      const want = Buffer.from(hex, 'hex');
      const have = Buffer.from(got.frames[step][id] ?? '', 'hex');
      for (let i = 0; i + 4 <= want.length; i += 4) {
        const w = want.readUInt32LE(i);
        const h = i + 4 <= have.length ? have.readUInt32LE(i) : undefined;
        if (h === w) { equal++; continue; }
        differ++;
        if (h !== undefined) {
          const a = want.readFloatLE(i);
          const rel = Math.abs(a - have.readFloatLE(i)) / Math.max(1, Math.abs(a));
          if (rel > maxRel) maxRel = rel;
        }
        first ||= `frame ${step + 1} buffer ${id} word ${i / 4}: cpu ${w.toString(16)} gpu ${h?.toString(16)}`;
      }
    }
  });
  return { equal, differ, maxRel, first };
}

const server = http.createServer((req, res) => res.writeHead(200, { 'content-type': 'text/html' }).end('<!doctype html>'));
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const onHardware = process.env.GPU === 'hw';
const hardware = onHardware ? ['--use-angle=vulkan', '--enable-features=Vulkan'] : [];
const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', ...hardware], env: browserEnv(), headless: true });
const page = await browser.newPage();
await page.goto(`http://127.0.0.1:${server.address().port}/`);
const early = process.env.CONTROL === 'early';
const [from, to] = (early ? '' : process.env.CONTROL ?? '').split('=>');
let cases = 0, bad = 0, changed = 0;
for await (const line of createInterface({ input: createReadStream(dump), crlfDelay: Infinity })) {
  if (!line.includes('CASE {')) continue;
  const c = parse(line);
  if (process.env.ONLY && !new RegExp(process.env.ONLY).test(c.name)) continue;
  cases++;
  if (to !== undefined) for (const k of c.kernels) {
    if (k.source.includes(from)) changed++;
    k.reference = k.source;
    k.source = k.source.replaceAll(from, to);
  }
  const problems = [];
  const said = [];
  try {
    const frames = c.frames.map((f) => (f.list === undefined ? f.commands : decode(f.list, c.kernels)));
    const { buffers, kernels, draw, drawSource, capacity } = c;
    if (onHardware) {
      const s = await page.evaluate(`(${steps})(${JSON.stringify({ buffers, kernels, frames, expect: c.frames.map((f) => f.expect) })}, ${JSON.stringify(LIMITS)})`);
      said.push(`one dispatch: ${s.dispatches} dispatches, ${s.words} words, ${s.differ} not equal, ${s.far} far, at most ${s.worst.toFixed(1)} times the move by one ulp, ${s.atBranch} at a branch`);
      if (s.reference) problems.push(`${s.reference} words of the reference are not those of the CPU`);
      if (s.raced) problems.push(`${s.raced} words change from run to run: ${s.firstBad}`);
      if (s.bad) problems.push(`${s.bad} words are wrong: ${s.firstBad}`);
      problems.push(...s.errors.slice(0, 3));
    }
    const got = await page.evaluate(replay, { buffers, kernels, frames, draw, drawSource, capacity });
    problems.push(...got.errors.slice(0, 3));
    const r = compare(c, got);
    said.push(`${c.frames.length} frames (${got.info}): words equal ${r.equal}, not equal ${r.differ}, largest relative difference ${r.maxRel.toExponential(2)}`);
    if (!onHardware && r.differ) problems.push(r.first);
    if (!onHardware && frames.length > 1) for (const n of [4, 5]) {
      const many = await page.evaluate(replay, { buffers, kernels, frames: together(frames, n).map((l) => l.flat()), early });
      problems.push(...many.errors.slice(0, 3));
      const m = compare({ frames: together(c.frames, n).map((l) => l.at(-1)) }, many);
      said.push(`${n} frames in a list: not equal ${m.differ}`);
      if (m.differ) problems.push(`${n} frames in a list, ${m.first.replace('frame', 'list')}`);
    }
    const rules = broken(c, got.frames);
    if (rules.count) said.push(`${rules.count} rules hold`);
    problems.push(...rules.problems.slice(0, 5));
    if (got.draw) {
      said.push(`draw lit ${got.draw.shown} of ${got.draw.live} live particles`);
      if (!got.draw.live || got.draw.shown !== got.draw.live) problems.push('a live particle is not drawn');
    }
    if (c.faults) problems.push(`CPU faults ${c.faults}`);
  } catch (e) {
    problems.push(e.message.split('\n')[0]);
  }
  if (problems.length) bad++;
  console.log(`${problems.length ? 'FAIL' : 'PASS'} ${c.name}: ${[...said, ...problems.map((p) => `PROBLEM ${p}`)].join('; ')}`);
}
await browser.close();
server.close();
if (to !== undefined) console.log(`CONTROL changed ${changed} kernel sources`);
console.log(`gpu twin: ${cases - bad} of ${cases} cases pass`);
process.exit(bad || !cases ? 1 : 0);
