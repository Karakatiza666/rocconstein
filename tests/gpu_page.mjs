// What the browser checks of large pictures share: a picture as a PNG file, and the times of the GPU.
import { mkdirSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { crc32, deflateSync } from 'node:zlib';

// A picture as a PNG file, to look at.
export const png = (file, { width, height, data }) => {
  const part = (type, body) => {
    const out = Buffer.alloc(12 + body.length);
    out.writeUInt32BE(body.length, 0);
    out.write(type, 4, 'latin1');
    body.copy(out, 8);
    out.writeUInt32BE(crc32(out.subarray(4, 8 + body.length)), 8 + body.length);
    return out;
  };
  const size = Buffer.from([0, 0, 0, 0, 0, 0, 0, 0, 8, 6, 0, 0, 0]);
  size.writeUInt32BE(width, 0);
  size.writeUInt32BE(height, 4);
  const rows = Buffer.alloc((width * 4 + 1) * height);
  for (let y = 0; y < height; y++) data.copy(rows, y * (width * 4 + 1) + 1, y * width * 4, (y + 1) * width * 4);
  mkdirSync(path.dirname(file), { recursive: true });
  writeFileSync(file, Buffer.concat([Buffer.from('\x89PNG\r\n\x1a\n', 'latin1'), part('IHDR', size), part('IDAT', deflateSync(rows)), part('IEND', Buffer.alloc(0))]));
};

// An init script: a frame waits for the GPU, and each render pass has the time that it takes.
export function timed() {
  const raf = window.requestAnimationFrame.bind(window);
  const ask = GPUAdapter.prototype.requestDevice;
  const S = GPUBufferUsage;
  let device = null;
  let set, resolved;
  let passes = [];
  let drawn = [];
  let now = null;
  window.gpuTimes = [];
  window.cpuTimes = [];
  GPUAdapter.prototype.requestDevice = async function (d = {}) {
    const has = this.features.has('timestamp-query');
    window.gpuName = `${this.info.vendor} ${this.info.architecture} ${this.info.description}, timestamps ${has}`;
    device = await ask.call(this, has ? { ...d, requiredFeatures: [...(d.requiredFeatures ?? []), 'timestamp-query'] } : d);
    device.addEventListener('uncapturederror', (e) => console.error(e.error.message));
    if (has) {
      set = device.createQuerySet({ type: 'timestamp', count: 64 });
      resolved = device.createBuffer({ size: 512, usage: S.QUERY_RESOLVE | S.COPY_SRC });
    }
    return device;
  };
  const draw = GPURenderPassEncoder.prototype.drawIndexed;
  GPURenderPassEncoder.prototype.drawIndexed = function (n, instances = 1, ...rest) {
    if (now) {
      now.triangles += (n / 3) * instances;
      now.figures += instances;
    }
    return draw.call(this, n, instances, ...rest);
  };
  const begin = GPUCommandEncoder.prototype.beginRenderPass;
  GPUCommandEncoder.prototype.beginRenderPass = function (d) {
    if (!set || passes.length > 31) return begin.call(this, d);
    const n = passes.length;
    const target = d.colorAttachments?.length ? 'colour' : 'shadow';
    passes.push(target);
    drawn.push((now = { triangles: 0, figures: 0 }));
    return begin.call(this, { ...d, timestampWrites: { querySet: set, beginningOfPassWriteIndex: 2 * n, endOfPassWriteIndex: 2 * n + 1 } });
  };
  window.requestAnimationFrame = (f) => raf(async () => {
    await device?.queue.onSubmittedWorkDone();
    passes = [];
    drawn = [];
    const t0 = performance.now();
    f(t0);
    window.cpuTimes.push(performance.now() - t0);
    if (set && passes.length && !window.isReading) {
      window.isReading = true;
      const names = passes.map((p, i) => `${p} (${Math.round(drawn[i].triangles / 1000)} k triangles, ${drawn[i].figures} instances)`);
      const e = device.createCommandEncoder();
      const out = device.createBuffer({ size: 512, usage: S.COPY_DST | S.MAP_READ });
      e.resolveQuerySet(set, 0, 2 * names.length, resolved, 0);
      e.copyBufferToBuffer(resolved, 0, out, 0, 512);
      device.queue.submit([e.finish()]);
      await out.mapAsync(GPUMapMode.READ);
      const t = new BigUint64Array(out.getMappedRange());
      window.gpuTimes.push({ names, ms: names.map((_, i) => Number(t[2 * i + 1] - t[2 * i]) / 1e6), all: Number(t[2 * names.length - 1] - t[0]) / 1e6 });
      out.destroy();
      window.isReading = false;
    }
  });
}
