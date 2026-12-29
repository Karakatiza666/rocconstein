// A tape of the walk of app.roc: node tape.mjs <dist of the test app> [turns]. The first page has
// slow cell services and records its turns with the answers in their mail. The second page has the
// services as they are and plays the tape: each of its turns must give the command list of the tape,
// and the world at the end must be the same. BOINK names the checkout.
import { check, failed } from '../dots/page.mjs';
import { sleep, until, walk } from './drive.mjs';

const [dist, turns = '1500'] = process.argv.slice(2);
const www = `${process.env.BOINK}/platforms/web/www`;
const tools = [{ path: `${www}/tape.js` }, { path: `${www}/test-tape.js` }];
const size = process.env.GPU === 'hw' ? { width: 640, height: 480 } : { width: 240, height: 300 };

const first = await walk(dist, { ...size, init: tools, late: [40, 900] });
check(await until(() => first.page.evaluate(() => testTape.started()), 120000), 'the loop asks for its first turn');
await first.page.evaluate(() => testTape.record());
await until(async () => (await first.page.evaluate(() => testTape.turns())) >= Number(turns), 600000);
// In one call, so that no turn comes between the tape and the state.
const { tape, state } = await first.page.evaluate(() => ({ tape: testTape.save(), state: document.getElementById('state').textContent }));
check(first.errors.length === 0, `no error while it records (${first.errors.slice(0, 3).join('; ')})`);
await first.close();
check(Number(state.split(' ')[1]) > 50, `the tape has a walk (${(tape.length / 2e6).toFixed(1)} MB, state ${state})`);

const base64 = Buffer.from(tape, 'hex').toString('base64');
const second = await walk(dist, { ...size, init: [{ content: `window.tapeToPlay = '${base64}'` }, ...tools] });
check(await until(async () => (await second.page.evaluate(() => testTape.left())) === 0, 600000), `the tape plays to its end (it waits for: ${await second.page.evaluate(() => JSON.stringify(testTape.waits()))})`);
await sleep(500);
const [played, differs, refused] = await second.page.evaluate(() => [testTape.turns(), testTape.result(), testTape.refused()]);
check(refused === '' && differs === '' && played >= Number(turns), `${played} turns have the command lists of the tape (${refused}${differs})`);
check((await second.text('state')) === state, `the same world at the end (${await second.text('state')})`);
await second.close();
console.log(failed() === 0 ? 'trek tape: all checks passed' : `trek tape: ${failed()} checks failed`);
process.exit(failed() === 0 ? 0 : 1);
