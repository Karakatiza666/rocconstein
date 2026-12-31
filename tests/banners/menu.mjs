// The menu of the war of examples/banners in headless Chromium: it opens over a war of two computers,
// begins the war that the player chose, and stops and goes on with it.
//   node tests/banners/menu.mjs CHECKOUT DIST [PICTURES]      tests/banners/play.sh runs it
import { open } from './page.mjs';

const player = await open(process.argv[2], process.argv[3], '', { width: 960, height: 640 });
const { page, text, run, check } = player;
const picture = async (name) => process.argv[4] && player.picture(`${process.argv[4]}/${name}.png`);
const steps = async () => Number(/steps=(\d+)/.exec(await text('status'))?.[1] ?? -1);
const press = async (name) => {
  await page.getByRole('button', { name }).click();
  await run(300);
};
const shown = (name) => page.getByRole('button', { name }).count();

check((await page.locator('.menu').count()) === 1 && (await page.locator('.panel').count()) === 0, 'the page opens with the menu', await text('status'));
check((await shown('Go on')) === 0, 'there is no war to go on with', await shown('Go on'));
const hashes = async () => [...(await text('status')).matchAll(/hash=(\d+)/g)].map((m) => m[1]);
const sides = await hashes();
const before = await steps();
await run(4000, 200);
check((await steps()) > before + 60, 'a war of two computers runs behind it', `${before} to ${await steps()}`);
await picture('menu');

await press(/^Karsk/);
await press(/^Hard/);
const chosen = await page.locator('.menu [aria-pressed="true"] b').allTextContents();
check(chosen.join() === 'Karsk,Hard', 'the nation and the level are chosen', chosen);
await press('Begin the war');
check((await steps()) < 20, 'a new war begins', await steps());
check((await page.locator('.menu').count()) === 0 && (await text('people')) === '18 / 40', 'the player has a town', await text('people'));
check((await hashes()).join() === sides.reverse().join() && sides[0] !== sides[1], 'the player has the nation Karsk', await text('status'));

await press('Menu');
const still = await steps();
await run(2000, 200);
check((await steps()) === still, 'the war stands still under the menu', `${still} to ${await steps()}`);
await press('Go on');
await run(2000, 200);
check((await steps()) > still + 20, 'it goes on', `${still} to ${await steps()}`);
await player.close();
