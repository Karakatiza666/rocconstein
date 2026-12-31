# Makes the animals and the things of the land: art/beasts/beasts.glb has a sheep, a dog and a wolf, which share 11 joints
# and their clips, and art/things/things.glb has a rock and two trees. Each animal has three levels of detail. All shapes
# are our own, made with the tools of examples/banners/make/shapes.py.
#
# An animal looks along +z. The part of a colour that takes the colour of the flock is 1 - alpha of the vertex: the
# mark on the back of a sheep and a part of its wool.
# Usage: python3 -B -I make/beasts.py [folder]. Without a folder it is the `art` of this example.
import math, os, random, sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "../../banners/make"))
from shapes import STILL, Mesh, Paint, add, apply, save, save_kit, sub, times, turn

ART = sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, "../art")
LIMITS = (330, 130, 30)
# How far a level is from the finest one, in metres.
ERRORS = (0, 0.03, 0.07)
RATE = 20

WOOL = Paint(0xE9E2D0, 0.25)
WOOL_LOW = Paint(0xC4B9A0, 0.2)
MARK = Paint(0xF4F0E8, 1.0)
FACE = Paint(0x3A322C)
HOOF = Paint(0x2E2723)
GREY = Paint(0x6E6A66)
GREY_LOW = Paint(0x9A948C)
BLACK = Paint(0x26242A)
WHITE = Paint(0xF0ECE4)

BODY, HEAD, TAIL, FORE_L, KNEE_L, FORE_R, KNEE_R, HIND_L, HOCK_L, HIND_R, HOCK_R = range(11)
JOINTS = [
    ("body", None, (0, 0.58, 0)),
    ("head", BODY, (0, 0.72, 0.42)),
    ("tail", BODY, (0, 0.68, -0.52)),
    ("fore_l", BODY, (0.13, 0.46, 0.32)),
    ("knee_l", FORE_L, (0.13, 0.24, 0.32)),
    ("fore_r", BODY, (-0.13, 0.46, 0.32)),
    ("knee_r", FORE_R, (-0.13, 0.24, 0.32)),
    ("hind_l", BODY, (0.13, 0.46, -0.34)),
    ("hock_l", HIND_L, (0.13, 0.24, -0.34)),
    ("hind_r", BODY, (-0.13, 0.46, -0.34)),
    ("hock_r", HIND_R, (-0.13, 0.24, -0.34)),
]
AT = [at for _, _, at in JOINTS]
# Rings along the animal: y of the frame goes to +z.
AHEAD = turn(pitch=90)


def tube(mesh, rows, sides, close, joint_of=BODY):
    """Rings along +z. A row is (y, z, half width, half height, paint, joint)."""
    mesh.rings([((0, y, z), rx, rz, paint, joint) for y, z, rx, rz, paint, joint in rows], sides, close, 0.5, AHEAD)


def legs(mesh, level, paint, foot, thick):
    if level == 2:
        return
    for upper, lower in ((FORE_L, KNEE_L), (FORE_R, KNEE_R), (HIND_L, HOCK_L), (HIND_R, HOCK_R)):
        x, _, z = AT[upper]
        if level == 0:
            mesh.rings([((x, 0.0, z), thick, thick * 1.2, foot, lower), ((x, 0.24, z), thick, thick, foot, [(upper, 0.5), (lower, 0.5)]), ((x, 0.5, z), thick * 1.7, thick * 1.9, paint, upper)], 4, start=0.5)
        else:
            mesh.rings([((x, 0.0, z), thick * 1.2, thick * 1.3, foot, lower), ((x, 0.5, z), thick * 1.6, thick * 1.8, paint, upper)], 3)


def sheep(level):
    mesh = Mesh()
    sides = (8, 6, 4)[level]
    if level == 2:
        tube(mesh, [(0.56, -0.56, 0.24, 0.24, WOOL, BODY), (0.60, 0.46, 0.25, 0.27, WOOL, BODY)], 4, (True, True))
        mesh.face([(-0.17, 0.88, -0.45), (-0.17, 0.89, 0.40), (0.17, 0.89, 0.40), (0.17, 0.88, -0.45)], MARK, BODY)
        tube(mesh, [(0.76, 0.40, 0.10, 0.12, FACE, HEAD), (0.70, 0.76, 0.06, 0.07, FACE, HEAD)], 3, (False, False))
        return mesh
    rows = [(0.58, -0.56, 0.15, 0.15, WOOL_LOW, BODY), (0.60, -0.42, 0.26, 0.26, WOOL, BODY), (0.60, 0.0, 0.29, 0.29, WOOL, BODY), (0.62, 0.32, 0.26, 0.28, WOOL, BODY), (0.68, 0.50, 0.15, 0.18, WOOL, BODY)]
    tube(mesh, rows if level == 0 else rows[1:2] + rows[3:], sides, (0.04, 0.03))
    # The mark on the back.
    high = 0.905
    across = [(-0.15, high - 0.05), (0, high), (0.15, high - 0.05)]
    for (xa, ya), (xb, yb) in zip(across, across[1:]):
        mesh.face([(xa, ya, -0.32), (xa, ya, 0.22), (xb, yb, 0.22), (xb, yb, -0.32)], MARK, BODY)
    if level == 0:
        tube(mesh, [(0.76, 0.42, 0.11, 0.12, WOOL, HEAD), (0.80, 0.56, 0.115, 0.12, WOOL, HEAD), (0.78, 0.62, 0.085, 0.10, FACE, HEAD), (0.70, 0.80, 0.05, 0.06, FACE, HEAD)], 6, (False, 0.02))
        for x in (-1, 1):
            mesh.rings([((x * 0.09, 0.84, 0.58), 0.03, 0.035, FACE, HEAD), ((x * 0.19, 0.80, 0.56), 0.02, 0.03, FACE, HEAD)], 3, (False, True))
    else:
        tube(mesh, [(0.77, 0.42, 0.11, 0.12, WOOL, HEAD), (0.78, 0.62, 0.09, 0.10, FACE, HEAD), (0.70, 0.80, 0.05, 0.06, FACE, HEAD)], 4, (False, True))
    legs(mesh, level, WOOL_LOW, HOOF, 0.036)
    if level == 0:
        mesh.rings([((0, 0.50, -0.58), 0.04, 0.03, WOOL_LOW, TAIL), ((0, 0.68, -0.54), 0.05, 0.04, WOOL_LOW, TAIL)], 4, (True, True))
    return mesh


def hound(back, belly, chest):
    def build(level):
        mesh = Mesh()
        if level == 2:
            tube(mesh, [(0.58, -0.52, 0.11, 0.13, back, BODY), (0.60, 0.44, 0.14, 0.18, back, BODY)], 4, (True, True))
            tube(mesh, [(0.80, 0.42, 0.10, 0.11, back, HEAD), (0.76, 0.86, 0.04, 0.04, chest, HEAD)], 3, (False, True))
            return mesh
        sides = 7 if level == 0 else 5
        rows = [(0.60, -0.54, 0.09, 0.10, back, BODY), (0.60, -0.32, 0.13, 0.15, back, BODY), (0.60, 0.02, 0.13, 0.15, belly, BODY), (0.59, 0.32, 0.16, 0.20, back, BODY), (0.70, 0.50, 0.11, 0.13, chest, BODY)]
        tube(mesh, rows if level == 0 else rows[:1] + rows[3:], sides, (0.03, 0.03))
        tube(mesh, [(0.74, 0.44, 0.10, 0.12, back, HEAD), (0.84, 0.58, 0.10, 0.11, back, HEAD), (0.80, 0.72, 0.055, 0.06, chest, HEAD), (0.78, 0.86, 0.04, 0.04, chest, HEAD)][0 if level == 0 else 1:], sides - 1, (False, 0.02))
        for x in (-1, 1):
            mesh.rings([((x * 0.06, 0.90, 0.56), 0.035, 0.025, back, HEAD)], 3, (False, 0.12))
        legs(mesh, level, back, chest, 0.034)
        mesh.rings([((0, 0.44, -0.86), 0.05, 0.04, chest, TAIL), ((0, 0.56, -0.72), 0.065, 0.055, back, TAIL), ((0, 0.68, -0.52), 0.04, 0.035, back, TAIL)], 4, (True, False), 0.5)
        return mesh

    return build


def wave(t, late=0.0):
    return math.sin(2 * math.pi * (t - late))


def pose():
    # `legs`: the angle of the upper and of the lower half of each one. More than 0 goes forward.
    return {"body": ((0, 0.58, 0), STILL), "head": STILL, "tail": 0.0, "legs": [(0.0, 0.0)] * 4}


def solve(p):
    out = [None] * len(JOINTS)
    at, m = p["body"]
    out[BODY] = (m, at)

    def on(parent, joint, own):
        pm, pat = out[parent]
        out[joint] = (times(pm, own), add(pat, apply(pm, sub(AT[joint], AT[parent]))))

    on(BODY, HEAD, p["head"])
    on(BODY, TAIL, turn(pitch=p["tail"]))
    for (upper, lower), (a, b) in zip(((FORE_L, KNEE_L), (FORE_R, KNEE_R), (HIND_L, HOCK_L), (HIND_R, HOCK_R)), p["legs"]):
        on(BODY, upper, turn(pitch=-a))
        on(upper, lower, turn(pitch=-b))
    return out


def standing(t):
    p = pose()
    p["head"] = turn(pitch=4 * wave(t), yaw=22 * wave(t, 0.1))
    return p


def grazing(t):
    """The head is at the grass, and pulls at it."""
    p = pose()
    p["head"] = turn(pitch=68 + 5 * wave(3 * t), yaw=9 * wave(t))
    p["body"] = ((0, 0.57, 0), turn(pitch=5))
    p["legs"] = [(5.0, 0.0), (-3.0, 0.0), (5.0, 0.0), (5.0, 0.0)]
    return p


def stride(t, wide, lift, stance):
    """A leg that is straight on the ground and bent on its way forward."""
    t %= 1
    if t < stance:
        return (wide * (1 - 2 * t / stance), 0.0)
    k = (t - stance) / (1 - stance)
    ease = k * k * (3 - 2 * k)
    return (wide * (2 * ease - 1) + 0.35 * lift * math.sin(math.pi * k), -lift * math.sin(math.pi * k))


def walking(t):
    p = pose()
    p["legs"] = [stride(t + s, 24, 45, 0.6) for s in (0.25, 0.75, 0.0, 0.5)]
    p["body"] = ((0, 0.58 + 0.01 * wave(2 * t), 0), turn(roll=1.5 * wave(t)))
    p["head"] = turn(pitch=6 + 4 * wave(2 * t, 0.3))
    return p


def running(t):
    p = pose()
    p["legs"] = [stride(t + s, 42, 75, 0.38) for s in (0.45, 0.58, 0.0, 0.12)]
    p["body"] = ((0, 0.61 + 0.06 * wave(t, 0.1), 0), turn(pitch=8 * wave(t, 0.35)))
    p["head"], p["tail"] = turn(pitch=-6 + 7 * wave(t, 0.7)), 35.0
    return p


def clip(name, seconds, of):
    count = round(seconds * RATE)
    solved = [solve(of(n / count)) for n in range(count + 1)]
    tracks = {}
    for joint, (_, parent, _) in enumerate(JOINTS):
        rows = []
        for row in solved:
            m, at = row[joint]
            if parent is not None:
                pm, pat = row[parent]
                inverse = tuple(zip(*pm))
                m, at = times(inverse, m), apply(inverse, sub(at, pat))
            rows.append((m, at))
        tracks[joint] = rows
    return name, [n * seconds / count for n in range(count + 1)], tracks


def rock(seed):
    """A lump with flat faces."""
    dice = random.Random(seed)
    mesh, stone = Mesh(), [Paint(0x7C776F), Paint(0x8C867C), Paint(0x6A655F)]
    sides = 6
    rows = [[(math.sin(2 * math.pi * (s + 0.5 * n) / sides) * r * dice.uniform(0.75, 1.15), h * dice.uniform(0.85, 1.1), math.cos(2 * math.pi * (s + 0.5 * n) / sides) * r * dice.uniform(0.75, 1.15)) for s in range(sides)] for n, (h, r) in enumerate(((-0.5, 0.75), (0.15, 1.0), (0.75, 0.6)))]
    for low, high in zip(rows, rows[1:]):
        for s in range(sides):
            t = (s + 1) % sides
            mesh.face([low[s], low[t], high[s]], dice.choice(stone), BODY)
            mesh.face([low[t], high[t], high[s]], dice.choice(stone), BODY)
    for s in range(sides):
        mesh.face([rows[-1][s], rows[-1][(s + 1) % sides], (0, 0.95, 0)], stone[1], BODY)
    return mesh


def pine():
    mesh = Mesh()
    mesh.rings([((0, 0, 0), 0.22, 0.22, Paint(0x5A4230), BODY), ((0, 1.6, 0), 0.16, 0.16, Paint(0x5A4230), BODY)], 5)
    for n, (low, wide, high) in enumerate(((1.1, 1.75, 2.6), (2.6, 1.35, 2.3), (4.1, 0.9, 2.1))):
        mesh.rings([((0, low, 0), wide, wide, Paint((0x2F4A2C, 0x375533, 0x40603A)[n]), BODY)], 7, (True, high), 0.5 * n)
    return mesh


def oak():
    mesh = Mesh()
    mesh.rings([((0, 0, 0), 0.28, 0.28, Paint(0x5F4A36), BODY), ((0, 2.2, 0), 0.18, 0.18, Paint(0x5F4A36), BODY)], 5)
    for x, y, z, r, paint in ((0, 3.4, 0, 1.6, 0x55702F), (0.9, 2.9, 0.4, 1.1, 0x4B662B), (-0.7, 2.8, -0.7, 1.15, 0x4F6A2D)):
        c = Paint(paint)
        mesh.rings([((x, y - 0.7 * r, z), 0.6 * r, 0.6 * r, c, BODY), ((x, y, z), r, r, c, BODY), ((x, y + 0.65 * r, z), 0.65 * r, 0.65 * r, c, BODY)], 7, (True, 0.25 * r))
    return mesh


if __name__ == "__main__":
    meshes = []
    for name, build in (("sheep", sheep), ("dog", hound(BLACK, BLACK, WHITE)), ("wolf", hound(GREY, GREY_LOW, GREY_LOW))):
        for level, limit in enumerate(LIMITS):
            mesh = build(level)
            print(f"{name} level {level}: {len(mesh.triangles)} triangles, {len(mesh.points)} vertices")
            if len(mesh.triangles) > limit:
                sys.exit(f"{name} has more than {limit} triangles at level {level}")
            meshes.append((name + (f"_lod{level}" if level else ""), mesh, ERRORS[level]))
    clips = [clip("stand_loop", 4.0, standing), clip("graze_loop", 4.0, grazing), clip("walk_loop", 0.9, walking), clip("run_loop", 0.5, running)]
    save(os.path.normpath(os.path.join(ART, "beasts/beasts.glb")), JOINTS, meshes, clips)
    save_kit(os.path.normpath(os.path.join(ART, "things/things.glb")), [("rock", rock(3)), ("pine", pine()), ("oak", oak())])
