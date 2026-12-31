// The filter of a material in a rectangle of a page reads no texel of its neighbour. Run by filter.sh:
// node filter.mjs <roc-boink checkout>
//
// A page has a red rectangle with its 8 texels around it, and green everywhere else. `less_of` of model.wgsl limits the
// steps, and the sampler is that of `Models`. Each sample lies at the edge of the texture in the rectangle.
// CONTROL='from=>to' changes that text in the shader: the check must then fail.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';

const boink = path.resolve(process.argv[2]);
const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
const { chromium } = await import(process.env.PW);

const model = readFileSync(new URL('../../packages/draw/model.wgsl', import.meta.url), 'utf8');
const from = model.indexOf('// The longest step between two pixels');
const to = model.indexOf('// A material at one pixel.');
if (from < 0 || to < from) throw new Error('model.wgsl has no `less_of` where this check looks for it');
let source = `${model.slice(from, to)}
struct Case { uv : vec2<f32>, dx : vec2<f32>, dy : vec2<f32>, pad : vec2<f32> };
@group(0) @binding(0) var<storage, read> cases : array<Case>;
@group(0) @binding(1) var<storage, read_write> out : array<vec4<f32>>;
@group(0) @binding(2) var page : texture_2d_array<f32>;
@group(0) @binding(3) var linear : sampler;
@compute @workgroup_size(1)
fn main(@builtin(global_invocation_id) id : vec3<u32>) {
  let c = cases[id.x];
  let size = vec2<f32>(textureDimensions(page));
  let less = less_of(c.dx, c.dy);
  out[id.x] = textureSampleGrad(page, linear, c.uv / size, 0, c.dx * less / size, c.dy * less / size);
}`;
if (process.env.CONTROL) {
  const [a, b] = process.env.CONTROL.split('=>');
  if (!source.includes(a)) throw new Error('CONTROL changes nothing');
  source = source.replace(a, b);
}

const run = async (source) => {
  const adapter = await navigator.gpu.requestAdapter();
  const device = await adapter.requestDevice();
  let fault = '';
  device.onuncapturederror = (e) => { fault = e.error.message; };
  const side = 256;
  // The rectangle is 64 to 128 in both directions, and the texture in it 72 to 120.
  let texels = new Float32Array(side * side * 4);
  for (let y = 0; y < side; y++) for (let x = 0; x < side; x++) {
    const inside = x >= 64 && x < 128 && y >= 64 && y < 128;
    texels.set([inside ? 255 : 0, inside ? 0 : 255, 0, 255], 4 * (y * side + x));
  }
  const usage = GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST;
  const page = device.createTexture({ size: [side, side, 1], mipLevelCount: 9, format: 'rgba8unorm', usage });
  for (let level = 0, s = side; level < 9; level++, s /= 2) {
    device.queue.writeTexture({ texture: page, mipLevel: level }, Uint8Array.from(texels, Math.round), { bytesPerRow: 4 * s }, [s, s]);
    if (s === 1) break;
    const half = new Float32Array(s * s);
    for (let y = 0; y < s / 2; y++) for (let x = 0; x < s / 2; x++) for (let c = 0; c < 4; c++) {
      const at = (i, j) => texels[4 * ((2 * y + j) * s + 2 * x + i) + c];
      half[4 * (y * s / 2 + x) + c] = (at(0, 0) + at(1, 0) + at(0, 1) + at(1, 1)) / 4;
    }
    texels = half;
  }
  const cases = [];
  for (const uv of [[72, 72], [120, 72], [72, 120], [120, 120], [96, 72], [72, 96], [120, 96], [96, 120], [96, 96]])
    for (let turn = 0; turn < 8; turn++)
      for (const long of [0.5, 1, 2, 4, 6, 8, 11, 16, 40, 200])
        for (const ratio of [1, 1.4, 2, 3, 4, 16]) {
          const [c, s] = [Math.cos(turn * Math.PI / 8), Math.sin(turn * Math.PI / 8)];
          cases.push(...uv, c * long, s * long, -s * long / ratio, c * long / ratio, 0, 0);
        }
  const count = cases.length / 8;
  const data = new Float32Array(cases);
  const input = device.createBuffer({ size: data.byteLength, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST });
  device.queue.writeBuffer(input, 0, data);
  const output = device.createBuffer({ size: 16 * count, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC });
  const read = device.createBuffer({ size: 16 * count, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST });
  const linear = device.createSampler({ minFilter: 'linear', magFilter: 'linear', mipmapFilter: 'linear', maxAnisotropy: 4, addressModeU: 'repeat', addressModeV: 'repeat' });
  const pipeline = await device.createComputePipelineAsync({ layout: 'auto', compute: { module: device.createShaderModule({ code: source }) } });
  const view = page.createView({ dimension: '2d-array' });
  const group = device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries: [{ binding: 0, resource: { buffer: input } }, { binding: 1, resource: { buffer: output } }, { binding: 2, resource: view }, { binding: 3, resource: linear }] });
  const encoder = device.createCommandEncoder();
  const pass = encoder.beginComputePass();
  pass.setPipeline(pipeline);
  pass.setBindGroup(0, group);
  pass.dispatchWorkgroups(count);
  pass.end();
  encoder.copyBufferToBuffer(output, 0, read, 0, 16 * count);
  device.queue.submit([encoder.finish()]);
  await read.mapAsync(GPUMapMode.READ);
  const got = new Float32Array(read.getMappedRange());
  const bad = [];
  for (let i = 0; i < count; i++) if (!(got[4 * i] > 0.99 && got[4 * i + 1] < 0.004)) bad.push({ case: [...data.slice(8 * i, 8 * i + 6)], colour: [...got.slice(4 * i, 4 * i + 3)] });
  return { count, bad: bad.length, first: bad.slice(0, 3), fault };
};

const server = http.createServer((_, res) => res.setHeader('content-type', 'text/html').end('<!doctype html>')).listen(0, '127.0.0.1');
await new Promise((ok) => server.once('listening', ok));
const card = process.env.GPU === 'hw' ? ['--use-angle=vulkan', '--enable-features=Vulkan', '--ignore-gpu-blocklist'] : ['--use-webgpu-adapter=swiftshader', '--enable-unsafe-swiftshader'];
const browser = await chromium.launch({ env: browserEnv(), args: ['--no-sandbox', '--enable-unsafe-webgpu', ...card] });
let result;
try {
  const page = await browser.newPage();
  await page.goto(`http://127.0.0.1:${server.address().port}/`);
  result = await page.evaluate(run, source);
} finally {
  await browser.close();
  server.close();
}
if (result.fault || result.bad) {
  console.error('FAIL', JSON.stringify(result));
  process.exit(1);
}
console.log(`PASS no filter of ${result.count} reads a neighbour`);
