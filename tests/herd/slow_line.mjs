// A slow line between a player and the relay: each byte comes later, by a time that changes. It also
// reads what goes over the line, so that a test has the hashes and the bytes from outside of the game.
import net from 'node:net';

// The messages of one direction of a WebSocket. `each(payload, at)` gets the bytes in place, before
// they go on.
class Frames {
  constructor(each) {
    this.each = each;
    this.head = true;
    this.rest = Buffer.alloc(0);
  }

  // Gives the bytes that can go on.
  take(chunk) {
    this.rest = Buffer.concat([this.rest, chunk]);
    const done = [];
    if (this.head) {
      const end = this.rest.indexOf('\r\n\r\n');
      if (end < 0) return Buffer.alloc(0);
      this.head = false;
      done.push(this.rest.subarray(0, end + 4));
      this.rest = this.rest.subarray(end + 4);
    }
    for (;;) {
      const b = this.rest;
      if (b.length < 2) break;
      const masked = b[1] >> 7;
      let [size, at] = [b[1] & 127, 2];
      if (size === 126) {
        if (b.length < 4) break;
        [size, at] = [b.readUInt16BE(2), 4];
      } else if (size === 127) throw new Error('a message is too long');
      const mask = masked ? b.subarray(at, at + 4) : null;
      at += masked ? 4 : 0;
      if (b.length < at + size) break;
      const payload = b.subarray(at, at + size);
      const flip = () => mask && payload.forEach((_, i) => (payload[i] ^= mask[i & 3]));
      flip();
      if ((b[0] & 15) === 2) this.each(payload);
      flip();
      done.push(b.subarray(0, at + size));
      this.rest = b.subarray(at + size);
    }
    return Buffer.concat(done);
  }
}

const number = (b, at) => {
  let [n, shift] = [0, 0];
  while (b[at] & 128) {
    n += (b[at++] & 127) * 2 ** shift;
    shift += 7;
  }
  return [n + b[at++] * 2 ** shift, at];
};

// The turn that a payload of `lockstep` says (packages/lockstep/Wire.roc).
export function turnOf(p) {
  if (p[0] !== 16) return null;
  let [turn, at] = number(p, 1);
  const [ahead, flags] = [p[at], p[at + 1]];
  at += 2;
  let print = null;
  if (flags & 2) {
    let which;
    [which, at] = number(p, at);
    print = { number: which, hash: p.readUInt32LE(at) };
    at += 4;
  }
  return { turn, ahead, print, orders: at + (flags & 4 ? 8 : 0) };
}

// `delay()`: the milliseconds that a piece of bytes needs in one direction. The order stays.
export async function slowLine(port, delay) {
  const line = { up: 0, down: 0, prints: new Map(), turns: 0, ahead: [], change: null, closed: false, sockets: new Set() };
  const server = net.createServer((near) => {
    if (line.closed) return near.destroy();
    const far = net.connect(port, '127.0.0.1');
    let game = null;
    const pair = { cut: () => (near.destroy(), far.destroy()) };
    const said = new Frames((p) => {
      const t = p[0] === 0 && turnOf(p.subarray(1));
      if (!t) return;
      line.turns++;
      line.ahead.push(t.ahead);
      if (t.print) line.prints.set(t.print.number, t.print.hash);
    });
    const heard = new Frames((p) => p[0] === 1 && line.change?.(p[5], p.subarray(6)));
    const pipe = (from, to, isUp) => {
      // The timers of Node do not keep the order of two pieces, so one timer takes them from a list.
      const late = [];
      let timer = null;
      const go = () => {
        timer = null;
        for (; late.length && late[0].at <= Date.now(); late.shift()) late[0].run();
        if (late.length) timer = setTimeout(go, Math.max(0, late[0].at - Date.now()));
      };
      const later = (at, run) => {
        late.push({ at: Math.max(at, late.at(-1)?.at ?? 0), run });
        timer ??= setTimeout(go, Math.max(0, late[0].at - Date.now()));
      };
      from.setNoDelay(true);
      from.on('data', (chunk) => {
        game ??= isUp && /^GET \/relay /.test(chunk.toString('latin1', 0, 11));
        if (game) {
          line.sockets.add(pair);
          line[isUp ? 'up' : 'down'] += chunk.length;
          chunk = (isUp ? said : heard).take(Buffer.from(chunk));
        }
        later(Date.now() + delay(), () => to.writable && to.write(chunk));
      });
      from.on('close', () => {
        line.sockets.delete(pair);
        later(0, () => to.end());
      });
      from.on('error', () => {});
    };
    pipe(near, far, true);
    pipe(far, near, false);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  line.port = server.address().port;
  // Break the line, and take no new one until `mend`.
  line.cut = () => {
    line.closed = true;
    for (const s of line.sockets) s.cut();
  };
  line.mend = () => (line.closed = false);
  line.stop = () => (line.cut(), server.close());
  return line;
}
