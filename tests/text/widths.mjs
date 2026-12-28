// Writes packages/text/widths.txt: texts and their widths from the text engine of a browser.
// The Roc test of `Book` lays out the same texts and must get the same widths.
//   node tests/text/widths.mjs PATH/TO/playwright/index.mjs
// The file is in the repository, because the widths depend on the fonts of the machine.
import fs from 'node:fs'; import path from 'node:path'; import { fileURLToPath } from 'node:url';

const { chromium } = await import(path.resolve(process.argv[2]));
const file = path.join(path.dirname(fileURLToPath(import.meta.url)), '../../packages/text/widths.txt');

// [font, text, whether the text engine must draw the text as a whole]
const texts = [
  ['Liberation Sans', 'Gold', false],
  ['Liberation Sans', 'The quick brown fox jumps over 13 lazy dogs.', false],
  ['Liberation Sans', 'AVATAR To. Wa, LT', false],
  ['Liberation Sans', '  two  spaces  ', false],
  ['Liberation Sans', 'Größe, façade, Ærøskøbing', false],
  ['Liberation Sans', 'Счёт и Οδός', false],
  ['Liberation Serif', 'fjord, waffle', false],
  ['Liberation Mono', '0123456789 +-.,:%/', false],
  ['IPAGothic', '漢字かなカナ、。', false],
  ['Liberation Sans', 'Hi 😀⭐', false],
  ['Liberation Sans', '👍🏽 👩‍🚀 🇯🇵', false],
  ['FreeSans', 'नमस्ते', true],
  ['FreeSans', ' नमस्ते दुनिया ', true],
  ['DejaVu Sans, FreeSans', 'مرحبا', true],
  ['DejaVu Sans, FreeSans', 'مرحبا بالعالم ', true],
  ['Liberation Sans', 'e\u0301a\u0308', true],
];

const browser = await chromium.launch({ headless: true });
const page = await browser.newPage();
const rows = await page.evaluate((texts) => {
  const context = document.createElement('canvas').getContext('2d');
  const segments = new Intl.Segmenter('en', { granularity: 'grapheme' });
  return texts.map(([family, text, whole]) => {
    context.font = `400 64px ${family}`;
    // A book draws each character alone and adds the kerning of each pair, so the text has no
    // ligatures. A whole text is shaped by the engine, with its kerning.
    context.textRendering = whole ? 'auto' : 'optimizeSpeed';
    const width = (t, kerning = 'normal') => ((context.fontKerning = kerning), Math.round(context.measureText(t).width / 64 * 100000));
    const core = text.trim();
    const units = whole ? [core, ' '] : [...segments.segment(text)].map((s) => s.segment);
    const pairs = whole ? [] : units.slice(1).map((right, i) => [units[i], right]);
    const kerns = new Map(pairs.map(([a, b]) => [`${a}\u0001${b}`, width(a + b) - width(a + b, 'none')]).filter(([, v]) => v));
    return [text, width(text), ...[...new Set(units)].flatMap((u) => [u, width(u)]), ...[...kerns].flat()].join('\t');
  });
}, texts);
await browser.close();
fs.writeFileSync(file, rows.join('\n') + '\n');
