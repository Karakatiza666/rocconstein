// The browser of the author in run-yard.txt: writes each new state of the page to a file, until the server ends.
//   node page.mjs URL FILE     PW names Playwright
import { appendFileSync } from 'node:fs';

const [url, file] = process.argv.slice(2);
const { chromium } = await import(process.env.PW);
const env = { ...process.env };
for (const name of ['DISPLAY', 'WAYLAND_DISPLAY', 'DBUS_SESSION_BUS_ADDRESS', 'XAUTHORITY', 'SSH_AUTH_SOCK']) delete env[name];
const browser = await chromium.launch({ env });
try {
  const page = await browser.newPage();
  await page.goto(url);
  let last = '';
  for (const end = Date.now() + 200000; Date.now() < end; await new Promise((r) => setTimeout(r, 50))) {
    if (!(await fetch(url).catch(() => null))) break;
    const text = (await page.evaluate(() => document.getElementById('status')?.textContent).catch(() => '')) ?? '';
    const state = text.replace(/(steps|x)=\S+ /g, '');
    if (state && state !== last) appendFileSync(file, `${(last = state)}\n`);
  }
} finally {
  await browser.close();
}
