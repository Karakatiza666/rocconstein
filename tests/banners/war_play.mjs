// A person plays the war of examples/banners in headless Chromium: from 18 peasants to the second era
// and a fight, with the mouse and the buttons of the panel.
//   node tests/banners/war_play.mjs CHECKOUT DIST [PICTURES]      tests/banners/play.sh runs it
//
// The whole war needs GPU=hw, and then it takes about four minutes. With no graphics card a frame takes
// a second, and the test ends after the first food. tests/banners/town.sh plays the plan with no picture.
//
// It reads only what the page says. A place is a point of the land in metres: the small map brings the
// camera there, and then the land is under the middle of the picture.
import { open } from './page.mjs';

const player = await open(process.argv[2], process.argv[3], 'easy', { width: 960, height: 640 });
const { page, mouse, text, run, at, check, click, drag } = player;

const picture = async (name) => process.argv[4] && player.picture(`${process.argv[4]}/${name}.png`);
const number = async (id) => Number((await text(id)).split(' ')[0].trim());
// Seconds of the game, five frames for each.
const pass = (seconds) => run(seconds * 1000, 200);
const middle = [0.5, 0.45];
// The small map shows 400 m from 56 m on, and its left is high x.
const look = async (x, z) => {
  const [left, top] = at(0, 0);
  await mouse.move(left + 10 + (150 * (456 - x)) / 400, top + 10 + (150 * (456 - z)) / 400);
  await run(50);
  await mouse.down();
  await run(50);
  await mouse.up();
  await mouse.move(...at(...middle));
  await run(300);
};
// A button of the panel by the start of its text. False when the player cannot press it.
const press = async (name) => {
  const button = page.locator('.panel button', { hasText: new RegExp(`^${name}`) }).first();
  if (!(await button.count()) || (await button.isDisabled())) return false;
  await button.click();
  await run(400);
  return true;
};
const endless = async (name) => {
  await page.getByRole('button', { name: `${name} without end` }).click();
  await run(400);
};
const idle = async () => {
  if (!(await press('\\d+ idle'))) return 0;
  return Number(/^(\d+) peasant/.exec(await text('title'))?.[1] ?? ((await text('title')) === 'Peasant' ? 1 : 0));
};
// The selected ones go to a place, or work there.
const right = async (x, z) => {
  await look(x, z);
  await click(...middle, 'right');
  return true;
};
// Those who have nothing to do.
const send = async (x, z) => (await idle()) > 0 && right(x, z);
const until = async (what, seconds, done) => {
  for (let t = 0; t < seconds; t += 5) {
    if (await done()) return check(true, what, `after ${t} s`);
    await pass(5);
  }
  check(false, what, `not after ${seconds} s: ${await page.evaluate(() => document.querySelector('.panel').innerText.replace(/\s+/g, ' '))}`);
};
// The selected peasants build it at a place.
const build = async (name, x, z) => {
  await look(x, z);
  if (!(await press(name))) return false;
  await mouse.move(...at(...middle));
  // The panel is made again 5 times in a second.
  await run(400);
  const said = await text('trouble');
  await click(...middle);
  if (said !== 'Click to build here') console.log(`${name} at ${x}, ${z}: ${said}`);
  return said === 'Click to build here';
};
const select = async (x, z) => {
  await look(x, z);
  await click(...middle);
  return text('title');
};

check((await text('people')) === '18 / 40', '18 peasants and a hall', await text('people'));
await drag([0.2, 0.25], [0.8, 0.7]);
check((await text('title')) === '18 peasants', 'a box selects the peasants', await text('title'));
check(await build('Mill', 230, 126), 'a mill has its place', await text('detail'));
check((await select(256, 100)) === 'Hall', 'a click selects the hall', await text('title'));
await endless('Peasant');
check(/^Peasant, without end/.test(await text('work')), 'the hall trains peasants without end', await text('work'));
await pass(30);
const food = await number('good-Food');
await pass(20);
check((await number('good-Food')) > food - 150, 'the fields feed the town', `${food} to ${await number('good-Food')}`);

if (process.env.GPU !== 'hw') await player.close();

// Each time around, those with nothing to do take the next job. A building is a job for them too, and
// one that costs too much waits.
const jobs = [
  () => build('Storehouse', 206, 96),
  () => build('Home', 262, 136),
  () => right(186, 106),
  () => build('Mine', 188, 140),
  () => build('Home', 276, 136),
  () => build('Mine', 190, 80),
  () => build('Mill', 290, 122),
  () => build('Home', 262, 150),
  () => right(186, 106),
  () => right(190, 80),
  () => build('Barracks', 290, 90),
  // More hands build faster.
  () => right(290, 90),
  () => right(290, 90),
  () => right(190, 80),
  () => right(318, 82),
  () => build('Home', 276, 150),
  () => build('Academy', 226, 80),
  () => right(226, 80),
  () => build('Market', 226, 146),
  () => right(226, 146),
  () => right(326, 122),
];
let next = 0;
const rule = async () => {
  if (next < jobs.length && (await idle()) > 0 && (await jobs[next]())) next++;
  await page.keyboard.press('Escape');
  await pass(5);
};
const panel = () => page.evaluate(() => document.querySelector('.panel').innerText.replace(/\s+/g, ' '));
for (let k = 0; k < 60 && next < jobs.length; k++) {
  await rule();
}
check(next === jobs.length, 'the town has all buildings for the second era', await panel());

// Room for soldiers: no more peasants, and some soldiers before the enemy comes.
check((await select(256, 100)) === 'Hall' && (await press('Stop')), 'the hall stops', await text('people'));
check((await select(290, 90)) === 'Barracks', 'a click selects the barracks', await text('detail'));
for (let k = 0; k < 8; k++) {
  await page.getByRole('button', { name: '5 of Pikeman' }).click();
  await run(100);
}
await run(400);
check(/^Pikeman, (39|40) to come/.test(await text('work')), 'the barracks trains 40 pikemen', await text('work'));
await send(190, 80);
await until('the market stands', 150, async () => {
  await send(226, 146);
  return (await select(226, 146)) === 'Market' && (await page.locator('.market').count()) === 1;
});
// Those with nothing to do walk away and stand there.
await send(240, 170);
await run(400);
check(/on the way/.test(await text('detail')), 'peasants walk to a point', await text('detail'));
// The market gives gold for iron.
await select(226, 146);
await page.getByRole('button', { name: 'Give Iron' }).click();
await run(100);
await picture('market');
let trades = 0;
const paid = async () => {
  const gold = await number('good-Gold');
  if ((await number('good-Iron')) > 2300 && gold < 3000) {
    await page.getByRole('button', { name: 'Get Gold' }).click();
    await run(400);
    if ((await number('good-Gold')) > gold) trades++;
  }
  return (await number('good-Food')) >= 5000 && gold >= 3000 && (await number('good-Iron')) >= 2000;
};
await until('the town can pay the second era', 400, paid);
check(trades > 0, 'the market gave gold for iron', trades);
check((await select(226, 80)) === 'Academy', 'a click selects the academy', await text('detail'));
await picture('academy');
check(await press('New era'), 'the academy learns the second era', await text('work'));
await until('the second era', 200, async () => (await page.locator('.card.known', { hasText: 'New era' }).count()) === 1);
await look(256, 110);
await picture('town');
// All soldiers who stand before the barracks go to the hall of the enemy.
await look(290, 100);
// The panel covers the lower part of the picture.
await drag([0.98, 0.1], [0.02, 0.6]);
const men = async () => Number(/(\d+) men/.exec(await text('detail'))?.[1] ?? 0);
const army = await men();
check(army >= 40, 'a box selects the soldiers', await text('detail'));
check((await press('Column')) && (await press('Line')), 'the panel has the forms of a squad', await text('detail'));
await right(256, 412);
await pass(2);
check(/on the march|attacking/.test(await text('detail')), 'they go to the enemy', await text('detail'));
await until('a fight', 400, async () => (await men()) < army);
await look(256, 400);

await picture('fight');
await player.close();
