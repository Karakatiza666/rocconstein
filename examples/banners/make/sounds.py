#!/usr/bin/env python3
"""Makes the sounds of the battle: noise and sines, no recording.

    python3 -I examples/banners/make/sounds.py [FOLDER]      (default: examples/banners/art/sounds)
"""
import math
import pathlib
import random
import struct
import sys
import wave

RATE = 22050


def made(seconds):
    return [0.0] * int(seconds * RATE)


def add(out, at, sound, gain=1.0):
    first = int(at * RATE)
    for i, v in enumerate(sound):
        if first + i < len(out):
            out[first + i] += gain * v


def low(sound, hz):
    """A filter of one pole that keeps what is below `hz`."""
    k = 1 - math.exp(-2 * math.pi * hz / RATE)
    y = 0.0
    out = []
    for v in sound:
        y += k * (v - y)
        out.append(y)
    return out


def noise(rng, seconds, fall):
    return [rng.uniform(-1, 1) * math.exp(-i / RATE / fall) for i in range(int(seconds * RATE))]


def tone(hz, seconds, fall, end=None):
    """A sine that goes from `hz` to `end`."""
    out, phase, n = [], 0.0, int(seconds * RATE)
    for i in range(n):
        phase += 2 * math.pi * (hz + ((end or hz) - hz) * i / n) / RATE
        out.append(math.sin(phase) * math.exp(-i / RATE / fall))
    return out


def shot(rng):
    """The crack of a musket and the dull end of it."""
    out = made(0.6)
    add(out, 0, noise(rng, 0.05, 0.012), 0.9)
    add(out, 0.004, low(noise(rng, 0.55, 0.11), rng.uniform(500, 900)), 2.2)
    add(out, 0, tone(rng.uniform(110, 150), 0.3, 0.06, 45), 0.8)
    return out


def volley(rng):
    """24 muskets within a third of a second: the ranks never fire as one."""
    out = made(1.5)
    for _ in range(24):
        add(out, max(0, rng.gauss(0.14, 0.07)), shot(rng), rng.uniform(0.12, 0.32))
    add(out, 0.1, low(noise(rng, 1.4, 0.4), 260), 1.0)
    return out


def clash(rng):
    """Steel on steel and wood on wood."""
    out = made(0.9)
    for _ in range(7):
        at = rng.uniform(0, 0.55)
        base = rng.uniform(1500, 2900)
        for ratio, gain in ((1, 0.22), (1.51, 0.14), (2.31, 0.1)):
            add(out, at, tone(base * ratio, 0.25, 0.05), gain)
        add(out, at, noise(rng, 0.03, 0.008), 0.35)
        add(out, at + rng.uniform(0, 0.1), low(noise(rng, 0.1, 0.03), 700), 0.9)
    return out


def tap(rng, strong):
    """One stroke of a field drum: the skin and the snares."""
    out = made(0.35)
    add(out, 0, tone(185, 0.3, 0.07, 140), 0.55 * strong)
    add(out, 0, low(noise(rng, 0.25, 0.05), 5200), 0.55 * strong)
    return out


def drum(rng, strokes, seconds):
    out = made(seconds)
    for at, strong in strokes:
        add(out, at, tap(rng, strong))
    return out


def horn(notes, seconds):
    """A signal horn: a few harmonics with a soft start."""
    out = made(seconds)
    for at, hz, long in notes:
        n = int(long * RATE)
        for i in range(n):
            t = i / RATE
            body = min(1, t / 0.04) * min(1, (long - t) / 0.08)
            shake = 1 + 0.004 * math.sin(2 * math.pi * 5.5 * t)
            v = sum(math.sin(2 * math.pi * hz * h * shake * t) / h for h in (1, 2, 3, 4, 5))
            k = int(at * RATE) + i
            if k < len(out):
                out[k] += 0.25 * body * v
    return low(out, 2400)


def save(folder, name, sound, peak):
    top = max(abs(v) for v in sound)
    fade = int(0.01 * RATE)
    n = len(sound)
    data = b"".join(struct.pack("<h", int(32767 * peak * v / top * min(1, (n - i) / fade))) for i, v in enumerate(sound))
    with wave.open(str(folder / f"{name}.wav"), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(data)


def main():
    folder = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parent.parent / "art/sounds")
    folder.mkdir(parents=True, exist_ok=True)
    rng = random.Random(1648)
    save(folder, "volley", volley(rng), 0.9)
    save(folder, "clash", clash(rng), 0.6)
    # Who hears an order, answers with two strokes. The others are for the whole field.
    save(folder, "heard", drum(rng, [(0, 0.7), (0.11, 1)], 0.5), 0.55)
    save(folder, "charge", drum(rng, [(0.09 * i, 0.55 + 0.05 * i) for i in range(9)], 1.1), 0.7)
    save(folder, "broke", horn([(0, 392, 0.3), (0.32, 330, 0.3), (0.64, 247, 0.7)], 1.4), 0.6)
    save(folder, "rallied", horn([(0, 262, 0.2), (0.22, 330, 0.2), (0.44, 392, 0.6)], 1.1), 0.6)


main()
