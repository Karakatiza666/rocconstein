"""ppm2png.py IN OUT: a PPM picture of the DVUI spec host as an 8-bit RGBA PNG."""
import sys, zlib, struct
b = open(sys.argv[1], "rb").read()
parts = b.split(None, 4)
assert parts[0] == b"P6"
w, h = int(parts[1]), int(parts[2])
px = b[len(b) - 3 * w * h:]
# RGBA, as pngdiff.py of roc-boink reads it.
rgba = bytearray(b"\xff" * (4 * w * h))
for i in range(3):
    rgba[i::4] = px[i::3]
rows = b"".join(b"\0" + bytes(rgba[4 * w * y : 4 * w * (y + 1)]) for y in range(h))
chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
open(sys.argv[2], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))
