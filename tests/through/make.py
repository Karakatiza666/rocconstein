# The art of tests/through: a bent leaf, a candle of wax, and a ball for a head, each with its own material.
# Usage: python3 -B -I tests/through/make.py FOLDER
import json, math, os, struct, sys


def grid(wide, high, place):
    """`place(u, v)` gives a point and its normal. The triangles go around the normal."""
    points = [place(i / wide, j / high) for j in range(high + 1) for i in range(wide + 1)]
    triangles = []
    for j in range(high):
        for i in range(wide):
            a = j * (wide + 1) + i
            b, c, d = a + 1, a + wide + 1, a + wide + 2
            for t in ((a, b, d), (a, d, c)):
                p, q, r = (points[k][0] for k in t)
                u, v = [q[k] - p[k] for k in range(3)], [r[k] - p[k] for k in range(3)]
                face = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
                n = points[t[0]][1]
                triangles.append(t if sum(x * y for x, y in zip(face, n)) >= 0 else (t[0], t[2], t[1]))
    return points, triangles


def leaf(u, v):
    x, y = (u - 0.5) * math.sin(math.pi * (0.04 + 0.92 * v)), 1.4 * (v - 0.5)
    return (x, y, 0.3 * x * x), (0.0, 0.0, -1.0)


def round_of(radius, half):
    def place(u, v):
        a, b = 2 * math.pi * u, math.pi * (v - 0.5)
        n = (math.cos(b) * math.cos(a), math.sin(b), math.cos(b) * math.sin(a))
        return (radius * n[0], radius * n[1] + math.copysign(half, b), radius * n[2]), n
    return place


body, views, accessors = bytearray(), [], []


def add(kind, code, shape, rows, **more):
    data = b"".join(struct.pack("<" + kind, *r) for r in rows)
    views.append({"buffer": 0, "byteOffset": len(body), "byteLength": len(data)})
    body.extend(data + bytes(-len(data) % 4))
    accessors.append({"bufferView": len(views) - 1, "componentType": code, "count": len(rows), "type": shape, **more})
    return len(accessors) - 1


shapes = [("leaf", grid(8, 12, leaf), (0.1, 0.35, 0.05)), ("wax", grid(32, 24, round_of(0.3, 0.4)), (0.8, 0.7, 0.5)), ("skin", grid(48, 32, round_of(0.55, 0)), (0.7, 0.42, 0.3))]
meshes, materials = [], []
for name, (points, triangles), colour in shapes:
    at = [p for p, _ in points]
    ends = {"min": [min(p[k] for p in at) for k in range(3)], "max": [max(p[k] for p in at) for k in range(3)]}
    drawn = {"POSITION": add("3f", 5126, "VEC3", at, **ends), "NORMAL": add("3f", 5126, "VEC3", [n for _, n in points])}
    meshes.append({"name": name, "primitives": [{"attributes": drawn, "indices": add("H", 5123, "SCALAR", [(i,) for t in triangles for i in t]), "material": len(materials)}]})
    materials.append({"name": name, "doubleSided": name == "leaf", "pbrMetallicRoughness": {"baseColorFactor": [*colour, 1], "metallicFactor": 0, "roughnessFactor": 0.6}})
scene = {
    "asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0, 1, 2]}], "nodes": [{"name": s[0], "mesh": i} for i, s in enumerate(shapes)],
    "meshes": meshes, "materials": materials, "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(body)}],
}
text = json.dumps(scene).encode()
text += b" " * (-len(text) % 4)
folder = os.path.join(sys.argv[1], "shapes")
os.makedirs(folder, exist_ok=True)
with open(os.path.join(folder, "shapes.glb"), "wb") as f:
    f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(text) + len(body)) + struct.pack("<I4s", len(text), b"JSON") + text + struct.pack("<I4s", len(body), b"BIN\0") + body)
