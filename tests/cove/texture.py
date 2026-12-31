"""texture.py IN.glb OUT.glb SIDE SEED: the first colour map of a material becomes noise of SIDE x SIDE texels
around one colour. Used by dev.mjs."""
import json
import random
import struct
import sys
import zlib

source, target, side, seed = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
data = open(source, "rb").read()
size = struct.unpack("<I", data[12:16])[0]
doc = json.loads(data[20 : 20 + size])
body = bytearray(data[28 + size :])

random.seed(seed)
base = [random.randrange(256) for _ in range(3)]
texel = lambda c: max(0, min(255, base[c] + random.randrange(-20, 21)))
rows = b"".join(b"\0" + bytes(texel(c) for _ in range(side) for c in range(3)) for _ in range(side))
part = lambda name, b: struct.pack(">I", len(b)) + name + b + struct.pack(">I", zlib.crc32(name + b))
png = b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows, 6)) + part(b"IEND", b"")

maps = (m.get("pbrMetallicRoughness", {}).get("baseColorTexture") for m in doc["materials"])
image = doc["images"][doc["textures"][next(m for m in maps if m)["index"]]["source"]]
body += bytes(-len(body) % 4)
doc["bufferViews"].append({"buffer": 0, "byteOffset": len(body), "byteLength": len(png)})
image.pop("uri", None)
image.update(bufferView=len(doc["bufferViews"]) - 1, mimeType="image/png")
body += png + bytes(-len(png) % 4)
doc["buffers"][0]["byteLength"] = len(body)
text = json.dumps(doc, separators=(",", ":")).encode()
text += b" " * (-len(text) % 4)
with open(target, "wb") as out:
    out.write(struct.pack("<III", 0x46546C67, 2, 28 + len(text) + len(body)))
    out.write(struct.pack("<II", len(text), 0x4E4F534A) + text + struct.pack("<II", len(body), 0x004E4942) + body)
