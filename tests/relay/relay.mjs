// The relay program against real clients: node relay.mjs RELAY WORKDIR
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import fs from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import net from 'node:net';
import tls from 'node:tls';
import path from 'node:path';
import assert from 'node:assert/strict';

const [program, work] = process.argv.slice(2);
const site = path.join(work, 'site');
fs.mkdirSync(path.join(site, 'pics'), { recursive: true });
fs.writeFileSync(path.join(site, 'index.html'), '<p>the game');
fs.writeFileSync(path.join(site, 'app.wasm'), Buffer.alloc(300_000, 7));
fs.writeFileSync(path.join(work, 'secret.txt'), 'secret');
fs.writeFileSync(path.join(site, '.hidden'), 'secret');

const started = [];
async function relay(...args) {
	const p = spawn(program, ['--port', '0', ...args], { stdio: ['ignore', 'pipe', 'inherit'] });
	started.push(p);
	let text = '';
	p.stdout.on('data', (d) => (text += d));
	while (!/localhost:\d+\/relay/.test(text)) await Promise.race([once(p.stdout, 'data'), once(p, 'exit').then(() => assert.fail('the relay ended'))]);
	return { p, port: Number(/localhost:(\d+)\/relay/.exec(text)[1]), text: () => text };
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const until = async (what, f, ms = 5000) => {
	for (const end = Date.now() + ms; Date.now() < end; await sleep(5)) if (f()) return;
	assert.fail(`no ${what} within ${ms} ms`);
};

const hello = (how, seats, room, next = 0, key = Buffer.alloc(16), contract = 1) => {
	const n = Buffer.alloc(4);
	n.writeUInt32LE(next);
	return Buffer.concat([Buffer.from([0x52, 0x4c, contract, how, seats]), n, key, Buffer.from([room.length]), Buffer.from(room)]);
};
// A room with an owner.
const hosted = (how, seats, room, next = 0, key = Buffer.alloc(16)) => hello(how, seats, room, next, key, 2);
// A word to one seat. `next`: the number of the next message that the sender did not get yet.
const word = (next, to, payload) => {
	const n = Buffer.alloc(4);
	n.writeUInt32LE(next);
	return Buffer.concat([Buffer.from([4]), n, Buffer.from([to, payload.length]), Buffer.from(payload)]);
};
function line(url, first) {
	const ws = new WebSocket(url);
	ws.binaryType = 'arraybuffer';
	const l = { ws, got: [], said: [], words: [], closed: false, send: (...b) => ws.send(Buffer.concat(b.map((x) => Buffer.from(x)))) };
	ws.onopen = () => first && ws.send(first);
	ws.onmessage = (e) => {
		const b = Buffer.from(e.data);
		l.got.push(b);
		if (b[0] === 0) l.welcome = { seat: b[1], key: b.subarray(5, 21), next: b.readUInt32LE(21) };
		if (b[0] === 1) l.said.push({ number: b.readUInt32LE(1), from: b[5], payload: b.subarray(6) });
		if (b[0] === 5) l.welcome = { seat: b[1], seats: b[2], taken: b.readUInt16LE(3), key: b.subarray(5, 21), next: b.readUInt32LE(21) };
		if (b[0] === 4) l.words.push([b[1], ...b.subarray(2)]);
		if (b[0] === 3) l.why = b[1];
	};
	ws.onclose = () => (l.closed = true);
	ws.onerror = () => {};
	return l;
}
const get = (url, headers = {}, method = 'GET') =>
	new Promise((ok, no) => {
		const q = (url.startsWith('https') ? https : http).request(url, { headers, method, agent: false }, (r) => {
			const parts = [];
			r.on('data', (d) => parts.push(d)).on('end', () => ok({ status: r.statusCode, headers: r.headers, body: Buffer.concat(parts) }));
		});
		q.on('error', no).end();
	});
// Bytes as they are, because a client library repairs a bad path.
const raw = (port, bytes) =>
	new Promise((ok) => {
		const s = net.connect(port, '127.0.0.1');
		let got = '';
		s.on('data', (d) => (got += d.toString('latin1'))).on('close', () => ok(got)).on('error', () => ok(got));
		s.end(bytes);
	});

const tests = {
	async 'two seats over ws and wss hear the same, in one order'() {
		const { port } = await relay();
		const a = line(`ws://127.0.0.1:${port}/relay`, hello(1, 2, 'tea'));
		await until('welcome', () => a.welcome);
		const b = line(`wss://127.0.0.1:${port}/relay`, hello(2, 0, 'tea'));
		await until('welcome', () => b.welcome);
		assert.equal(b.welcome.seat, 1);
		for (let i = 0; i < 50; i++) {
			a.send([0, 16, i]);
			b.send([0, 17, i]);
		}
		// Long messages: two and four bytes of length, and many records.
		a.send([0], Buffer.alloc(200, 1));
		b.send([0], Buffer.alloc(16000, 2));
		await until('all messages', () => a.said.length === 104 && b.said.length === 103);
		assert.deepEqual(a.said.slice(1), b.said);
		assert.deepEqual(a.said.map((m) => m.number), a.said.map((_, i) => i));
		for (const [from, kind] of [[0, 16], [1, 17]]) assert.deepEqual(a.said.filter((m) => m.from === from && m.payload[0] === kind).map((m) => m.payload[1]), [...Array(50).keys()]);
	},

	async 'a line that breaks comes back and gets what it missed'() {
		const { port } = await relay();
		const url = `ws://127.0.0.1:${port}/relay`;
		const a = line(url, hello(1, 2, 'tea'));
		await until('welcome', () => a.welcome);
		const b = line(url, hello(2, 0, 'tea'));
		await until('welcome', () => b.said.length === 1);
		b.ws.close();
		await until('lost', () => a.said.some((m) => m.from === 255 && m.payload[0] === 1));
		a.send([0, 42]);
		const c = line(url, hello(3, 0, 'tea', 2, b.welcome.key));
		await until('the missed ones', () => c.said.length === 3);
		assert.deepEqual(c.said.map((m) => [m.number, m.from, ...m.payload]), [[2, 255, 1, 1], [3, 0, 42], [4, 255, 2, 1]]);
	},

	async 'refusals arrive before the line ends'() {
		const { port } = await relay();
		const url = `ws://127.0.0.1:${port}/relay`;
		for (const [first, why] of [[hello(2, 0, 'none'), 3], [Buffer.from('RL\x09'), 8], [Buffer.from('hello'), 1]]) {
			const l = line(url, first);
			await until('end', () => l.closed);
			assert.equal(l.why, why);
		}
	},

	async 'a word reaches one seat, and no other line gets a byte of it'() {
		const { port } = await relay();
		const url = `ws://127.0.0.1:${port}/relay`;
		const owner = line(url, hosted(1, 16, 'tea'));
		await until('welcome', () => owner.welcome);
		const b = line(url, hosted(2, 0, 'tea'));
		await until('welcome', () => b.welcome);
		const c = line(url, hosted(2, 0, 'tea'));
		await until('welcome', () => c.welcome);
		assert.deepEqual([b.welcome.seat, c.welcome.seat, c.welcome.seats, c.welcome.taken], [1, 2, 16, 7]);
		const others = c.got.length;
		owner.send(word(100, 1, [16, 200, 201]));
		await until('the word', () => b.words.length === 1);
		b.send(word(100, 0, [17, 9]));
		await until('the answer', () => owner.words.length === 1);
		// A player says words to the owner only.
		b.send(word(100, 2, [17, 8]));
		await sleep(100);
		owner.send([0, 16, 1]);
		await until('the message to all', () => c.said.some((m) => m.payload[0] === 16));
		assert.deepEqual([b.words[0], owner.words[0], c.words], [[0, 16, 200, 201], [1, 17, 9], []]);
		assert.ok(c.got.slice(others).every((m) => m[0] === 1), 'only numbered messages');
	},

	async 'a player joins the match that runs, and the room ends with its owner'() {
		const { port } = await relay();
		const url = `ws://127.0.0.1:${port}/relay`;
		const owner = line(url, hosted(1, 16, 'tea'));
		await until('welcome', () => owner.welcome);
		for (let i = 0; i < 20; i++) owner.send([0, 16, i]);
		await until('the messages', () => owner.said.length === 21);
		const b = line(url, hosted(2, 0, 'tea'));
		await until('welcome', () => b.said.length === 1);
		assert.ok(b.welcome.next >= 21, 'it gets nothing from before');
		b.send([2]);
		await until('left', () => owner.said.some((m) => m.from === 255 && m.payload[0] === 3));
		const c = line(url, hosted(2, 0, 'tea'));
		await until('welcome', () => c.welcome);
		assert.equal(c.welcome.seat, 1, 'the seat is free again');
		owner.send([2]);
		await until('the end', () => c.closed);
		assert.deepEqual([...c.said.at(-1).payload], [3, 0]);
		const late = line(url, hosted(2, 0, 'tea'));
		await until('refusal', () => late.closed);
		assert.equal(late.why, 3);
	},

	async 'a client of the other kind of room gets a refusal that says so'() {
		const { port } = await relay();
		const url = `ws://127.0.0.1:${port}/relay`;
		const a = line(url, hello(1, 2, 'tea'));
		const b = line(url, hosted(1, 16, 'milk'));
		await until('welcomes', () => a.welcome && b.welcome);
		for (const first of [hosted(2, 0, 'tea'), hello(2, 0, 'milk')]) {
			const l = line(url, first);
			await until('end', () => l.closed);
			assert.equal(l.why, 8);
		}
	},

	async 'only pages of the relay may open a line'() {
		const { port } = await relay('--origin', 'https://play.example.org');
		const ask = async (headers) => (await raw(port, `GET /relay HTTP/1.1\r\n${headers}connection: upgrade\r\nupgrade: websocket\r\nsec-websocket-version: 13\r\nsec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n`)).slice(9, 12);
		assert.equal(await ask('host: localhost\r\n'), '101');
		assert.equal(await ask('host: localhost\r\norigin: http://localhost:8788\r\n'), '101');
		assert.equal(await ask('host: localhost\r\norigin: https://play.example.org\r\n'), '101');
		assert.equal(await ask('host: localhost\r\norigin: https://evil.example.org\r\n'), '403');
		assert.equal(await ask('host: localhost\r\norigin: null\r\n'), '403');
		assert.equal(await ask('host: evil.example.org\r\norigin: http://evil.example.org\r\n'), '403');
		assert.equal(await ask('host: localhost\r\nhost: localhost\r\n'), '400');
	},

	async 'the site, over http and https'() {
		const { port } = await relay('--site', site);
		for (const scheme of ['http', 'https']) {
			const page = await get(`${scheme}://127.0.0.1:${port}/`);
			assert.deepEqual([page.status, String(page.body), page.headers['content-type']], [200, '<p>the game', 'text/html; charset=utf-8']);
			const wasm = await get(`${scheme}://127.0.0.1:${port}/app.wasm?v=1`);
			assert.deepEqual([wasm.status, wasm.body.length, wasm.body.every((b) => b === 7), wasm.headers['content-type']], [200, 300_000, true, 'application/wasm']);
			assert.equal(String((await get(`${scheme}://127.0.0.1:${port}/lobby/tea`)).body), '<p>the game');
			assert.equal((await get(`${scheme}://127.0.0.1:${port}/none.js`)).status, 404);
			assert.equal((await get(`${scheme}://127.0.0.1:${port}/`, {}, 'HEAD')).body.length, 0);
			assert.equal((await get(`${scheme}://127.0.0.1:${port}/`, {}, 'POST')).status, 400);
		}
		for (const p of ['/../secret.txt', '/pics/../../secret.txt', '/%2e%2e/secret.txt', '/.hidden', '/..%5csecret.txt', '//etc/passwd', '/pics'])
			assert.doesNotMatch(await raw(port, `GET ${p} HTTP/1.1\r\nhost: localhost\r\nconnection: close\r\n\r\n`), /secret|root:/, p);
	},

	async 'a page from another machine goes to https'() {
		const { port, text } = await relay('--lan', '--site', site, '--address', '192.0.2.7');
		assert.match(text(), new RegExp(`https://192\\.0\\.2\\.7:${port}/`));
		const r = await get(`http://127.0.0.1:${port}/a?b=1`, { host: `192.0.2.7:${port}` });
		assert.deepEqual([r.status, r.headers.location], [307, `https://192.0.2.7:${port}/a`]);
		assert.equal((await get(`https://127.0.0.1:${port}/`, { host: `192.0.2.7:${port}` })).status, 200);
	},

	async 'without --lan only this machine reaches it'() {
		const { port } = await relay();
		const others = Object.values((await import('node:os')).networkInterfaces()).flat().filter((i) => !i.internal && i.family === 'IPv4');
		for (const i of others) {
			const s = net.connect(port, i.address);
			const [e] = await Promise.race([once(s, 'error'), once(s, 'connect').then(() => [{ code: 'connected' }])]);
			assert.equal(e.code, 'ECONNREFUSED');
		}
	},

	async 'the same key gives the same certificate'() {
		const key = path.join(work, 'relay.key');
		const print = async () => {
			const { p, port } = await relay('--key', key);
			const s = tls.connect({ port, host: '127.0.0.1', ALPNProtocols: ['h2', 'http/1.1'] });
			await once(s, 'secureConnect');
			const c = s.getPeerX509Certificate();
			assert.deepEqual([s.getProtocol(), s.alpnProtocol, c.verify(c.publicKey)], ['TLSv1.3', 'http/1.1', true]);
			s.destroy();
			p.kill();
			await once(p, 'exit');
			return c.fingerprint256;
		};
		const first = await print();
		assert.equal(await print(), first);
		if (process.platform !== 'win32') assert.equal(fs.statSync(key).mode & 0o777, 0o600);
	},

	async 'a seat that says too much waits, and the other one plays on'() {
		const { port } = await relay();
		const url = `ws://127.0.0.1:${port}/relay`;
		const a = line(url, hello(1, 2, 'tea'));
		await until('welcome', () => a.welcome);
		const b = line(url, hello(2, 0, 'tea'));
		await until('welcome', () => b.welcome);
		const start = Date.now();
		for (let i = 0; i < 1000; i++) b.send([0, 16]);
		await sleep(1500);
		const loud = a.said.filter((m) => m.from === 1).length;
		assert.ok(loud >= 120 && loud <= 120 + 40 * ((Date.now() - start) / 1000 + 0.5), `${loud} messages`);
		const t = Date.now();
		a.send([0, 17]);
		await until('an answer', () => a.said.some((m) => m.from === 0 && m.payload[0] === 17));
		assert.ok(Date.now() - t < 500);
	},

	async 'any bytes, half requests and many lines do not stop it'() {
		const { p, port } = await relay('--site', site);
		let seed = 5;
		const rnd = (n) => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) % n;
		const good = [Buffer.from('GET / HTTP/1.1\r\nhost: localhost\r\n\r\n'), Buffer.from('GET /relay HTTP/1.1\r\nhost: localhost\r\nconnection: upgrade\r\nupgrade: websocket\r\nsec-websocket-version: 13\r\nsec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n')];
		for (let round = 0; round < 40; round++)
			await Promise.all(
				[...Array(10)].map(() => {
					const b = Buffer.concat([rnd(3) ? good[rnd(2)] : Buffer.from([22, 3, 1, 2]), Buffer.from([...Array(rnd(400))].map(() => rnd(256)))]);
					for (let i = rnd(4); i > 0; i--) b[rnd(b.length)] = rnd(256);
					return raw(port, b.subarray(0, rnd(2) ? b.length : rnd(b.length)));
				}),
			);
		// Requests from parts that a server knows, in any order.
		const pick = (list) => list[rnd(list.length)];
		const lines = ['host: localhost', 'connection: upgrade', 'connection: close', 'connection: keep-alive', 'upgrade: websocket', 'upgrade: h2c', 'sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==', 'sec-websocket-key: x', 'sec-websocket-version: 13', 'content-length: 3', 'content-length: 99999999999', 'transfer-encoding: chunked', 'transfer-encoding: gzip, chunked', 'expect: 100-continue', 'expect: x', 'origin: http://localhost', 'range: bytes=0-1', 'content-encoding: gzip', 'x'];
		for (let round = 0; round < 150; round++)
			await Promise.all(
				[...Array(20)].map(() => {
					const one = () => `${pick(['GET', 'HEAD', 'POST', 'PUT', 'OPTIONS', 'CONNECT', 'X'])} ${pick(['/', '/relay', '/app.wasm', '/none.js', '*', 'http://localhost/', '/%'])} HTTP/${pick(['1.1', '1.0', '2.0'])}\r\n${['host: localhost', ...[...Array(rnd(5))].map(() => pick(lines))].join('\r\n')}\r\n\r\n${pick(['', 'abc', '3\r\nabc\r\n0\r\n\r\n'])}`;
					return raw(port, one() + (rnd(2) ? one() : ''));
				}),
			);
		assert.equal(p.exitCode ?? p.signalCode, null);
		// More quiet connections than there is room for: later ones are refused, and none stay for long.
		const quiet = [...Array(300)].map(() => net.connect(port, '127.0.0.1').on('error', () => {}));
		await sleep(12_000);
		assert.equal((await get(`http://127.0.0.1:${port}/`)).status, 200);
		for (const s of quiet) s.destroy();
		assert.equal(p.exitCode ?? p.signalCode, null);
	},
};

let failed = 0;
for (const [name, test] of Object.entries(tests)) {
	try {
		await test();
		console.log(`ok   ${name}`);
	} catch (e) {
		failed++;
		console.log(`FAIL ${name}\n${e.stack}`);
	}
	for (const p of started.splice(0)) if (p.exitCode === null && p.signalCode === null) p.kill();
}
process.exit(failed ? 1 : 0);
