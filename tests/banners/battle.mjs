// A person plays examples/banners/battle.roc in headless Chromium: the mouse selects squads and gives orders.
//   node tests/banners/battle.mjs CHECKOUT DIST      PW names Playwright; tests/banners/play.sh runs it
//
// The page says in words which squads are selected and what they do.
import { open } from './page.mjs';

// The small battle: the CPU draws it on a machine without a graphics card.
const player = await open(process.argv[2], process.argv[3], 'skirmish', { width: 640, height: 420 });
const { page, mouse, text, run, at, check, click, drag } = player;
check((await text('status')).startsWith('ready'), 'the battle starts', (await text('status')).slice(0, 16));

const squads = async () => Number(/^(\d+) squad/.exec(await text('chosen'))?.[1] ?? 0);

check((await text('chosen')) === '', 'nothing is selected at the start', await text('chosen'));
await drag([0.28, 0.4], [0.8, 0.94]);
const boxed = await squads();
check(boxed === 4, 'a box selects squads', await text('chosen'));
await drag([0.5, 0.4], [0.6, 0.35], 'right');
check(/on the march/.test(await text('chosen')), 'the second button sends them', await text('chosen'));
await page.keyboard.down('x');
await run(50);
await page.keyboard.up('x');
await run(200);
check((await squads()) === boxed && !/on the march/.test(await text('chosen')), 'X stops them', await text('chosen'));

// The squads stand in the lower half of the picture. A click on the land between their ranks selects
// none, so the test tries some places.
let one = 0;
let where = [];
for (let v = 0.64; v < 0.76 && one !== 1; v += 0.02) {
  await click(0.4, v);
  one = await squads();
  where = [0.4, v];
}
check(one === 1, 'a click selects one squad', await text('chosen'));
// Longer than a double click after the last one.
await run(500);
await mouse.move(...at(...where));
for (let k = 0; k < 2; k++) {
  await mouse.down();
  await run(40);
  await mouse.up();
  await run(60);
}
await run(300);
check((await squads()) === 2, 'a double click selects all of its kind in the picture', await text('chosen'));
await click(0.03, 0.97);
check((await squads()) === 0, 'a click on the land selects none', await text('chosen'));
await player.close();
