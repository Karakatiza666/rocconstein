# Makes the stones, the wood, the lamp, the coin and the sounds of the example: art/props/kit.glb
# and art/sounds. All of it is computed here, so it has the licence of this repository.
# Usage: python3 -I make/props.py
import json, math, os, random, struct, zlib

SIDE = 256
art = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../art"))


# ------------------------------------------------------------ textures from heights

def noise(cells, seed):
    """Smooth values from 0 to 1 that repeat at the edges of the texture."""
    r = random.Random(seed)
    grid = [[r.random() for _ in range(cells)] for _ in range(cells)]
    ease = lambda t: t * t * (3 - 2 * t)

    def at(u, v):
        x, y = u * cells, v * cells
        i, j = int(x), int(y)
        s, t = ease(x - i), ease(y - j)
        a, b = grid[j % cells], grid[(j + 1) % cells]
        top = a[i % cells] * (1 - s) + a[(i + 1) % cells] * s
        low = b[i % cells] * (1 - s) + b[(i + 1) % cells] * s
        return top * (1 - t) + low * t

    return at


def ramp(x, low, high):
    return min(1, max(0, (x - low) / (high - low)))


def bricks(rows, columns, gap, shift, seed):
    """Height, and a number for each brick. `gap` is a part of the texture."""
    r = random.Random(seed)
    tones = [[r.random() for _ in range(columns)] for _ in range(rows)]
    rough = noise(24, seed + 1)

    def at(u, v):
        row = int(v * rows)
        x = u * columns + (shift if row % 2 else 0)
        column = int(x) % columns
        edge = min((x % 1) / columns, (1 - x % 1) / columns, (v * rows % 1) / rows, (1 - v * rows % 1) / rows)
        tone = tones[row][column]
        return ramp(edge, gap * 0.4, gap * 1.6) * (0.75 + 0.1 * tone) + 0.15 * rough(u, v), tone

    return at


def planks(count, seed, frame):
    """Boards along v, with a frame of the width `frame` around them."""
    r = random.Random(seed)
    tones = [r.random() for _ in range(count + 1)]
    grain, wide = noise(32, seed + 1), noise(8, seed + 2)

    def at(u, v):
        edge = min(u, 1 - u, v, 1 - v)
        if edge < frame:
            side = u if min(v, 1 - v) == edge else v
            line = grain((side * 0.2) % 1, edge * 6 % 1)
            return 0.8 * ramp(edge, 0, 0.012) * ramp(frame - edge, 0, 0.012) + 0.08 * line + 0.12, 0.35 + 0.3 * line
        x = (u - frame) / (1 - 2 * frame) * count
        line = grain(u * 3 % 1, v * 0.25 % 1)
        gap = min(x % 1, 1 - x % 1) / count
        return 0.4 * ramp(gap, 0.002, 0.012) + 0.1 * line + 0.05 * wide(u, v), 0.6 * tones[int(x)] + 0.4 * line

    return at


def blurred(field, reach):
    """The mean of the square around each value, over the edges."""
    n = SIDE
    for _ in range(2):
        out = []
        for row in field:
            total = sum(row[k % n] for k in range(-reach, reach + 1))
            line = []
            for i in range(n):
                line.append(total / (2 * reach + 1))
                total += row[(i + reach + 1) % n] - row[(i - reach) % n]
            out.append(line)
        field = [list(column) for column in zip(*out)]
    return field


def textures(surface, dark, light, relief, rough):
    """Base colour, normal map, and the map of occlusion, roughness and metal."""
    n = SIDE
    cells = [[surface((i + 0.5) / n, (j + 0.5) / n) for i in range(n)] for j in range(n)]
    height = [[c[0] for c in row] for row in cells]
    near, far = blurred(height, 3), blurred(height, 12)
    base, normal, orm = [], [], []
    for j in range(n):
        for i in range(n):
            h, tone = cells[j][i]
            low = min(1, max(0, 1 - 1.1 * max(0, near[j][i] - h) - 1.3 * max(0, far[j][i] - h)))
            base.append(tuple(int(a + (b - a) * tone * (0.6 + 0.4 * h)) & ~3 for a, b in zip(dark, light)))
            dx = (height[j][(i + 1) % n] - height[j][i - 1]) * relief
            dy = (height[(j + 1) % n][i] - height[j - 1][i]) * relief
            size = math.sqrt(dx * dx + dy * dy + 1)
            # The green channel points up in the texture, against v.
            normal.append(tuple(round((c / size * 0.5 + 0.5) * 255) & ~1 for c in (-dx, dy, 1)))
            orm.append((round(low * 255) & ~3, round((rough + 0.2 * (1 - h)) * 255) & ~7, 0))
    return [png(p) for p in (base, normal, orm)]


def png(pixels):
    n, body, above = SIDE, b"", bytes(3 * SIDE)
    for j in range(n):
        row = bytes(c for p in pixels[j * n : j * n + n] for c in p)
        left = bytes(3) + row[:-3]
        options = [bytes([1]) + bytes((a - b) & 255 for a, b in zip(row, left)), bytes([2]) + bytes((a - b) & 255 for a, b in zip(row, above))]
        body += min(options, key=lambda o: sum(min(c, 256 - c) for c in o[1:]))
        above = row
    chunk = lambda name, data: struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(body, 9)) + chunk(b"IEND", b"")


# ------------------------------------------------------------ meshes

class Mesh:
    """Triangles by material. A corner is a position, a normal, u, v and a grey of the vertex."""

    def __init__(self):
        self.parts = {}

    def face(self, material, corners):
        part = self.parts.setdefault(material, ([], []))
        first = len(part[0])
        part[0].extend(corners)
        for k in range(1, len(corners) - 1):
            part[1].extend((first, first + k, first + k + 1))

    def box(self, half, at=(0, 0, 0), material="stone", top=None, bevel=0.04, per=2.0, low=1.0, only=None):
        """A box with bevelled edges. A texture covers `per` metres. `low`: the grey at the foot.

        `only`: the faces to make, each as (axis, side). It needs `bevel=0`."""
        def corner(axis, side, a, b):
            p = [0, 0, 0]
            p[axis], p[(axis + 1) % 3], p[(axis + 2) % 3] = side * half[axis], a, b
            return p

        def uv(axis, p):
            u, v = {0: (p[2], -p[1]), 1: (p[0], p[2]), 2: (p[0], -p[1])}[axis]
            hu, hv = {0: (half[2], half[1]), 1: (half[0], half[2]), 2: (half[0], half[1])}[axis]
            return (u + hu) / (per or 2 * hu), (v + hv) / (per or 2 * hv)

        def put(axis, side, p):
            n = [0, 0, 0]
            n[axis] = side
            grey = low if p[1] < 0 else 1
            return (tuple(c + o for c, o in zip(p, at)), tuple(n), uv(axis, p), grey)

        faces = {}
        for axis in range(3):
            ha, hb = half[(axis + 1) % 3] - bevel, half[(axis + 2) % 3] - bevel
            for side in (-1, 1):
                if only and (axis, side) not in only:
                    continue
                ring = [(-ha, -hb), (ha, -hb), (ha, hb), (-ha, hb)][:: side]
                corners = [put(axis, side, corner(axis, side, a, b)) for a, b in ring]
                faces[axis, side] = corners
                self.face(top if top and axis == 1 and side > 0 else material, corners)
        # The bevels: between two faces a strip, between three a triangle.
        if not bevel:
            return self
        sign = lambda x: 1 if x > 0 else -1
        find = lambda key, want: next(c for c in faces[key] if all(sign(c[0][k] - at[k]) == want[k] for k in range(3)))
        for a in range(3):
            b, c = (a + 1) % 3, (a + 2) % 3
            for sa in (-1, 1):
                for sb in (-1, 1):
                    want = lambda sc: [{a: sa, b: sb, c: sc}[k] for k in range(3)]
                    strip = [find((a, sa), want(-1)), find((b, sb), want(-1)), find((b, sb), want(1)), find((a, sa), want(1))]
                    self.face(material, strip if sa * sb > 0 else strip[::-1])
        for sx in (-1, 1):
            for sy in (-1, 1):
                for sz in (-1, 1):
                    three = [find((0, sx), (sx, sy, sz)), find((1, sy), (sx, sy, sz)), find((2, sz), (sx, sy, sz))]
                    self.face(material, three if sx * sy * sz > 0 else three[::-1])
        return self

    def drum(self, radius, half, at=(0, 0, 0), material="metal", sides=20, axis=1, bevel=0.0):
        """A cylinder along `axis`."""
        def turn(p):
            return tuple(c + o for c, o in zip(p if axis == 1 else (p[0], p[2], p[1]), at))
        flip = 1 if axis == 1 else -1
        ring = [(math.cos(2 * math.pi * k / sides), math.sin(2 * math.pi * k / sides)) for k in range(sides)]
        plain = lambda p, n, uv: (turn(p), tuple(c - o for c, o in zip(turn(n), at)), uv, 1)
        rounds = [(radius - bevel, half, 0.7), (radius, half - bevel, 0), (radius, bevel - half, 0), (radius - bevel, -half, -0.7)] if bevel else [(radius, half, 0), (radius, -half, 0)]
        for k in range(sides):
            c, s = ring[k], ring[(k + 1) % sides]
            for (r0, y0, n0), (r1, y1, n1) in zip(rounds, rounds[1:]):
                side = lambda q, r, y, n, u: plain((q[0] * r, y, q[1] * r), (q[0] * math.sqrt(1 - n * n), n, q[1] * math.sqrt(1 - n * n)), (u * 4 / sides, 0.5 - y))
                quad = [side(c, r0, y0, n0, k), side(s, r0, y0, n0, k + 1), side(s, r1, y1, n1, k + 1), side(c, r1, y1, n1, k)]
                self.face(material, quad[::flip])
        for sy in (-1, 1):
            cap = [plain((x * rounds[0][0], sy * half, z * rounds[0][0]), (0, sy, 0), (x / 2 + 0.5, z / 2 + 0.5)) for x, z in ring]
            self.face(material, cap[:: -sy * flip])
        return self


def kit(models, materials, pictures):
    body, views, accessors, meshes, nodes = b"", [], [], [], []

    def view(data):
        nonlocal body
        body += b"\0" * (-len(body) % 4)
        views.append({"buffer": 0, "byteOffset": len(body), "byteLength": len(data)})
        body += data
        return len(views) - 1

    def accessor(form, kind, rows, **more):
        accessors.append({"bufferView": view(struct.pack("<%d%s" % (sum(map(len, rows)), form), *(c for r in rows for c in r))), "componentType": {"f": 5126, "H": 5123}[form], "count": len(rows), "type": kind, **more})
        return len(accessors) - 1

    names = list(materials)
    for name, mesh in models.items():
        prims = []
        for material, (corners, order) in mesh.parts.items():
            at = [c[0] for c in corners]
            attributes = {
                "POSITION": accessor("f", "VEC3", at, min=[min(p[k] for p in at) for k in range(3)], max=[max(p[k] for p in at) for k in range(3)]),
                "NORMAL": accessor("f", "VEC3", [c[1] for c in corners]),
                "TEXCOORD_0": accessor("f", "VEC2", [c[2] for c in corners]),
                "COLOR_0": accessor("f", "VEC3", [(c[3],) * 3 for c in corners]),
            }
            prims.append({"attributes": attributes, "indices": accessor("H", "SCALAR", [(i,) for i in order]), "material": names.index(material)})
        meshes.append({"name": name, "primitives": prims})
        nodes.append({"name": name, "mesh": len(meshes) - 1})
    images = [{"bufferView": view(p), "mimeType": "image/png"} for p in pictures]
    scene = {
        "asset": {"version": "2.0"},
        "scene": 0,
        "scenes": [{"nodes": list(range(len(nodes)))}],
        "nodes": nodes,
        "meshes": meshes,
        "materials": [{"name": n, **m} for n, m in materials.items()],
        "textures": [{"source": i} for i in range(len(images))],
        "images": images,
        "accessors": accessors,
        "bufferViews": views,
        "buffers": [{"byteLength": len(body)}],
    }
    text = json.dumps(scene, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    body += b"\0" * (-len(body) % 4)
    return struct.pack("<4sII", b"glTF", 2, 28 + len(text) + len(body)) + struct.pack("<I4s", len(text), b"JSON") + text + struct.pack("<I4s", len(body), b"BIN\0") + body


SURFACES = {
    # surface, dark, light, relief, roughness
    "stone": (bricks(4, 2, 0.022, 0.5, 3), (96, 88, 78), (176, 164, 146), 5, 0.75),
    "flags": (bricks(3, 3, 0.018, 0.35, 11), (104, 104, 98), (152, 150, 140), 5, 0.7),
    "crate": (planks(4, 5, 0.12), (112, 68, 32), (190, 130, 72), 6, 0.6),
    "deck": (planks(5, 9, 0.0), (86, 62, 42), (150, 114, 78), 6, 0.7),
}


def material(first):
    return {
        "pbrMetallicRoughness": {"baseColorTexture": {"index": first}, "metallicRoughnessTexture": {"index": first + 2}, "metallicFactor": 0, "roughnessFactor": 1},
        "normalTexture": {"index": first + 1},
        "occlusionTexture": {"index": first + 2},
    }


def glass():
    """The light of a pane: brightest at the flame, low in the middle, and none at the lead lines."""
    pixels = []
    for j in range(SIDE):
        for i in range(SIDE):
            u, v = (i + 0.5) / SIDE, (j + 0.5) / SIDE
            lead = min(abs(u - 0.5), abs(v - 0.5)) < 0.02
            light = 0.35 + 0.65 * math.exp(-9 * ((u - 0.5) ** 2 + (v - 0.6) ** 2))
            pixels.append((0, 0, 0) if lead else (int(255 * light), int(255 * light**1.4), int(255 * light**2.2)))
    return pixels


def lamp():
    m = Mesh().box((0.17, 0.2, 0.17), material="glow", bevel=0.02, per=0)
    for x in (-0.18, 0.18):
        for z in (-0.18, 0.18):
            m.box((0.025, 0.22, 0.025), (x, 0, z), "iron", bevel=0.006)
    m.box((0.24, 0.03, 0.24), (0, -0.23, 0), "iron", bevel=0.01)
    return m.box((0.24, 0.03, 0.24), (0, 0.23, 0), "iron", bevel=0.01).box((0.14, 0.05, 0.14), (0, 0.3, 0), "iron", bevel=0.02)


def models():
    return {
        # Floors and walls stand side by side, where each bevel would show as a dark line.
        # A floor is a top only, and `rim` is a side of the yard. A side face between two floors
        # shows as a dotted line at their edge on a software rasterizer (SwiftShader).
        "floor": Mesh().box((2, 0.25, 2), top="flags", bevel=0, per=2, only=[(1, 1)]),
        "rim": Mesh().box((2, 0.25, 0), bevel=0, per=2, only=[(2, 1)]),
        "wall": Mesh().box((2, 1.25, 0.3), bevel=0, low=0.55).box((2, 0.1, 0.4), (0, 1.35, 0), bevel=0.05),
        "pillar": Mesh().box((0.35, 1.5, 0.35), low=0.6, per=1.4).box((0.5, 0.15, 0.5), (0, -1.35, 0), low=0.7, per=1.4).box((0.48, 0.12, 0.48), (0, 1.42, 0), per=1.4),
        "step": Mesh().box((2, 0.15, 0.5), top="flags", bevel=0.03, low=0.75),
        "crate": Mesh().box((0.5, 0.5, 0.5), material="crate", bevel=0.03, per=0),
        "raft": Mesh().box((1.5, 0.15, 1.5), material="deck", bevel=0.03, per=1.5).box((1.56, 0.06, 0.12), (0, 0.0, 1.5), "iron", bevel=0.02).box((1.56, 0.06, 0.12), (0, 0.0, -1.5), "iron", bevel=0.02),
        "lamp": lamp(),
        "coin": Mesh().drum(0.3, 0.05, material="gold", axis=2, sides=24, bevel=0.02).drum(0.18, 0.06, material="gold", axis=2, sides=24, bevel=0.01),
    }


# ------------------------------------------------------------ sounds

RATE = 16000


def wav(name, seconds, at):
    body = b"".join(struct.pack("<h", int(max(-1, min(1, at(i / RATE))) * 32767)) for i in range(int(seconds * RATE)))
    head = b"RIFF" + struct.pack("<I", 36 + len(body)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, RATE, 2 * RATE, 2, 16)
    open(os.path.join(art, "sounds", name + ".wav"), "wb").write(head + b"data" + struct.pack("<I", len(body)) + body)


def hiss(seed, cut):
    """Noise without what is higher than `cut`, a part of the rate from 0 to 1."""
    r, state = random.Random(seed), [0.0, 0.0]

    def at(_):
        state[0] += cut * (r.uniform(-1, 1) - state[0])
        state[1] += cut * (state[0] - state[1])
        return state[1]

    return at


def sounds():
    sine = lambda hz, t: math.sin(2 * math.pi * hz * t)
    dirt, grit = hiss(1, 0.25), hiss(2, 0.7)
    wav("step", 0.14, lambda t: min(1, t * 500) * (1.6 * dirt(t) * math.exp(-t * 45) + 0.25 * grit(t) * math.exp(-t * 90) + 0.35 * sine(85, t) * math.exp(-t * 40)))
    air = hiss(3, 0.5)
    wav("swing", 0.3, lambda t: 1.2 * air(t) * math.sin(math.pi * t / 0.3) ** 3)
    knock = hiss(4, 0.4)
    wav("knock", 0.22, lambda t: 1.2 * knock(t) * math.exp(-t * 60) + (0.5 * sine(190, t) + 0.3 * sine(417, t)) * math.exp(-t * 28))
    wav("coin", 0.45, lambda t: (0.25 * sine(1319 if t > 0.07 else 988, t) + 0.1 * sine(2637, t)) * math.exp(-max(0, t - 0.07) * 9))
    link = hiss(5, 0.9)
    wav("snap", 0.35, lambda t: 0.8 * link(t) * math.exp(-t * 70) + (0.25 * sine(1730, t) + 0.2 * sine(2411, t)) * math.exp(-t * 16))
    # Four seconds of waves. The last one fades into what comes before the start.
    sea = hiss(6, 0.12)
    line = [sea(0) for _ in range(5 * RATE)]
    wave = lambda t: (1.1 + 0.8 * sine(0.25, t)) * line[int(t * RATE)]
    wav("waves", 4, lambda t: wave(t + 1) if t < 3 else wave(t + 1) * (4 - t) + wave(t - 3) * (t - 3))


if __name__ == "__main__":
    pictures, materials = [], {}
    for name, surface in SURFACES.items():
        materials[name] = material(len(pictures))
        pictures += textures(*surface)
    materials["iron"] = {"pbrMetallicRoughness": {"baseColorFactor": [0.08, 0.08, 0.09, 1], "metallicFactor": 0.7, "roughnessFactor": 0.5}}
    materials["gold"] = {"pbrMetallicRoughness": {"baseColorFactor": [1, 0.62, 0.1, 1], "metallicFactor": 0.8, "roughnessFactor": 0.3}}
    materials["glow"] = {"pbrMetallicRoughness": {"baseColorFactor": [0.9, 0.6, 0.3, 1], "metallicFactor": 0, "roughnessFactor": 1}, "emissiveFactor": [1, 0.55, 0.18], "emissiveTexture": {"index": len(pictures)}, "extensions": {"KHR_materials_emissive_strength": {"emissiveStrength": 4}}}
    pictures.append(png(glass()))
    data = kit(models(), materials, pictures)
    open(os.path.join(art, "props/kit.glb"), "wb").write(data)
    sounds()
