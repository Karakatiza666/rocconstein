"""Makes the images and sounds of the game in this folder. The output is in git.

Usage: python3 -I examples/dots/art/make.py
"""
import math
import os
import random
import struct
import zlib

here = os.path.dirname(os.path.abspath(__file__))
RATE = 22050
MUSIC_RATE = 11025

COLOURS = {
    ".": (0, 0, 0, 0),
    "k": (24, 20, 37, 255),
    "w": (255, 255, 255, 255),
    "l": (192, 203, 220, 255),
    "g": (90, 105, 136, 255),
    "c": (44, 232, 245, 255),
    "b": (0, 153, 219, 255),
    "r": (255, 0, 68, 255),
    "d": (158, 40, 53, 255),
    "o": (254, 174, 52, 255),
}

SHIP = """
.......ww.......
......wllw......
......wllw......
.....wlcclw.....
.....wlbblw.....
.....wlbblw.....
....wllbbllw....
....wllllllw....
.r.wllllllllw.r.
.r.wlllllllgw.r.
.wwllgllllgllww.
wllllgllllgllllw
wlggggllllgggglw
wwww.wggggw.wwww
.....wo..ow.....
......o..o......
"""

BOLT = """
..c..
.cwc.
bcwcb
bcwcb
bcwcb
bcwcb
.cwc.
.bcb.
..b..
"""

HEART = """
.kk...kk.
krrk.krrk
krwrkrrrk
krrrrrrdk
krrrrrrdk
.krrrrdk.
..krrdk..
...kdk...
....k....
"""


def png(width, height, pixel):
    chunk = lambda name, body: struct.pack(">I", len(body)) + name + body + struct.pack(">I", zlib.crc32(name + body))
    rows = b"".join(b"\0" + b"".join(bytes(pixel(x, y)) for x in range(width)) for y in range(height))
    head = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")


def picture(text):
    rows = text.split()
    return png(len(rows[0]), len(rows), lambda x, y: COLOURS[rows[y][x]])


def rock(side, seed):
    """A round stone with a light from the top left, a dark outline and some craters."""
    rng = random.Random(seed)
    middle = (side - 1) / 2
    waves = [(n, rng.uniform(0.02, 0.07), rng.uniform(0, 2 * math.pi)) for n in (2, 3, 5)]
    craters = [(-0.35, 0.3, 0.26), (0.3, -0.15, 0.2), (0.15, 0.5, 0.15)][: side // 9]
    shades = [(38, 43, 68), (58, 68, 102), (90, 105, 136), (139, 155, 180)]

    def inside(x, y):
        dx, dy = x - middle, y - middle
        turn = math.atan2(dy, dx)
        return math.hypot(dx, dy) <= middle * (0.87 + sum(a * math.sin(n * turn + p) for n, a, p in waves))

    def pixel(x, y):
        if not inside(x, y):
            return COLOURS["."]
        if not all(inside(x + i, y + j) for i, j in ((1, 0), (-1, 0), (0, 1), (0, -1))):
            return COLOURS["k"]
        u, v = (x - middle) / middle, (y - middle) / middle
        light = 0.6 - 0.36 * (u + v) - 0.25 * (u * u + v * v)
        for cx, cy, r in craters:
            away = math.hypot(u - cx, v - cy) / r
            if away < 1:
                light = 0.3 + 0.3 * ((u - cx) + (v - cy)) / r
        return (*shades[max(0, min(3, int(light * 4)))], 255)

    return png(side, side, pixel)


def wav(rate, samples):
    body = b"".join(struct.pack("<h", max(-32767, min(32767, round(32767 * s)))) for s in samples)
    return b"RIFF" + struct.pack("<I", 36 + len(body)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, rate, 2 * rate, 2, 16) + b"data" + struct.pack("<I", len(body)) + body


def sweep(seconds, high, low, loud, duty=0.5):
    """A square wave whose pitch falls."""
    phase, out = 0.0, []
    count = int(seconds * RATE)
    for i in range(count):
        t = i / count
        phase += (high * (low / high) ** t) / RATE
        out.append(loud * (1 - t) ** 1.5 * (1 if phase % 1 < duty else -1))
    return out


def noise(seconds, loud, first, last):
    """Noise behind a low-pass filter that closes. It starts loud at once."""
    rng = random.Random(7)
    level, out = 0.0, []
    count = int(seconds * RATE)
    for i in range(count):
        t = i / count
        part = first * (last / first) ** t
        level += part * (rng.choice((-1, 1)) - level)
        out.append(loud * (1 - t) ** 2 * level / math.sqrt(part))
    return out


def music():
    """Four bars that repeat without a jump: a soft arpeggio over a bass."""
    chords = [(57, 60, 64, 69), (53, 57, 60, 65), (48, 55, 60, 64), (55, 59, 62, 67)]
    step = MUSIC_RATE // 8
    out = [0.0] * (step * 64)

    def note(start, key, length, loud):
        hertz = 440 * 2 ** ((key - 69) / 12)
        for i in range(length):
            t = i / MUSIC_RATE
            fade = min(1, i / 60) * (1 - i / length) ** 2
            wave = sum(math.sin(2 * math.pi * hertz * k * t) / k ** 2 for k in (1, 3))
            out[(start + i) % len(out)] += loud * fade * wave

    for bar, chord in enumerate(chords):
        for i in range(16):
            note((bar * 16 + i) * step, chord[(0, 1, 2, 3, 2, 1, 2, 3)[i % 8]] + (12 if i % 16 > 8 else 0), 3 * step, 0.13)
        for i in (0, 6, 10):
            note((bar * 16 + i) * step, chord[0] - 24, 5 * step, 0.3)
    return out


files = {
    "ship.png": picture(SHIP),
    "bolt.png": picture(BOLT),
    "heart.png": picture(HEART),
    "rock_large.png": rock(32, 3),
    "rock_medium.png": rock(20, 5),
    "rock_small.png": rock(12, 8),
    "pew.wav": wav(RATE, sweep(0.13, 1100, 220, 0.35, 0.25)),
    "tick.wav": wav(RATE, sweep(0.05, 500, 300, 0.4)),
    "boom.wav": wav(RATE, noise(0.6, 0.5, 0.4, 0.02)),
    "ouch.wav": wav(RATE, sweep(0.5, 320, 40, 0.5)),
    "music.wav": wav(MUSIC_RATE, music()),
}
for name, data in files.items():
    with open(os.path.join(here, name), "wb") as f:
        f.write(data)
