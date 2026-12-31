// A page of examples/banners in headless Chromium, with the hands of a person: the mouse, the keys
// and the buttons of the panel. The test drives the clock, so it does not depend on the speed of the
// machine. PW names Playwright. GPU=hw takes the graphics card of the machine.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';

const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.wasm': 'application/wasm' };

// `flags`: those of the page. `size`: the viewport.
export async function open(checkout, dist, flags, size) {
  const boink = path.resolve(checkout);
  const { browserEnv } = await import(path.join(boink, 'scripts/browser-env.mjs'));
  const { clock } = await import(path.join(boink, 'tests/e2e/game_page.mjs'));
  const { present } = await import(path.join(boink, 'tests/e2e/gpu_present.mjs'));
  const { chromium } = await import(process.env.PW);
  const server = http.createServer((req, res) => {
    const { pathname } = new URL(req.url, 'http://x');
    const file = pathname === '/' ? '/index.html' : path.posix.normalize(pathname);
    try {
      const raw = readFileSync(path.join(dist, file));
      const body = file.endsWith('/boot.js') ? raw.toString().replace(/flags: ?(''|"")/, `flags:'${flags}'`) : raw;
      res.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream' }).end(body);
    } catch {
      res.writeHead(404).end('no');
    }
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));

  const card = process.env.GPU === 'hw' ? ['--use-angle=vulkan', '--enable-features=Vulkan', '--ignore-gpu-blocklist'] : [];
  const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', ...card], env: browserEnv() });
  const page = await browser.newPage({ viewport: size });
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && !/404/.test(m.text()) && errors.push(m.text().slice(0, 300)));
  await page.addInitScript(present);
  await page.addInitScript(clock);
  await page.addInitScript(() => {
    const ask = GPUAdapter.prototype.requestDevice;
    GPUAdapter.prototype.requestDevice = async function (...how) {
      return (window.testDevice = await ask.apply(this, how));
    };
  });
  await page.addInitScript(() => Object.defineProperty(Event.prototype, 'timeStamp', { get: () => performance.now() }));
  await page.goto(`http://127.0.0.1:${server.address().port}/`);
  const text = (id) => page.evaluate((i) => document.getElementById(i)?.textContent ?? '', id);

  // Frames of 1/60 s, or of `gap` ms. The game does all steps that are due in a frame.
  const run = async (ms, gap = 1000 / 60) => {
    for (let left = Math.ceil(ms / gap); left > 0; left--) {
      await page.evaluate(async (rest) => {
        window.testPass(rest);
        await window.testFrames(1);
      }, gap - 1000 / 60);
      await page.evaluate(() => window.boinkFrames && window.boinkPresented([[0, 0]]));
      // The page skips a frame while the GPU has too many, and then a press gets a later place.
      await page.evaluate(() => window.testDevice?.queue.onSubmittedWorkDone());
    }
  };
  const end = Date.now() + 120000;
  while (!(await text('status')).startsWith('ready') && Date.now() < end) {
    await run(50).catch(() => {});
    await new Promise((r) => setTimeout(r, 50));
  }
  await run(300);

  const box = await (await page.$('canvas[data-gpu]')).boundingBox();
  const at = (u, v) => [box.x + u * box.width, box.y + v * box.height];
  const { mouse } = page;
  let fails = 0;
  return {
    page,
    mouse,
    text,
    run,
    at,
    check(ok, what, got) {
      console.log(`${ok ? 'PASS' : 'FAIL'} ${what}: "${got}"`);
      if (!ok) fails++;
    },
    async click(u, v, button = 'left') {
      await mouse.move(...at(u, v));
      await run(50);
      await mouse.down({ button });
      await run(50);
      await mouse.up({ button });
      await run(200);
    },
    async drag([u, v], [u2, v2], button = 'left') {
      await mouse.move(...at(u, v));
      await run(50);
      await mouse.down({ button });
      await run(50);
      for (let k = 1; k <= 5; k++) {
        await mouse.move(...at(u + ((u2 - u) * k) / 5, v + ((v2 - v) * k) / 5));
        await run(34);
      }
      await mouse.up({ button });
      await run(200);
    },
    // The page with the picture of the game. A screenshot has nothing at the place of a WebGPU canvas.
    async picture(file) {
      await run(20);
      await page.evaluate(async () => {
        const { hex, width, height } = await window.boinkPixels();
        const swaps = navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm';
        const bytes = new Uint8ClampedArray(width * height * 4);
        for (let i = 0; i < bytes.length; i++) bytes[i] = parseInt(hex.substr(2 * i, 2), 16);
        for (let i = 0; i < bytes.length; i += 4) {
          if (swaps) [bytes[i], bytes[i + 2]] = [bytes[i + 2], bytes[i]];
          bytes[i + 3] = 255;
        }
        const over = Object.assign(document.createElement('canvas'), { id: 'picture', width, height });
        over.style.cssText = 'position:absolute;inset:0;width:100%;height:100%';
        over.getContext('2d').putImageData(new ImageData(bytes, width, height), 0, 0);
        document.querySelector('canvas[data-gpu]').after(over);
      });
      await page.screenshot({ path: file });
      await page.evaluate(() => document.getElementById('picture').remove());
    },
    async close() {
      this.check(errors.length === 0, 'no error in the page', errors.slice(0, 3).join(' | '));
      await browser.close();
      server.close();
      process.exit(fails ? 1 : 0);
    },
  };
}
