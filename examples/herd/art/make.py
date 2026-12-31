"""Makes yes.wav, the short bleat that answers an order. The output is in git.

Usage: python3 -I examples/herd/art/make.py
"""
import math
import os
import struct

RATE = 22050
SECONDS = 0.22


def sample(i):
    t = i / RATE
    fade = min(1, t / 0.01) * (1 - t / SECONDS) ** 1.5
    shake = 1 + 0.06 * math.sin(2 * math.pi * 28 * t)
    wave = sum(math.sin(2 * math.pi * 330 * shake * k * t) / k for k in range(1, 7))
    return int(32767 * 0.25 * fade * wave)


data = b"".join(struct.pack("<h", sample(i)) for i in range(int(RATE * SECONDS)))
head = b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, RATE, RATE * 2, 2, 16)
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "yes.wav"), "wb") as out:
    out.write(head + b"data" + struct.pack("<I", len(data)) + data)
