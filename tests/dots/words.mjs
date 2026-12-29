// The texts of tests/dots/words against the same texts from the 2D canvas of the browser, at the
// same places and in the same font. The two agree only if the shaping, the widths, the kerning, the
// order and the baseline of the book are those of the browser.
// It draws at the 48 pixels of the sheets, scaled to the size of the rows.
//   node words.mjs <dist> [picture.png]
import { check, failed, open, until } from './page.mjs';

// The texts of app.roc with the number in them. Pictures between braces are left out: `icons`.
const ROWS = {
  latin: 'Hamburgefonstiv, 1,234 €',
  caps: 'AVATAR To. Ty “quoted”',
  arabic: 'اضغط للبدء',
  arabic_n: 'النقاط: 90210 نقطة',
  hindi: 'शुरू करने के लिए दबाएँ',
  emoji: 'Level 90210 🚀 👩‍🚀 ❤️ 🇫🇷',
  cjk: 'スコア：高得点 得分',
  marks: 'Ñandú Ångström ệ ǖ',
  tiny: null,
  icons: null,
};
const HEIGHT = 52;
const WIDTH = 640;

const t = await open(process.argv[2], { width: 1000, height: 700 });
check(await until(async () => (await t.text('status')) === 'ready'), 'the book is built');
check(await until(() => t.page.evaluate(() => window.boinkFrames?.length > 0)), 'the book has its first picture');

// The brightness of a row, from 40 pixels above the baseline to 11 below. The line on the baseline
// has no part in it.
async function rows() {
  const { at } = await t.pixels();
  return Object.keys(ROWS).map((_, r) => {
    const out = [];
    for (let y = 10 + HEIGHT * r; y < 10 + HEIGHT * (r + 1); y++) for (let x = 20; x < WIDTH; x++) out.push(Math.abs(y - (50 + HEIGHT * r)) <= 1 ? 0 : Math.max(...at(x, y).slice(0, 3)));
    return out;
  });
}
const expected = (text) =>
  t.page.evaluate(
    ({ text, HEIGHT, WIDTH }) => {
      const c = document.createElement('canvas');
      [c.width, c.height] = [WIDTH, HEIGHT];
      const g = c.getContext('2d');
      g.fillRect(0, 0, WIDTH, HEIGHT);
      g.fillStyle = '#fff';
      g.font = '400 48px sans-serif';
      g.fontKerning = 'normal';
      g.setTransform(34 / 48, 0, 0, 34 / 48, 30, 40);
      g.fillText(text, 0, 0);
      const { data } = g.getImageData(0, 0, WIDTH, HEIGHT);
      const out = [];
      for (let y = 0; y < HEIGHT; y++) for (let x = 20; x < WIDTH; x++) out.push(Math.abs(y - 40) <= 1 ? 0 : Math.max(...data.slice(4 * (y * WIDTH + x), 4 * (y * WIDTH + x) + 3)));
      return out;
    },
    { text, HEIGHT, WIDTH },
  );
// 1 for two equal pictures.
function alike(a, b) {
  const dot = (p, q) => p.reduce((sum, v, i) => sum + v * q[i], 0);
  return dot(a, b) / Math.sqrt(dot(a, a) * dot(b, b) || 1);
}

const first = await rows();
for (const [r, [name, text]] of Object.entries(ROWS).entries()) {
  const ink = first[r].filter((v) => v > 128).length;
  if (text === null) check(ink > 500, `${name}: the row has ink (${ink} pixels)`);
  else {
    const same = alike(first[r], await expected(text));
    check(same > 0.93, `${name}: as the browser draws it (${same.toFixed(3)})`);
  }
}
if (process.argv[3]) await t.shot(process.argv[3]);

await t.page.click('#second');
const latin = await expected('Another language');
check(await until(async () => alike((await rows())[0], latin) > 0.93), 'another language: its text');
const second = await rows();
check(second.slice(1).every((row, r) => alike(row, first[r + 1]) > 0.999), 'the texts that are equal in both languages stay');
check(t.errors.length === 0 && t.missing.size === 0, `no error (${[...t.errors, ...t.missing].join('; ')})`);
await t.close();
process.exit(failed() ? 1 : 0);
