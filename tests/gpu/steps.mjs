// The one-pass check of a GPU (GPU=hw of run.mjs). It runs in the page: `steps.toString()`.
//
// SwiftShader runs the case, and its words must be those of the CPU twin after each frame. So its
// buffers before each dispatch are a state that the CPU has too. The GPU runs every dispatch once
// from that state, so no difference grows from one dispatch to the next. For each word:
// - The GPU gives the same bits in two runs. If not, invocations race.
// - The word is that of the reference, or an F32 that rounding explains. WGSL lets a GPU fuse
//   a * b + c, and gives 2.5 ulp to a division and more to sqrt. How far such an error
//   moves a result depends on the kernel. A word may differ by `ulps` ulp, or by 1 ulp of 4.0
//   (2^-21), because the speeds and positions of the cases are of that size and their errors
//   stay when they cancel out. For a word that differs by more, the GPU runs the dispatch again
//   `samples` times with every F32 of the inputs moved by -1, 0 or 1 ulp. The word may then
//   differ by `ulps` times its largest move in these runs.
// - An integer that differs (a slot, a cell, a count) must be the reference's in one of these runs.
//   The case is then at a branch, such as a contact that begins at this position.
// - A kernel with no f32 has no freedom, so its words are equal. Where a kernel uses the result of
//   an atomic, the places of the words depend on the order of the invocations, so the buffers
//   that it writes hold the same words in any order.
export async function steps(c, { samples, ulps }) {
  const errors = [];
  const device = async (forceFallbackAdapter, source) => {
    const adapter = await navigator.gpu.requestAdapter({ forceFallbackAdapter });
    if (!adapter || adapter.info.isFallbackAdapter !== forceFallbackAdapter) throw new Error(forceFallbackAdapter ? 'no SwiftShader adapter for the reference' : 'no hardware adapter');
    const d = await adapter.requestDevice({ requiredLimits: { maxBufferSize: adapter.limits.maxBufferSize } });
    d.onuncapturederror = (e) => errors.push(e.error.message);
    const pipes = [];
    for (const k of c.kernels) pipes.push(await d.createComputePipelineAsync({ layout: 'auto', compute: { module: d.createShaderModule({ code: source(k) }), entryPoint: k.entry } }));
    return { d, pipes, buffers: new Map() };
  };
  const ref = await device(true, (k) => k.reference ?? k.source);
  const gpu = await device(false, (k) => k.source);
  const bytesOf = (h) => { const o = new Uint8Array(h.length / 2); for (let i = 0; i < o.length; i++) o[i] = parseInt(h.substr(2 * i, 2), 16); return o; };
  const U = GPUBufferUsage;
  const size = new Map();
  for (const b of c.buffers) {
    const init = b.init === undefined ? null : bytesOf(b.init);
    size.set(b.id, Math.max(4, init ? init.length : b.size));
    for (const x of [ref, gpu]) x.buffers.set(b.id, x.d.createBuffer({ size: size.get(b.id), usage: U.STORAGE | U.COPY_SRC | U.COPY_DST | U.INDIRECT }));
    if (init) ref.d.queue.writeBuffer(ref.buffers.get(b.id), 0, init);
  }
  const encode = ({ d, pipes, buffers }, enc, cmds, i) => {
    const [op, pipe, x, y, z] = cmds[i];
    const entries = c.kernels[pipe].slots.map((binding, j) => { const [, id, offset, n] = cmds[i + 1 + j]; return { binding, resource: { buffer: buffers.get(id), offset, size: n || undefined } }; });
    const pass = enc.beginComputePass();
    pass.setPipeline(pipes[pipe]);
    pass.setBindGroup(0, d.createBindGroup({ layout: pipes[pipe].getBindGroupLayout(0), entries }));
    if (op === 'dispatch_indirect') pass.dispatchWorkgroupsIndirect(buffers.get(x), y);
    else pass.dispatchWorkgroups(x, y, z);
    pass.end();
  };
  const readBack = async (d, enc, from, total) => {
    const to = d.createBuffer({ size: total, usage: U.COPY_DST | U.MAP_READ });
    enc.copyBufferToBuffer(from, 0, to, 0, total);
    d.queue.submit([enc.finish()]);
    await to.mapAsync(GPUMapMode.READ);
    const words = new Uint32Array(to.getMappedRange().slice(0));
    to.destroy();
    return words;
  };

  const f32 = new Float32Array(1), u32 = new Uint32Array(f32.buffer);
  const float = (w) => { u32[0] = w; return f32[0]; };
  const exponent = (w) => (w >>> 23) & 0xff;
  // 0 or a normal number. A slot, a count or a flag has the bits of a denormal number, and
  // 0xffffffff those of NaN.
  const isFloat = (w) => (w << 1) === 0 || (exponent(w) !== 0 && exponent(w) !== 0xff);
  const ulp = (w) => 2 ** (Math.max(exponent(w), 1) - 150);
  // Two F32 so near that no other run is needed.
  const isRounding = (e, g) => isFloat(e) && isFloat(g) && Math.abs(float(e) - float(g)) <= Math.max(2 ** -21, ulps * Math.max(ulp(e), ulp(g)));
  let seed = 0x9e3779b9;
  const step = () => { seed ^= seed << 13; seed ^= seed >>> 17; seed ^= seed << 5; return ((seed >>> 0) % 3) - 1; };
  const moved = (state) => state.map((w) => (exponent(w) === 0 || exponent(w) === 0xff ? w : w + step()));

  const isLoose = c.kernels.map((k) => /=\s*atomic\w+\(/.test(k.source));
  const isExact = c.kernels.map((k) => !/\bf32\b/.test(k.source));
  const out = { errors, dispatches: 0, words: 0, differ: 0, raced: 0, reference: 0, atBranch: 0, far: 0, worst: 0, bad: 0, firstBad: '' };
  const fail = (text) => { out.bad++; out.firstBad ||= text; };

  for (let frame = 0; frame < c.frames.length; frame++) {
    const cmds = c.frames[frame];
    // The words of the frame: each buffer that a dispatch binds, before and after it, then every
    // buffer at the end of the frame.
    const plan = [];
    let total = 0;
    const room = (id) => { const at = total; total += size.get(id); return at; };
    cmds.forEach((cmd, i) => {
      if (!cmd[0].startsWith('dispatch')) return;
      const ids = new Set(c.kernels[cmd[1]].slots.map((_, j) => cmds[i + 1 + j][1]));
      if (cmd[0] === 'dispatch_indirect') ids.add(cmd[2]);
      plan.push({ i, kernel: cmd[1], bound: [...ids].map((id) => ({ id, before: room(id), after: room(id) })) });
    });
    const ends = [...size.keys()].map((id) => [id, room(id)]);

    const all = ref.d.createBuffer({ size: total, usage: U.COPY_DST | U.COPY_SRC });
    const enc = ref.d.createCommandEncoder();
    const uploads = [];
    let n = 0;
    for (let i = 0; i < cmds.length; i++) {
      const [op, ...a] = cmds[i];
      if (op === 'write') {
        const bytes = bytesOf(a[2]);
        if (!bytes.length) continue;
        const upload = ref.d.createBuffer({ size: bytes.length, usage: U.COPY_SRC | U.COPY_DST });
        ref.d.queue.writeBuffer(upload, 0, bytes);
        uploads.push(upload);
        enc.copyBufferToBuffer(upload, 0, ref.buffers.get(a[0]), a[1], bytes.length);
      } else if (op === 'clear') enc.clearBuffer(ref.buffers.get(a[0]), a[1], a[2] || undefined);
      else if (op === 'copy') enc.copyBufferToBuffer(ref.buffers.get(a[0]), a[1], ref.buffers.get(a[2]), a[3], a[4]);
      else if (op.startsWith('dispatch')) {
        const { bound } = plan[n++];
        for (const b of bound) enc.copyBufferToBuffer(ref.buffers.get(b.id), 0, all, b.before, size.get(b.id));
        encode(ref, enc, cmds, i);
        for (const b of bound) enc.copyBufferToBuffer(ref.buffers.get(b.id), 0, all, b.after, size.get(b.id));
      }
    }
    for (const [id, at] of ends) enc.copyBufferToBuffer(ref.buffers.get(id), 0, all, at, size.get(id));
    const want = await readBack(ref.d, enc, all, total);
    all.destroy();
    uploads.forEach((b) => b.destroy());
    for (const [id, at] of ends) {
      if (c.expect[frame][id] === undefined) continue;
      const cpu = new Uint32Array(bytesOf(c.expect[frame][id]).buffer);
      cpu.forEach((w, k) => { if (w !== want[at / 4 + k]) out.reference++; });
    }

    // Every dispatch of the frame on the GPU, each from the words `state` has before it.
    const run = async (state) => {
      const from = gpu.d.createBuffer({ size: total, usage: U.COPY_SRC | U.COPY_DST });
      const to = gpu.d.createBuffer({ size: total, usage: U.COPY_SRC | U.COPY_DST });
      gpu.d.queue.writeBuffer(from, 0, state);
      const e = gpu.d.createCommandEncoder();
      for (const { i, bound } of plan) {
        for (const b of bound) e.copyBufferToBuffer(from, b.before, gpu.buffers.get(b.id), 0, size.get(b.id));
        encode(gpu, e, cmds, i);
        for (const b of bound) e.copyBufferToBuffer(gpu.buffers.get(b.id), 0, to, b.after, size.get(b.id));
      }
      const words = await readBack(gpu.d, e, to, total);
      from.destroy();
      to.destroy();
      return words;
    };
    const got = await run(want), again = await run(want);

    const far = [];
    plan.forEach(({ kernel, bound }, k) => {
      out.dispatches++;
      const place = `frame ${frame + 1} dispatch ${k} (kernel ${kernel}, ${c.kernels[kernel].entry})`;
      const where = (id, w, i) => `${place} buffer ${id} word ${w}: reference ${want[i].toString(16)} gpu ${got[i].toString(16)}`;
      for (const { id, before, after } of bound) {
        const first = after / 4, count = size.get(id) / 4;
        if (isLoose[kernel]) {
          const a = want.slice(first, first + count).sort(), b = got.slice(first, first + count).sort();
          const w = a.findIndex((x, j) => x !== b[j]);
          if (w >= 0) fail(`${place} buffer ${id}: the words are others than those of the reference, such as ${a[w].toString(16)} or ${b[w].toString(16)}`);
          continue;
        }
        for (let w = 0; w < count; w++) {
          const i = first + w;
          if (got[i] !== again[i]) { out.raced++; out.firstBad ||= `${where(id, w, i)}, then ${again[i].toString(16)}`; }
          if (want[i] !== want[before / 4 + w] || got[i] !== want[i]) out.words++;
          if (got[i] === want[i]) continue;
          out.differ++;
          if (isExact[kernel]) fail(`${where(id, w, i)}, in a kernel with no f32`);
          else if (!isRounding(want[i], got[i])) far.push({ i, text: where(id, w, i) });
        }
      }
    });
    if (!far.length) continue;
    out.far += far.length;

    const near = [];
    for (let s = 0; s < samples; s++) near.push(await run(moved(want)));
    for (const { i, text } of far) {
      const [e, g] = [want[i], got[i]];
      if (!isFloat(e) || !isFloat(g)) {
        if (near.some((r) => r[i] === e)) out.atBranch++;
        else fail(text);
        continue;
      }
      let most = Math.max(ulp(e), ulp(g));
      for (const r of near) if (isFloat(r[i])) most = Math.max(most, Math.abs(float(r[i]) - float(g)));
      const off = Math.abs(float(e) - float(g));
      out.worst = Math.max(out.worst, off / most);
      if (off > ulps * most) fail(`${text}, ${(off / most).toFixed(1)} times the move by one ulp (${most.toExponential(1)})`);
      else if (most > 1e-3 * Math.max(1, Math.abs(float(e)))) out.atBranch++;
    }
  }
  ref.d.destroy();
  gpu.d.destroy();
  return out;
}
