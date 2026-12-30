# large.py FILE: a PNG of 8192 x 8192 pixels and about 95 MB, which takes a while to decode.
import random, struct, sys, zlib

side = 8192
row = random.Random(1).randbytes(3 * side)


def chunk(name, data):
    return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))


z = zlib.compressobj(1)
rows = b"".join(z.compress(b"\0" + row[y % 999 :] + row[: y % 999]) for y in range(side)) + z.flush()
with open(sys.argv[1], "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 2, 0, 0, 0)) + chunk(b"IDAT", rows) + chunk(b"IEND", b""))
