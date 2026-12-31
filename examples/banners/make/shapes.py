# What figures.py and buildings.py build with: turns, meshes of rings, and a writer of .glb files.
import json, math, os, struct


def add(a, b):
    return tuple(x + y for x, y in zip(a, b))


def sub(a, b):
    return tuple(x - y for x, y in zip(a, b))


def mul(a, k):
    return tuple(x * k for x in a)


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def unit(a):
    size = math.sqrt(dot(a, a))
    return mul(a, 1 / size) if size > 1e-9 else a


def mix(a, b, t):
    return tuple(x + (y - x) * t for x, y in zip(a, b))


# Turns are matrices of three columns: where the axes x, y and z go.
STILL = ((1, 0, 0), (0, 1, 0), (0, 0, 1))


def apply(m, v):
    return add(add(mul(m[0], v[0]), mul(m[1], v[1])), mul(m[2], v[2]))


def times(a, b):
    return tuple(apply(a, column) for column in b)


def back(m):
    return tuple(zip(*m))


def turn(pitch=0, yaw=0, roll=0):
    """Degrees. Roll around z first, then pitch around x, then yaw around y."""
    p, y, r = (math.radians(d) for d in (pitch, yaw, roll))
    rx = ((1, 0, 0), (0, math.cos(p), math.sin(p)), (0, -math.sin(p), math.cos(p)))
    ry = ((math.cos(y), 0, -math.sin(y)), (0, 1, 0), (math.sin(y), 0, math.cos(y)))
    rz = ((math.cos(r), math.sin(r), 0), (-math.sin(r), math.cos(r), 0), (0, 0, 1))
    return times(ry, times(rx, rz))


def along(up, front):
    """The turn that takes y to `up` and z as close to `front` as it goes."""
    y = unit(up)
    x = unit(cross(y, front))
    return (x, y, cross(x, y))


def quaternion(m):
    (a, d, g), (b, e, h), (c, f, i) = m
    trace = a + e + i
    if trace > 0:
        s = 2 * math.sqrt(trace + 1)
        q = ((h - f) / s, (c - g) / s, (d - b) / s, s / 4)
    elif a > e and a > i:
        s = 2 * math.sqrt(1 + a - e - i)
        q = (s / 4, (b + d) / s, (c + g) / s, (h - f) / s)
    elif e > i:
        s = 2 * math.sqrt(1 + e - a - i)
        q = ((b + d) / s, s / 4, (f + h) / s, (c - g) / s)
    else:
        s = 2 * math.sqrt(1 + i - a - e)
        q = ((c + g) / s, (f + h) / s, s / 4, (d - b) / s)
    return unit(q)


def linear(colour):
    """An sRGB colour as 0xRRGGBB in linear light."""
    parts = [(colour >> shift & 255) / 255 for shift in (16, 8, 0)]
    return tuple(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in parts)


class Paint:
    """A colour, and the part of it that takes the colour of the team."""

    def __init__(self, colour, team=0.0):
        self.rgbt = (*linear(colour), team)


class Mesh:
    def __init__(self):
        self.points, self.triangles = [], []

    def point(self, at, normal, paint, joints):
        """`joints`: the number of a joint, or two of them with their weights."""
        pairs = [(joints, 1.0)] if isinstance(joints, int) else list(joints)
        self.points.append((at, unit(normal), paint.rgbt, pairs))
        return len(self.points) - 1

    def face(self, corners, paint, joints):
        """A flat polygon, counter-clockwise from outside."""
        normal = cross(sub(corners[1], corners[0]), sub(corners[2], corners[0]))
        first = [self.point(c, normal, paint, joints) for c in corners]
        self.triangles += [(first[0], first[i], first[i + 1]) for i in range(1, len(first) - 1)]

    def rings(self, rings, sides, close=(False, False), start=0.0, frame=STILL):
        """A smooth surface through rings, from the first one up along y of `frame`. A ring is
        (centre, radius x, radius z, paint, joints). `close` puts a point on the first and the last ring."""
        middle = len(rings) - 1
        rows = []
        for n, (centre, rx, rz, paint, joints) in enumerate(rings):
            below, above = rings[max(n - 1, 0)], rings[min(n + 1, middle)]
            rise = dot(sub(above[0], below[0]), frame[1])
            slope = ((above[1] - below[1]) + (above[2] - below[2])) / 2
            row = []
            for s in range(sides):
                a = 2 * math.pi * (s + start) / sides
                x, z = math.sin(a), math.cos(a)
                normal = (x * rz * rise, -slope * (rx + rz) / 2, z * rx * rise) if rx * rz > 0 else (x, 0, z)
                row.append(self.point(add(centre, apply(frame, (x * rx, 0, z * rz))), apply(frame, normal), paint, joints))
            rows.append(row)
        for low, high in zip(rows, rows[1:]):
            for s in range(sides):
                t = (s + 1) % sides
                self.triangles += [(low[s], low[t], high[t]), (low[s], high[t], high[s])]
        for is_closed, row, ring, sign in ((close[0], rows[0], rings[0], -1), (close[1], rows[-1], rings[-1], 1)):
            if is_closed:
                rise = is_closed if not isinstance(is_closed, bool) else 0.0
                tip = self.point(add(ring[0], mul(frame[1], sign * rise)), mul(frame[1], sign), ring[3], ring[4])
                for s in range(sides):
                    a, b = row[s], row[(s + 1) % sides]
                    self.triangles.append((a, b, tip) if sign > 0 else (b, a, tip))

    def box(self, low, high, paint, joints, frame=STILL, at=(0, 0, 0), skip=()):
        """A box from `low` to `high`. `skip` has the sides to leave out, such as "-y"."""
        for axis in range(3):
            a, b = (axis + 1) % 3, (axis + 2) % 3
            for sign in (-1, 1):
                if ("-" if sign < 0 else "+") + "xyz"[axis] in skip:
                    continue
                corners = []
                for s, t in ((0, 0), (1, 0), (1, 1), (0, 1)):
                    c = [0, 0, 0]
                    c[axis] = high[axis] if sign > 0 else low[axis]
                    c[a] = high[a] if s else low[a]
                    c[b] = high[b] if t else low[b]
                    corners.append(add(at, apply(frame, c)))
                self.face(corners if sign > 0 else corners[::-1], paint, joints)


class Data:
    """The numbers of a file, with the records that describe them."""

    def __init__(self):
        self.body, self.views, self.accessors = bytearray(), [], []

    def add(self, form, code, kind, rows, **more):
        data = b"".join(struct.pack("<" + form, *row) for row in rows)
        self.views.append({"buffer": 0, "byteOffset": len(self.body), "byteLength": len(data)})
        self.accessors.append({"bufferView": len(self.views) - 1, "componentType": code, "count": len(rows), "type": kind, **more})
        self.body += data + b"\0" * (-len(data) % 4)
        return len(self.accessors) - 1


def colours(accessor, mesh, has_team):
    """The colours, and with `has_team` how much of the colour of the team each vertex takes. Without it that is all."""
    base = accessor("4H", 5123, "VEC4", [[round(c * 65535) for c in p[2][:3]] + [65535] for p in mesh.points], normalized=True)
    return {"COLOR_0": base, **({"_TEAM": accessor("f", 5126, "SCALAR", [(p[2][3],) for p in mesh.points])} if has_team else {})}


def save(path, joints, meshes, clips):
    """`joints`: (name, parent or None, place at rest). `meshes`: (name, Mesh, error of the level). `clips`: (name, times,
    {joint: [(turn, place)]}), relative to the parent."""
    data = Data()
    accessor = data.add

    places = [at for _, _, at in joints]
    nodes = []
    for number, (name, parent, at) in enumerate(joints):
        below = [i for i, j in enumerate(joints) if j[1] == number]
        nodes.append({"name": name, "translation": at if parent is None else sub(at, places[parent]), **({"children": below} if below else {})})
    drawn = []
    for name, mesh, error in meshes:
        four = [(pairs + [(0, 0.0)] * 4)[:4] for _, _, _, pairs in mesh.points]
        points = [p[0] for p in mesh.points]
        attributes = {
            "POSITION": accessor("3f", 5126, "VEC3", points, min=[min(p[i] for p in points) for i in range(3)], max=[max(p[i] for p in points) for i in range(3)]),
            "NORMAL": accessor("3f", 5126, "VEC3", [p[1] for p in mesh.points]),
            **colours(accessor, mesh, True),
            "JOINTS_0": accessor("4B", 5121, "VEC4", [[j for j, _ in f] for f in four]),
            "WEIGHTS_0": accessor("4f", 5126, "VEC4", [[w for _, w in f] for f in four]),
        }
        indices = accessor("H", 5123, "SCALAR", [(i,) for t in mesh.triangles for i in t])
        drawn.append({"name": name, "primitives": [{"attributes": attributes, "indices": indices, "material": 0}]})
        nodes.append({"name": name, "mesh": len(drawn) - 1, "skin": 0, **({"extras": {"error": error}} if error else {})})
    binds = accessor("16f", 5126, "MAT4", [(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -x, -y, -z, 1) for x, y, z in places])
    animations = []
    for name, times, tracks in clips:
        seconds = accessor("f", 5126, "SCALAR", [(t,) for t in times], min=[times[0]], max=[times[-1]])
        samplers, channels = [], []
        for joint, rows in tracks.items():
            turns = []
            for m, _ in rows:
                q = quaternion(m)
                turns.append(mul(q, -1) if turns and dot(q, turns[-1]) < 0 else q)
            moves = [at for _, at in rows]
            for form, kind, path_, values in (("4f", "VEC4", "rotation", turns), ("3f", "VEC3", "translation", moves)):
                if path_ == "translation" and all(math.dist(m, nodes[joint]["translation"]) < 1e-6 for m in moves):
                    continue
                samplers.append({"input": seconds, "output": accessor(form, 5126, kind, values)})
                channels.append({"sampler": len(samplers) - 1, "target": {"node": joint, "path": path_}})
        animations.append({"name": name, "samplers": samplers, "channels": channels})
    roots = [i for i, j in enumerate(joints) if j[1] is None]
    write(path, {
        "asset": {"version": "2.0", "generator": "examples/banners/make/figures.py"},
        "scene": 0,
        "scenes": [{"nodes": roots + list(range(len(joints), len(nodes)))}],
        "nodes": nodes,
        "skins": [{"joints": list(range(len(joints))), "inverseBindMatrices": binds}],
        "materials": [{"name": "cloth", "pbrMetallicRoughness": {"metallicFactor": 0, "roughnessFactor": 0.85}}],
        "meshes": drawn,
        "animations": animations,
    }, data)


def save_kit(path, meshes):
    """`meshes`: (name, Mesh). Each one is a model of its own, with no joints."""
    data, drawn, nodes = Data(), [], []
    accessor = data.add

    for name, mesh in meshes:
        points = [p[0] for p in mesh.points]
        attributes = {
            "POSITION": accessor("3f", 5126, "VEC3", points, min=[min(p[i] for p in points) for i in range(3)], max=[max(p[i] for p in points) for i in range(3)]),
            "NORMAL": accessor("3f", 5126, "VEC3", [p[1] for p in mesh.points]),
            **colours(accessor, mesh, any(p[2][3] for p in mesh.points)),
        }
        drawn.append({"name": name, "primitives": [{"attributes": attributes, "indices": accessor("H", 5123, "SCALAR", [(i,) for t in mesh.triangles for i in t]), "material": 0}]})
        nodes.append({"name": name, "mesh": len(drawn) - 1})
    write(path, {
        "asset": {"version": "2.0", "generator": "examples/banners/make/buildings.py"},
        "scene": 0,
        "scenes": [{"nodes": list(range(len(nodes)))}],
        "nodes": nodes,
        "materials": [{"name": "house", "pbrMetallicRoughness": {"metallicFactor": 0, "roughnessFactor": 0.9}}],
        "meshes": drawn,
    }, data)


def write(path, scene, data):
    body = bytes(data.body)
    text = json.dumps({**scene, "accessors": data.accessors, "bufferViews": data.views, "buffers": [{"byteLength": len(body)}]}).encode()
    text += b" " * (-len(text) % 4)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(text) + len(body)) + struct.pack("<I4s", len(text), b"JSON") + text + struct.pack("<I4s", len(body), b"BIN\0") + body)
