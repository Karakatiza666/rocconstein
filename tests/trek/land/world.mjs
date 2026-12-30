// Makes the world of the land test: node world.mjs <folder of the app>. It writes
// - art/vale/land/X_Z.png: the heights of examples/trek/Hills.roc for the seed 7 around the origin, 2,048 x
//   2,048 samples with a metre between them, in 2 x 2 tiles with 16 bits,
// - Places.roc: the crates of this world, as a level editor could write them.
// The files are not in git. The same numbers come out on each machine.
import { mkdirSync, writeFileSync } from 'node:fs';
import { crc32, deflateSync } from 'node:zlib';

const out = process.argv[2];
const SIDE = 2048;
const TILE = 1024;
// The metres of white. Black is 0.
const HIGH = 160;
const SEED = 7n;

const mask = (1n << 64n) - 1n;
const value = (seed, i, k) => {
  const a = (seed * 0x9e3779b97f4a7c15n + BigInt.asUintN(64, BigInt(i)) * 0xbf58476d1ce4e5b9n + BigInt.asUintN(64, BigInt(k)) * 0x94d049bb133111ebn) & mask;
  const b = ((a ^ (a >> 31n)) * 0xd6e8feb86659fd93n) & mask;
  return Number((b ^ (b >> 32n)) % 65536n) / 65535;
};
const smooth = (t) => t * t * t * (t * (t * 6 - 15) + 10);
const noise = (seed, period) => {
  const known = new Map();
  const at = (i, k) => {
    const key = i * 65536 + k;
    if (!known.has(key)) known.set(key, value(seed, i, k));
    return known.get(key);
  };
  return (x, z) => {
    const [i, k] = [Math.floor(x / period), Math.floor(z / period)];
    const [u, v] = [smooth(x / period - i), smooth(z / period - k)];
    return (at(i, k) * (1 - u) + at(i + 1, k) * u) * (1 - v) + (at(i, k + 1) * (1 - u) + at(i + 1, k + 1) * u) * v;
  };
};
const [far, wide, hill, bump] = [noise(SEED, 640), noise(SEED + 1n, 224), noise(SEED + 2n, 72), noise(SEED + 3n, 19)];
const height = (x, z) => {
  const f = far(x, z);
  return f * f * 110 + wide(x, z) * 26 + hill(x, z) * (4 + f * 9) + bump(x, z) * 1.1;
};

const chunk = (name, data) => {
  const body = Buffer.concat([Buffer.from(name), data]);
  const [size, sum] = [Buffer.alloc(4), Buffer.alloc(4)];
  size.writeUInt32BE(data.length);
  sum.writeUInt32BE(crc32(body));
  return Buffer.concat([size, body, sum]);
};
const png = (side, grey) => {
  const rows = Buffer.alloc((2 * side + 1) * side);
  for (let z = 0; z < side; z++) for (let x = 0; x < side; x++) rows.writeUInt16BE(grey(x, z), (2 * side + 1) * z + 1 + 2 * x);
  const head = Buffer.alloc(13);
  head.writeUInt32BE(side, 0);
  head.writeUInt32BE(side, 4);
  head[8] = 16;
  return Buffer.concat([Buffer.from('\x89PNG\r\n\x1a\n', 'latin1'), chunk('IHDR', head), chunk('IDAT', deflateSync(rows, { level: 1 })), chunk('IEND', Buffer.alloc(0))]);
};

mkdirSync(`${out}/art/vale/land`, { recursive: true });
for (const row of [0, 1]) {
  for (const column of [0, 1]) {
    const grey = (x, z) => Math.round((height(column * TILE + x - SIDE / 2, row * TILE + z - SIDE / 2) / HIGH) * 65535);
    writeFileSync(`${out}/art/vale/land/${column}_${row}.png`, png(TILE, grey));
  }
}

// A crate each 40 m along the way of the walk of app.roc, a circle through the origin, 1.5 m beside it.
const RADIUS = 335;
const places = [];
for (let n = 1; n < 52; n++) {
  const turn = (n / 52) * 2 * Math.PI;
  const x = Math.round(RADIUS - (RADIUS + 1.5) * Math.cos(turn));
  const z = Math.round((RADIUS + 1.5) * Math.sin(turn));
  places.push(`\t\t{ x: ${x}, y: ${height(x, z).toFixed(3)}, z: ${z} },`);
}
writeFileSync(`${out}/Places.roc`, `## The crates of the world, made by tests/trek/land/world.mjs.\nPlaces :: [].{\n\tcrates : List({ x : F32, y : F32, z : F32 })\n\tcrates = [\n${places.join('\n')}\n\t]\n}\n`);
