# Makes art/bars: two models with a skeleton and a clip that holds one pose. Each is a bar 2 m high
# whose upper half is on a joint at half its height. `left` has 2 joints and turns the upper half to
# -x. `right` has 3 joints and turns it to +x.
# Usage: python3 -I tests/poses/make.py
import json, os, struct

art = os.path.join(os.path.dirname(os.path.abspath(__file__)), "art/bars")
HALF = 0.25


def box(low, high, joint, first):
    points, indices = [], []
    for axis in range(3):
        a, b = (axis + 1) % 3, (axis + 2) % 3
        for side in (-1, 1):
            at = first + len(points)
            for s, t in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                unit = [0, 0, 0]
                unit[axis], unit[a], unit[b] = side, s, t
                normal = [0, 0, 0]
                normal[axis] = side
                point = (unit[0] * HALF, high if unit[1] > 0 else low, unit[2] * HALF)
                points.append((point, normal, (joint, 0, 0, 0), (1, 0, 0, 0)))
            order = (0, 1, 2, 0, 2, 3) if side > 0 else (0, 2, 1, 0, 3, 2)
            indices += [at + i for i in order]
    return points, indices


def bar(name, joints, turn, colour):
    body, views, accessors = b"", [], []

    def accessor(form, code, kind, rows, **more):
        nonlocal body
        data = b"".join(struct.pack("<" + form, *row) for row in rows)
        views.append({"buffer": 0, "byteOffset": len(body), "byteLength": len(data)})
        accessors.append({"bufferView": len(views) - 1, "componentType": code, "count": len(rows), "type": kind, **more})
        body += data + b"\0" * (-len(data) % 4)
        return len(accessors) - 1

    # The joint of the upper half is the last one. A third joint is between the two, at the root.
    low, first = box(0, 1, 0, 0)
    high, second = box(1, 2, joints - 1, len(low))
    points = low + high
    attributes = {
        "POSITION": accessor("3f", 5126, "VEC3", [p[0] for p in points], min=[-HALF, 0, -HALF], max=[HALF, 2, HALF]),
        "NORMAL": accessor("3f", 5126, "VEC3", [p[1] for p in points]),
        "JOINTS_0": accessor("4B", 5121, "VEC4", [p[2] for p in points]),
        "WEIGHTS_0": accessor("4f", 5126, "VEC4", [p[3] for p in points]),
    }
    indices = accessor("H", 5123, "SCALAR", [(i,) for i in first + second])
    # The inverse of a joint at (0, y, 0), in columns.
    inverse = lambda y: (1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, -y, 0, 1)
    binds = accessor("16f", 5126, "MAT4", [inverse(1 if j == joints - 1 else 0) for j in range(joints)])
    times = accessor("f", 5126, "SCALAR", [(0,), (1,)], min=[0], max=[1])
    turns = accessor("4f", 5126, "VEC4", [(0, 0, turn, 0.5**0.5)] * 2)
    nodes = [{"name": f"joint{j}", "translation": [0, 1 if j == joints - 1 else 0, 0], **({"children": [j + 1]} if j + 1 < joints else {})} for j in range(joints)]
    nodes.append({"name": name, "mesh": 0, "skin": 0})
    text = json.dumps({
        "asset": {"version": "2.0"},
        "scene": 0,
        "scenes": [{"nodes": [0, joints]}],
        "nodes": nodes,
        "skins": [{"joints": list(range(joints)), "inverseBindMatrices": binds}],
        "materials": [{"name": name, "pbrMetallicRoughness": {"baseColorFactor": [*colour, 1], "metallicFactor": 0, "roughnessFactor": 1}}],
        "meshes": [{"name": name, "primitives": [{"attributes": attributes, "indices": indices, "material": 0}]}],
        "animations": [{"name": name + "_pose", "samplers": [{"input": times, "output": turns}], "channels": [{"sampler": 0, "target": {"node": joints - 1, "path": "rotation"}}]}],
        "accessors": accessors,
        "bufferViews": views,
        "buffers": [{"byteLength": len(body)}],
    }).encode()
    text += b" " * (-len(text) % 4)
    os.makedirs(art, exist_ok=True)
    with open(os.path.join(art, name + ".glb"), "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(text) + len(body)) + struct.pack("<I4s", len(text), b"JSON") + text + struct.pack("<I4s", len(body), b"BIN\0") + body)


bar("left", 2, 0.5**0.5, (0.8, 0.02, 0.02))
bar("right", 3, -(0.5**0.5), (0.02, 0.02, 0.8))
