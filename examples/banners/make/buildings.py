# Makes the buildings of the towns, art/houses/houses.glb: 13 buildings and the guns for each of the two nations,
# and what lies around them. All shapes are our own.
#
# A building stands on the ground at y = 0 with its middle at the origin, goes down to -1.5 m for a slope,
# and fits the square of its row in Rules.rocl. The front looks along -z, toward the first camera. The names are
# those of the rows, with `v_` for Veldany and `k_` for Karsk. `scaffold` and `rubble` have a side of 1 m, so the
# game scales them to a building.
# Usage: python3 -I make/buildings.py [folder]. Without a folder it is the `art` of this example.
import math, os, random, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shapes import STILL, Mesh, Paint, add, along, cross, save_kit, sub, turn

ART = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "../art")
LIMIT = 1200
DEEP = -1.5

STONE, STONE_DARK, STONE_PALE = Paint(0x9A968C), Paint(0x77746D), Paint(0xB9B4A6)
PLASTER, TIMBER, PLANK, LOG, LOG_END = Paint(0xE6DAC0), Paint(0x4E3625), Paint(0x9A7448), Paint(0x8A5E38), Paint(0xC79A62)
SLATE, SLATE_DARK, SHINGLE, SHINGLE_DARK = Paint(0x55677C), Paint(0x46566A), Paint(0x9A4F32), Paint(0x823F28)
BRICK, BRICK_DARK, DARK, GLASS = Paint(0x9C5540), Paint(0x7E4434), Paint(0x231C18), Paint(0x3A4650)
GOLD, IRON, STRAW, HAY, LINEN = Paint(0xE2B23C), Paint(0x4C5157), Paint(0xDDB856), Paint(0xC9A548), Paint(0xEDE6D4)
EARTH, LEAF, RED, BLUE, COPPER = Paint(0x6E5236), Paint(0x6F8F3A), Paint(0xB22A22), Paint(0x2450B0), Paint(0x5E9A86)


class Nation:
    def __init__(self, team, roof, roof_dark, steep):
        self.team, self.roof, self.roof_dark, self.steep = team, roof, roof_dark, steep


VELDANY = Nation(BLUE, SLATE, SLATE_DARK, 1.0)
KARSK = Nation(RED, SHINGLE, SHINGLE_DARK, 0.8)

# ---- Parts


def box(m, x0, x1, y0, y1, z0, z1, paint, skip=("-y",), frame=STILL, at=(0, 0, 0)):
    m.box((x0, y0, z0), (x1, y1, z1), paint, 0, frame=frame, at=at, skip=skip)


def walls(m, n, x0, x1, z0, z1, y0, y1):
    """Plaster between timbers for Veldany, logs for Karsk."""
    if n is VELDANY:
        box(m, x0, x1, y0, y1, z0, z1, PLASTER, ("-y", "+y"))
        for x in (x0, x1):
            for z in (z0, z1):
                box(m, x - 0.07, x + 0.07, y0, y1, z - 0.07, z + 0.07, TIMBER, ("-y", "+y"))
        for y in (y0 + 0.05, y1 - 0.1):
            box(m, x0 - 0.05, x1 + 0.05, y, y + 0.12, z0 - 0.05, z1 + 0.05, TIMBER, ())
        return
    rows = max(2, round((y1 - y0) / 0.42))
    high = (y1 - y0) / rows
    for i in range(rows):
        out = 0.07 if i % 2 else 0.0
        box(m, x0 - out, x1 + out, y0 + i * high, y0 + (i + 1) * high, z0 - out, z1 + out, LOG if i % 2 else TIMBER, ("-y", "+y") if i % 2 == 0 else ("-y",))
    for x in (x0, x1):
        for z in (z0, z1):
            box(m, x - 0.16, x + 0.16, y0, y1, z - 0.16, z + 0.16, LOG_END, ("-y", "+y"))


def base(m, x0, x1, z0, z1, high=0.35, paint=STONE):
    box(m, x0 - 0.1, x1 + 0.1, DEEP, high, z0 - 0.1, z1 + 0.1, paint)


def gable(m, n, x0, x1, z0, z1, y, high, end=None, over=0.3, rows=4, across=False):
    """A roof whose ridge runs along x, or along z when it goes `across`. `end`: the paint of the gables."""
    end = end or (PLASTER if n is VELDANY else LOG)
    flip = (lambda p: (p[2], p[1], p[0])) if across else (lambda p: p)
    if across:
        x0, x1, z0, z1 = z0, z1, x0, x1
    middle = (z0 + z1) / 2
    slope = high / ((z1 - z0) / 2)
    low = y - over * slope

    def face(corners, paint):
        corners = [flip(c) for c in corners]
        m.face(corners[::-1] if across else corners, paint, 0)

    for sign in (-1, 1):
        edge = middle + sign * ((z1 - z0) / 2 + over)
        for i in range(rows):
            a, b = i / rows, (i + 1) / rows
            (za, ya), (zb, yb) = ((edge + (middle - edge) * t, low + (y + high - low) * t) for t in (a, b))
            quad = [(x0 - over, ya + 0.05, za), (x1 + over, ya + 0.05, za), (x1 + over, yb, zb), (x0 - over, yb, zb)]
            face(quad if sign > 0 else quad[::-1], n.roof if i % 2 else n.roof_dark)
            step = [(x0 - over, ya, za), (x1 + over, ya, za), (x1 + over, ya + 0.05, za), (x0 - over, ya + 0.05, za)]
            face(step if sign > 0 else step[::-1], n.roof_dark)
        under = [(x0 - over, low - 0.1, edge), (x0 - over, y + high - 0.1, middle), (x1 + over, y + high - 0.1, middle), (x1 + over, low - 0.1, edge)]
        face(under if sign > 0 else under[::-1], TIMBER)
        brim = [(x0 - over, low - 0.1, edge), (x1 + over, low - 0.1, edge), (x1 + over, low + 0.05, edge), (x0 - over, low + 0.05, edge)]
        face(brim if sign > 0 else brim[::-1], TIMBER)
    for sign, x in ((-1, x0), (1, x1)):
        tri = [(x, y, z1), (x, y, z0), (x, y + high, middle)]
        face(tri if sign > 0 else tri[::-1], end)
        for side in (-1, 1):
            edge = middle + side * ((z1 - z0) / 2 + over)
            board = [(x + sign * over, low - 0.12, edge), (x + sign * over, y + high - 0.14, middle), (x + sign * over, y + high + 0.06, middle), (x + sign * over, low + 0.08, edge)]
            face(board if sign * side < 0 else board[::-1], TIMBER if n is VELDANY else LOG_END)


def tent(m, n, x, z, y, r, high, sides=4, rows=3, paints=None):
    """A pointed roof. With 4 sides its edges are along x and z."""
    dark, light = paints or (n.roof_dark, n.roof)
    points = []
    for i in range(rows + 1):
        t = i / rows
        rr = r * (1 - t) * (1.0 if 0 < i < rows else 1.0)
        points.append([(x + rr * math.sin(2 * math.pi * (s + 0.5) / sides), y + high * t, z + rr * math.cos(2 * math.pi * (s + 0.5) / sides)) for s in range(sides)])
    for i in range(rows):
        for s in range(sides):
            t = (s + 1) % sides
            if i == rows - 1:
                m.face([points[i][s], points[i][t], points[rows][0]], light if i % 2 else dark, 0)
            else:
                m.face([points[i][s], points[i][t], points[i + 1][t], points[i + 1][s]], light if i % 2 else dark, 0)


def drum_of(m, x, z, y0, y1, r0, r1, paint, sides=10, top=True):
    m.rings([((x, y0, z), r0, r0, paint, 0), ((x, y1, z), r1, r1, paint, 0)], sides, (False, top))


def onion(m, x, z, y, r, paint, sides=8):
    shape = ((0, 0.55), (0.35, 0.95), (0.75, 1.0), (1.2, 0.7), (1.6, 0.3), (2.1, 0.06))
    m.rings([((x, y + h * r, z), w * r, w * r, paint, 0) for h, w in shape], sides, (False, True))
    m.rings([((x, y + 2.1 * r, z), 0.04, 0.04, GOLD, 0), ((x, y + 2.8 * r, z), 0.03, 0.03, GOLD, 0)], 4, (False, True))


def door(m, x, z, wide=0.9, high=1.6, side=1, paint=PLANK, y=0.0):
    """On a wall that looks along z (`side` 1) or -z (-1)."""
    a, b = (z, z + 0.09) if side > 0 else (z - 0.09, z)
    c, d = (z, z + 0.12) if side > 0 else (z - 0.12, z)
    box(m, x - wide / 2 - 0.12, x + wide / 2 + 0.12, y, y + high + 0.14, a, b, TIMBER)
    box(m, x - wide / 2, x + wide / 2, y, y + high, c, d, paint)


def window(m, x, y, z, side="+z", wide=0.55, high=0.65, shutter=None):
    k = {"+z": (1, 2), "-z": (-1, 2), "+x": (1, 0), "-x": (-1, 0)}[side]
    sign, axis = k

    def plate(w, h, out, paint, off=0.0):
        a, b = sorted((0, sign * out))
        if axis == 2:
            box(m, x - w / 2 + off, x + w / 2 + off, y - h / 2, y + h / 2, z + a, z + b, paint, ())
        else:
            box(m, x + a, x + b, y - h / 2, y + h / 2, z - w / 2 + off, z + w / 2 + off, paint, ())

    plate(wide + 0.16, high + 0.16, 0.05, TIMBER)
    plate(wide, high, 0.08, GLASS)
    if shutter:
        for s in (-1, 1):
            plate(wide * 0.45, high + 0.1, 0.07, shutter, s * wide * 0.8)


def chimney(m, x, z, y0, y1, paint=BRICK, wide=0.5):
    box(m, x - wide / 2, x + wide / 2, y0, y1, z - wide / 2, z + wide / 2, paint)
    box(m, x - wide / 2 - 0.07, x + wide / 2 + 0.07, y1 - 0.16, y1, z - wide / 2 - 0.07, z + wide / 2 + 0.07, STONE_DARK)


def flag(m, n, x, y, z, high=1.6, long=1.1):
    box(m, x - 0.035, x + 0.035, y, y + high, z - 0.035, z + 0.035, TIMBER)
    for a, b, paint in ((0.05, 0.62, n.team), (0.62, 0.75, GOLD if n is VELDANY else LINEN)):
        box(m, x, x + long, y + high - b, y + high - a, z - 0.02, z + 0.02, paint, ())


def logs(m, x, z, long=1.6, rows=3, along_x=True):
    for row in range(rows):
        for i in range(rows - row):
            off = (i - (rows - row - 1) / 2) * 0.34
            y = 0.17 + row * 0.29
            frame = turn(pitch=90) if not along_x else turn(roll=90)
            at = (x, y, z + off) if along_x else (x + off, y, z)
            half = long / 2
            a = add(at, tuple(-half * c for c in frame[1]))
            b = add(at, tuple(half * c for c in frame[1]))
            m.rings([(a, 0.17, 0.17, LOG, 0), (b, 0.17, 0.17, LOG, 0)], 6, (True, True), frame=frame)


def crate(m, x, z, size=0.6, y=0.0):
    box(m, x - size / 2, x + size / 2, y, y + size, z - size / 2, z + size / 2, PLANK)
    box(m, x - size / 2 - 0.02, x + size / 2 + 0.02, y + size - 0.1, y + size + 0.01, z - size / 2 - 0.02, z + size / 2 + 0.02, TIMBER)


def barrel(m, x, z, y=0.0):
    m.rings([((x, y, z), 0.2, 0.2, LOG, 0), ((x, y + 0.32, z), 0.26, 0.26, LOG, 0), ((x, y + 0.64, z), 0.2, 0.2, LOG_END, 0)], 7, (False, True))


def fence(m, points):
    for (xa, za), (xb, zb) in zip(points, points[1:]):
        for y in (0.45, 0.85):
            box(m, min(xa, xb) - 0.03, max(xa, xb) + 0.03, y, y + 0.09, min(za, zb) - 0.03, max(za, zb) + 0.03, LOG_END, ())
    for x, z in points:
        box(m, x - 0.07, x + 0.07, DEEP / 2, 1.1, z - 0.07, z + 0.07, TIMBER)


def rock(m, x, y, z, r, paint, rng, sides=6, flat=0.75):
    rows = [(-0.6, 0.9), (0.0, 1.0), (0.45, 0.78)]
    first = len(m.points)
    m.rings([((x, y + h * r * flat, z), w * r, w * r, paint, 0) for h, w in rows], sides, (False, 0.22 * r))
    facet(m, first, rng, 0.16 * r)


def facet(m, first, rng, shift):
    """Move the points from the number `first` by up to `shift`, and give each triangle its own flat side."""
    moved = {}
    for i in range(first, len(m.points)):
        at = m.points[i][0]
        key = tuple(round(c, 4) for c in at)
        if key not in moved:
            moved[key] = add(at, tuple(rng.uniform(-shift, shift) for _ in range(3)))
        m.points[i] = (moved[key], *m.points[i][1:])
    kept, old = [], []
    for t in m.triangles:
        (kept if t[0] < first else old).append(t)
    points = m.points
    corners = [[points[i] for i in t] for t in old]
    m.points, m.triangles = points[:first], kept
    for c in corners:
        paint = Paint(0)
        shade = rng.uniform(0.86, 1.08)
        paint.rgbt = (*(min(1, v * shade) for v in c[0][2][:3]), c[0][2][3])
        m.face([p[0] for p in c], paint, 0)


# ---- The buildings. Here the front looks along z, and `kit` turns it.


def hall(n):
    m = Mesh()
    base(m, -2.8, 2.8, -2.6, 1.6, 0.5)
    walls(m, n, -2.7, 2.7, -2.5, 1.5, 0.5, 3.4)
    gable(m, n, -2.7, 2.7, -2.5, 1.5, 3.4, 2.4 * n.steep, rows=6)
    for x in (-2.0, 2.0):
        window(m, x, 2.6, 1.5, shutter=n.team)
        window(m, x, 1.4, 1.5, shutter=n.team)
        window(m, x, 2.6, -2.5, "-z")
    for z in (-1.4, 0.4):
        window(m, 2.7, 2.4, z, "+x")
        window(m, -2.7, 2.4, z, "-x")
    base(m, -1.0, 1.0, 1.4, 2.6, 0.5)
    walls(m, n, -0.95, 0.95, 0.7, 2.5, 0.5, 5.4)
    box(m, -0.7, 0.7, DEEP, 0.25, 2.6, 2.95, STONE_PALE)
    door(m, 0, 2.5, 1.0, 1.7, y=0.5, paint=n.team)
    window(m, 0, 3.4, 2.5)
    if n is VELDANY:
        m.rings([((0, 4.7, 2.5), 0.5, 0.5, GOLD, 0), ((0, 4.7, 2.6), 0.5, 0.5, GOLD, 0)], 10, (False, True), frame=turn(pitch=90))
        m.rings([((0, 4.7, 2.55), 0.4, 0.4, LINEN, 0), ((0, 4.7, 2.63), 0.4, 0.4, LINEN, 0)], 10, (False, True), frame=turn(pitch=90))
        tent(m, n, 0, 1.6, 5.35, 1.6, 0.9, 4, 2, (SLATE_DARK, SLATE))
        drum_of(m, 0, 1.6, 5.8, 6.7, 0.55, 0.55, PLASTER, 6, False)
        tent(m, n, 0, 1.6, 6.6, 0.8, 2.3, 6, 3)
        flag(m, n, 0, 8.7, 1.6)
        chimney(m, 1.9, -1.2, 4.2, 6.2)
    else:
        tent(m, n, 0, 1.6, 5.35, 1.65, 1.6, 4, 3)
        drum_of(m, 0, 1.6, 6.3, 7.0, 0.36, 0.36, LINEN, 8, False)
        onion(m, 0, 1.6, 6.9, 0.62, GOLD)
        for x in (-1.9, 1.9):
            drum_of(m, x, -0.5, 4.6, 5.8, 0.3, 0.3, LINEN, 8, False)
            onion(m, x, -0.5, 5.7, 0.45, COPPER)
        flag(m, n, 2.5, 5.0, 1.2)
    return m


def home(n):
    m = Mesh()
    base(m, -1.7, 1.7, -1.4, 1.4)
    walls(m, n, -1.65, 1.65, -1.35, 1.35, 0.35, 2.1)
    gable(m, n, -1.65, 1.65, -1.35, 1.35, 2.1, 1.75 * n.steep, rows=5)
    door(m, -0.55, 1.35, 0.8, 1.5, y=0.2)
    window(m, 0.75, 1.3, 1.35, shutter=n.team)
    window(m, 1.65, 1.3, 0, "+x")
    window(m, -1.65, 1.3, 0, "-x")
    window(m, 0, 1.3, -1.35, "-z", shutter=n.team)
    window(m, 1.65, 2.65, 0, "+x", 0.4, 0.45)
    chimney(m, 0.95, -0.5, 2.3, 4.0, BRICK if n is VELDANY else STONE)
    logs(m, -1.0, -1.72, 1.3, 2)
    barrel(m, 1.6, 1.68)
    return m


def mill(n):
    """The sails are a model of their own. They turn around (0, 5.2, 2.15), or (0, 4.7, 1.75) for Karsk."""
    m = Mesh()
    if n is VELDANY:
        drum_of(m, 0, 0, DEEP, 0.9, 2.2, 2.0, STONE, 10, False)
        m.rings([((0, 0.9, 0), 1.95, 1.95, PLASTER, 0), ((0, 2.7, 0), 1.6, 1.6, PLASTER, 0), ((0, 4.6, 0), 1.3, 1.3, PLASTER, 0)], 10)
        m.rings([((0, 0.88, 0), 2.45, 2.45, PLANK, 0), ((0, 1.02, 0), 2.45, 2.45, PLANK, 0)], 10, (True, True))
        m.rings([((0, 4.5, 0), 1.55, 1.55, n.roof_dark, 0), ((0, 5.1, 0), 1.25, 1.25, n.roof, 0), ((0, 5.9, 0), 0.7, 0.7, n.roof_dark, 0), ((0, 6.4, 0), 0.1, 0.1, n.roof, 0)], 10, (True, True))
        box(m, -0.12, 0.12, 5.08, 5.32, 0.8, 2.1, TIMBER, ())
        door(m, 0, 1.88, 0.8, 1.5, y=1.0)
        for a, y in ((0.0, 3.4), (90.0, 2.6), (-90.0, 2.6), (180.0, 3.2)):
            r = 1.56 if y > 3 else 1.68
            window(m, r * math.sin(math.radians(a)), y, r * math.cos(math.radians(a)), {0: "+z", 90: "+x", -90: "-x", 180: "-z"}[int(a)], 0.4, 0.55)
        flag(m, n, 0, 6.3, 0, 1.2, 0.8)
    else:
        base(m, -1.7, 1.7, -1.7, 1.7, 0.4)
        walls(m, n, -1.6, 1.6, -1.6, 1.6, 0.4, 2.0)
        m.rings([((0, 2.0, 0), 2.35, 2.35, SHINGLE_DARK, 0), ((0, 3.0, 0), 1.6, 1.6, SHINGLE, 0)], 4, start=0.5)
        walls(m, n, -1.05, 1.05, -1.2, 1.2, 2.7, 5.4)
        gable(m, n, -1.05, 1.05, -1.2, 1.2, 5.4, 1.1, across=True)
        box(m, -0.12, 0.12, 4.58, 4.82, 1.0, 1.7, TIMBER, ())
        door(m, 0, 1.6, 0.9, 1.4, y=0.3)
        window(m, 0, 3.5, 1.2, wide=0.4)
        window(m, 1.05, 4.1, 0, "+x")
        window(m, -1.05, 4.1, 0, "-x")
    for x, z in ((2.3, 1.9), (2.5, 1.35), (1.9, 2.3)):
        m.rings([((x, 0, z), 0.22, 0.22, LINEN, 0), ((x, 0.35, z), 0.26, 0.26, LINEN, 0), ((x, 0.62, z), 0.1, 0.1, LINEN, 0)], 6, (False, True))
    return m


def sails(n):
    m = Mesh()
    box(m, -0.2, 0.2, -0.2, 0.2, -0.12, 0.16, TIMBER, ())
    for i in range(4):
        frame = turn(roll=90 * i)
        box(m, -0.05, 0.05, 0.1, 3.3, -0.05, 0.05, TIMBER, (), frame)
        box(m, 0.05, 0.75, 0.7, 3.2, -0.015, 0.015, LINEN, (), frame)
        for y in (0.7, 1.5, 2.3, 3.14):
            box(m, 0.03, 0.8, y, y + 0.06, -0.035, 0.035, LOG_END, (), frame)
        box(m, 0.05, 0.75, 2.45, 3.0, -0.03, 0.03, n.team, (), frame)
    return m


def storehouse(n):
    m = Mesh()
    base(m, -2.3, 2.3, -1.9, 1.3)
    walls(m, n, -2.2, 2.2, -1.8, 1.2, 0.35, 2.3)
    gable(m, n, -2.2, 2.2, -1.8, 1.2, 2.3, 1.7 * n.steep, rows=5, end=PLANK)
    door(m, -0.6, 1.2, 1.7, 1.8, y=0.05)
    box(m, -0.66, -0.54, 0.05, 1.85, 1.3, 1.36, TIMBER)
    window(m, 1.5, 1.5, 1.2)
    window(m, 2.2, 2.9, -0.3, "+x", 0.6, 0.6)
    window(m, -2.2, 2.9, -0.3, "-x", 0.6, 0.6)
    logs(m, 1.45, 1.95, 1.5, 3)
    crate(m, -2.0, 1.75)
    crate(m, -2.0, 2.2, 0.45)
    crate(m, -1.95, 1.75, 0.45, 0.6)
    for x, y in ((-1.45, 0.16), (-1.15, 0.16), (-1.3, 0.42)):
        box(m, x - 0.14, x + 0.14, y - 0.16, y + 0.1, 1.95, 2.3, STONE_PALE)
    flag(m, n, 2.2, 3.4, 1.2, 1.2, 0.8)
    return m


def mine(n):
    m = Mesh()
    rng = random.Random(5)
    first = len(m.points)
    m.rings([((0, DEEP, -0.7), 2.5, 1.9, STONE_DARK, 0), ((0, 0.3, -0.7), 2.35, 1.75, STONE_DARK, 0), ((0, 1.7, -0.8), 1.9, 1.35, STONE, 0), ((0, 2.7, -0.9), 1.0, 0.8, STONE_PALE, 0)], 9, (False, 0.35))
    facet(m, first, rng, 0.2)
    box(m, -0.95, 0.95, 0, 2.0, 0.2, 1.5, TIMBER, ("-y",))
    box(m, -0.7, 0.7, 0, 1.7, 1.4, 1.53, DARK)
    for x in (-0.85, 0.85):
        box(m, x - 0.13, x + 0.13, DEEP / 2, 2.0, 1.45, 1.75, LOG_END)
    box(m, -1.15, 1.15, 1.95, 2.25, 1.4, 1.8, LOG_END, ())
    gable(m, n, -1.15, 1.15, 0.1, 1.7, 2.25, 0.8, rows=2, across=True)
    # The winding wheel on its frame.
    for x in (-0.55, 0.55):
        for z in (-1.6, -0.2):
            low, high = (x * 1.6, 1.4, z), (x * 0.5, 4.5, -0.9)
            way = sub(high, low)
            size = math.sqrt(sum(c * c for c in way))
            m.rings([(low, 0.09, 0.09, TIMBER, 0), (high, 0.09, 0.09, TIMBER, 0)], 4, (False, True), frame=axis_of(way, size))
    m.rings([((-0.1, 4.5, -0.9), 0.65, 0.65, LOG_END, 0), ((0.1, 4.5, -0.9), 0.65, 0.65, LOG_END, 0)], 10, (True, True), frame=turn(roll=-90))
    flag(m, n, 0, 4.9, -0.9, 1.1, 0.8)
    for x in (-0.3, 0.3):
        box(m, x - 0.04, x + 0.04, 0, 0.07, 1.5, 2.45, IRON)
    box(m, -0.42, 0.42, 0.18, 0.72, 1.75, 2.4, PLANK)
    rock(m, 0.0, 0.72, 2.05, 0.3, STONE_PALE, rng)
    return m


def axis_of(way, size):
    y = tuple(c / size for c in way)
    x = cross(y, (0, 0, 1))
    k = math.sqrt(sum(c * c for c in x))
    x = tuple(c / k for c in x)
    return (x, y, cross(x, y))


def barracks(n):
    m = Mesh()
    base(m, -2.8, 2.8, -2.7, -0.3)
    walls(m, n, -2.7, 2.7, -2.6, -0.4, 0.35, 2.9)
    gable(m, n, -2.7, 2.7, -2.6, -0.4, 2.9, 1.5 * n.steep, rows=4)
    base(m, -2.8, -0.9, -0.4, 2.6)
    walls(m, n, -2.7, -1.0, -0.5, 2.5, 0.35, 2.3)
    gable(m, n, -2.7, -1.0, -0.6, 2.5, 2.3, 1.2 * n.steep, rows=3, across=True)
    door(m, 0.9, -0.4, 1.2, 1.8, paint=n.team)
    door(m, -1.85, 2.5, 0.8, 1.5)
    for x in (-0.2, 2.0):
        window(m, x, 2.1, -0.4)
    for z in (0.5, 1.6):
        window(m, -1.0, 1.4, z, "+x")
        window(m, -2.7, 1.4, z, "-x")
    for x in (-1.8, 0, 1.8):
        window(m, x, 1.8, -2.6, "-z")
    # The yard: racks of pikes, a drum and the colours.
    for x in (0.4, 1.7):
        box(m, x - 0.5, x + 0.5, 0.9, 1.0, 1.05, 1.13, TIMBER, ())
        for i in range(4):
            px = x - 0.4 + i * 0.27
            m.rings([((px, 0, 1.3), 0.025, 0.025, LOG_END, 0), ((px, 2.0, 0.95), 0.02, 0.02, STONE_PALE, 0)], 3, (False, True))
    m.rings([((2.4, 0, 1.9), 0.25, 0.25, n.team, 0), ((2.4, 0.4, 1.9), 0.25, 0.25, n.team, 0)], 8, (False, True))
    fence(m, [(-0.7, 2.6), (0.4, 2.6)])
    fence(m, [(1.7, 2.6), (2.75, 2.6), (2.75, -0.2)])
    flag(m, n, 1.1, 0, 2.2, 4.2, 1.5)
    return m


def stable(n):
    m = Mesh()
    base(m, -3.3, 3.3, -3.1, -0.3)
    walls(m, n, -3.2, 3.2, -3.0, -0.4, 0.35, 2.2)
    gable(m, n, -3.2, 3.2, -3.0, -0.4, 2.2, 1.6 * n.steep, rows=5, end=PLANK)
    for x in (-2.4, -0.8, 0.8, 2.4):
        door(m, x, -0.4, 1.0, 1.0, y=0.1)
        box(m, x - 0.5, x + 0.5, 1.15, 1.85, -0.4, -0.33, DARK, ())
    # The head of a horse looks out of two boxes.
    for x, paint in ((-0.8, LOG), (2.4, TIMBER)):
        box(m, x - 0.12, x + 0.12, 1.2, 1.75, -0.5, -0.1, paint, ())
        box(m, x - 0.1, x + 0.1, 1.35, 1.6, -0.1, 0.25, paint, ())
    window(m, 3.2, 1.4, -1.7, "+x")
    window(m, -3.2, 1.4, -1.7, "-x")
    fence(m, [(-3.3, 0.1), (-3.3, 1.7), (-3.3, 3.2), (-1.7, 3.2), (-0.6, 3.2)])
    fence(m, [(0.8, 3.2), (2.0, 3.2), (3.3, 3.2), (3.3, 1.7), (3.3, 0.1)])
    m.rings([((-2.3, 0, 2.1), 0.75, 0.75, HAY, 0), ((-2.3, 0.6, 2.1), 0.65, 0.65, STRAW, 0), ((-2.3, 1.2, 2.1), 0.2, 0.2, HAY, 0)], 8, (False, True))
    box(m, 1.4, 2.9, 0, 0.45, 1.9, 2.4, PLANK)
    box(m, 1.5, 2.8, 0.4, 0.46, 2.0, 2.3, GLASS)
    flag(m, n, -3.0, 3.2, -0.5, 1.6, 1.0)
    return m


def foundry(n):
    m = Mesh()
    base(m, -2.8, 2.8, -2.6, 0.7, 0.3, STONE_DARK)
    box(m, -2.7, 2.7, 0.3, 2.9, -2.5, 0.6, BRICK, ("-y", "+y"))
    for y in (1.0, 2.0):
        box(m, -2.73, 2.73, y, y + 0.14, -2.53, 0.63, BRICK_DARK, ())
    gable(m, n, -2.7, 2.7, -2.5, 0.6, 2.9, 1.4 * n.steep, BRICK, rows=4)
    m.rings([((1.7, 0, -1.4), 0.75, 0.75, BRICK_DARK, 0), ((1.7, 4.0, -1.4), 0.6, 0.6, BRICK, 0), ((1.7, 6.9, -1.4), 0.45, 0.45, BRICK, 0), ((1.7, 7.0, -1.4), 0.55, 0.55, STONE_DARK, 0), ((1.7, 7.3, -1.4), 0.5, 0.5, DARK, 0)], 8, (False, True))
    door(m, -1.2, 0.6, 1.6, 1.9)
    ember = Paint(0xF08A2A)
    box(m, 0.9, 2.1, 0.1, 1.4, 0.6, 1.0, STONE_DARK)
    box(m, 1.15, 1.85, 0.3, 1.0, 0.98, 1.03, ember, ())
    for x in (-2.7, 2.7):
        window(m, x, 1.8, -1.0, "+x" if x > 0 else "-x", 0.9, 0.7)
    for i, x in enumerate((-2.1, -1.5, -0.9)):
        m.rings([((x, 0.3, 1.2), 0.2, 0.2, IRON, 0), ((x, 0.3, 2.6), 0.13, 0.13, IRON, 0)], 8, (True, True), frame=turn(pitch=90))
    box(m, -2.5, -0.5, 0, 0.13, 1.4, 1.6, TIMBER)
    box(m, -2.5, -0.5, 0, 0.13, 2.1, 2.3, TIMBER)
    rng = random.Random(9)
    for x, z, r in ((1.4, 2.2, 0.45), (2.1, 2.3, 0.35), (1.8, 1.8, 0.4)):
        rock(m, x, 0.05, z, r, DARK if r > 0.36 else IRON, rng, 5)
    flag(m, n, -2.5, 3.5, 0.4, 1.7, 1.0)
    return m


def academy(n):
    m = Mesh()
    base(m, -2.8, 2.8, -2.7, 2.0, 0.6, STONE_PALE)
    for i in range(3):
        box(m, -1.5, 1.5, DEEP / 2, 0.6 - 0.2 * i, 2.0 + 0.28 * i, 2.4 + 0.28 * i, STONE_PALE)
    wall = LINEN if n is VELDANY else Paint(0xE0C48A)
    box(m, -2.6, 2.6, 0.6, 3.5, -2.5, 1.0, wall, ("-y", "+y"))
    box(m, -2.75, 2.75, 3.4, 3.65, -2.65, 1.15, STONE_PALE, ())
    tent(m, n, 0, -0.75, 3.65, 3.6, 1.0, 4, 2)
    for x in (-1.35, -0.45, 0.45, 1.35):
        m.rings([((x, 0.6, 1.75), 0.17, 0.17, STONE_PALE, 0), ((x, 3.0, 1.75), 0.13, 0.13, LINEN, 0)], 7)
    box(m, -1.65, 1.65, 3.0, 3.3, 0.9, 2.0, STONE_PALE, ())
    gable(m, n, -1.6, 1.6, 0.9, 1.95, 3.3, 0.9, STONE_PALE, 0.08, 2, across=True)
    door(m, 0, 1.0, 1.0, 1.9, y=0.6, paint=n.team)
    for x in (-2.05, 2.05):
        window(m, x, 2.0, 1.0, wide=0.5, high=1.2)
        window(m, x, 2.0, -2.5, "-z", 0.5, 1.2)
    for z in (-1.7, 0.1):
        window(m, 2.6, 2.0, z, "+x", 0.5, 1.2)
        window(m, -2.6, 2.0, z, "-x", 0.5, 1.2)
    drum_of(m, 0, -0.75, 4.2, 5.2, 1.0, 1.0, wall, 10, False)
    if n is VELDANY:
        m.rings([((0, 5.15 + h, -0.75), r, r, COPPER, 0) for h, r in ((0, 1.12), (0.45, 1.0), (0.85, 0.65), (1.05, 0.2))], 10, (True, True))
        drum_of(m, 0, -0.75, 6.1, 6.6, 0.2, 0.2, LINEN, 6)
        flag(m, n, 0, 6.6, -0.75, 1.3, 0.9)
    else:
        onion(m, 0, -0.75, 5.1, 1.1, GOLD, 10)
        for x in (-2.1, 2.1):
            drum_of(m, x, 0.4, 3.7, 4.5, 0.3, 0.3, wall, 8, False)
            onion(m, x, 0.4, 4.4, 0.42, COPPER)
    return m


def market(n):
    m = Mesh()
    base(m, -2.8, 2.8, -2.8, 2.8, 0.1, STONE_PALE)

    def stall(x, z, wide, deep, paint, goods, along):
        for px in (x - wide / 2, x + wide / 2):
            for pz, h in ((z - deep / 2, 2.3), (z + deep / 2, 1.8)):
                box(m, px - 0.05, px + 0.05, 0.1, h, pz - 0.05, pz + 0.05, TIMBER)
        stripes = 6
        for i in range(stripes):
            a, b = x - wide / 2 - 0.15 + (wide + 0.3) * i / stripes, x - wide / 2 - 0.15 + (wide + 0.3) * (i + 1) / stripes
            colour = paint if i % 2 else LINEN
            back, front = z - deep / 2 - 0.1, z + deep / 2 + 0.2
            m.face([(a, 1.75, front), (b, 1.75, front), (b, 2.4, back), (a, 2.4, back)], colour, 0)
            m.face([(a, 2.4, back), (b, 2.4, back), (b, 1.75, front), (a, 1.75, front)], colour, 0)
            m.face([(a, 1.52, front), (b, 1.52, front), (b, 1.75, front), (a, 1.75, front)], colour, 0)
        box(m, x - wide / 2, x + wide / 2, 0.1, 0.85, z - 0.1, z + deep / 2 - 0.1, PLANK)
        for i, colour in enumerate(goods):
            gx = x - wide / 2 + wide * (i + 0.5) / len(goods)
            m.rings([((gx, 0.85, z + 0.15), 0.2, 0.2, colour, 0), ((gx, 1.02, z + 0.15), 0.13, 0.13, colour, 0)], 6, (False, True))

    stall(-1.45, -1.9, 2.2, 1.2, n.team, (RED, STRAW, LEAF), True)
    stall(1.45, -1.9, 2.2, 1.2, GOLD, (LINEN, BLUE, COPPER), True)
    stall(-1.55, 1.3, 2.0, 1.2, GOLD, (STRAW, EARTH, LEAF), True)
    # The hall of the scales.
    walls(m, n, 0.8, 2.6, 0.3, 1.9, 0.1, 1.9)
    gable(m, n, 0.8, 2.6, 0.3, 1.9, 1.9, 1.2 * n.steep, rows=3)
    door(m, 1.7, 1.9, 0.8, 1.5, y=0.1)
    drum_of(m, 0, 0, 0.1, 0.45, 0.5, 0.45, STONE, 8)
    box(m, -0.09, 0.09, 0.4, 3.4, -0.09, 0.09, STONE_PALE)
    flag(m, n, 0, 3.4, 0, 1.2, 1.0)
    barrel(m, 0.3, 2.4, 0.1)
    barrel(m, -0.25, 2.5, 0.1)
    crate(m, 2.4, 2.4, 0.5, 0.1)
    crate(m, 0.1, -2.4, 0.5, 0.1)
    return m


def harbor(n):
    m = Mesh()
    base(m, -3.7, 0.2, -3.7, -0.7)
    walls(m, n, -3.6, 0.1, -3.6, -0.8, 0.35, 2.5)
    gable(m, n, -3.6, 0.1, -3.6, -0.8, 2.5, 1.7 * n.steep, rows=5)
    door(m, -1.75, -0.8, 1.3, 1.7)
    window(m, -3.0, 1.6, -0.8)
    window(m, -0.5, 1.6, -0.8)
    window(m, -3.6, 1.6, -2.2, "-x")
    # The quay with its piles.
    box(m, -3.8, 3.8, 0.1, 0.35, -0.6, 1.0, PLANK, ())
    box(m, 1.2, 3.0, 0.1, 0.35, 1.0, 3.9, PLANK, ())
    for i in range(6):
        box(m, 1.2, 3.0, 0.35, 0.37, 1.1 + i * 0.47, 1.16 + i * 0.47, TIMBER)
    for x in (-3.6, -1.2, 1.3, 2.9):
        for z in ((0.9,) if x < 1 else (0.9, 2.4, 3.8)):
            m.rings([((x, DEEP, z), 0.15, 0.15, TIMBER, 0), ((x, 0.75, z), 0.15, 0.15, LOG_END, 0)], 6, (False, True))
    # The crane.
    box(m, 1.0, 2.2, 0.35, 0.8, -2.4, -1.2, STONE)
    box(m, 1.45, 1.75, 0.8, 4.2, -1.95, -1.65, TIMBER)
    box(m, 1.48, 1.72, 4.0, 4.25, -2.3, 1.9, LOG_END, ())
    box(m, 1.59, 1.61, 1.7, 4.0, 1.7, 1.72, DARK, ())
    crate(m, 1.6, 1.71, 0.6, 1.1)
    crate(m, 3.1, -0.1, 0.6, 0.35)
    barrel(m, 3.2, 0.6, 0.35)
    barrel(m, -2.6, 0.2, 0.35)
    # A boat, keel up.
    m.rings([((-1.7, 0.0, 2.4), 1.5, 0.6, PLANK, 0), ((-1.7, 0.4, 2.4), 1.2, 0.45, LOG, 0), ((-1.7, 0.6, 2.4), 0.9, 0.1, TIMBER, 0)], 8, (False, True))
    flag(m, n, -3.3, 3.6, -1.2, 2.0, 1.1)
    return m


def tower(n):
    m = Mesh()
    if n is VELDANY:
        m.rings([((0, DEEP, 0), 1.6, 1.6, STONE_DARK, 0), ((0, 0.8, 0), 1.35, 1.35, STONE, 0), ((0, 4.6, 0), 1.15, 1.15, STONE_PALE, 0), ((0, 5.0, 0), 1.45, 1.45, STONE, 0), ((0, 5.3, 0), 1.45, 1.45, STONE, 0)], 10, (False, True))
        for i in range(10):
            a = 2 * math.pi * (i + 0.5) / 10
            box(m, -0.24, 0.24, 5.3, 5.8, 1.2, 1.44, STONE_PALE, (), turn(yaw=math.degrees(a)))
        drum_of(m, 0, 0, 5.3, 6.2, 0.6, 0.6, PLASTER, 8, False)
        tent(m, n, 0, 0, 6.1, 0.95, 1.8, 8, 3)
        flag(m, n, 0, 7.8, 0, 1.3, 1.0)
    else:
        base(m, -1.3, 1.3, -1.3, 1.3, 0.8, STONE_DARK)
        walls(m, n, -1.15, 1.15, -1.15, 1.15, 0.8, 4.4)
        walls(m, n, -1.4, 1.4, -1.4, 1.4, 4.4, 5.6)
        tent(m, n, 0, 0, 5.55, 2.3, 2.6, 4, 4)
        flag(m, n, 0, 8.0, 0, 1.3, 1.0)
    z = 1.42 if n is VELDANY else 1.4
    y = 4.3 if n is VELDANY else 5.0
    if n is VELDANY:
        z = 1.18
    box(m, -0.3, 0.3, y - 0.25, y + 0.25, z - 0.05, z + 0.05, DARK, ())
    m.rings([((0, y, z - 0.2), 0.16, 0.16, IRON, 0), ((0, y, z + 0.55), 0.11, 0.11, IRON, 0)], 7, (True, True), frame=turn(pitch=90))
    door(m, 0, 1.27 if n is VELDANY else 1.3, 0.7, 1.4)
    window(m, 0, 2.7, 1.2 if n is VELDANY else 1.18, "+z", 0.22, 0.6)
    return m


def wall(n):
    m = Mesh()
    if n is VELDANY:
        box(m, -1.0, 1.0, DEEP, 1.9, -0.75, 0.75, STONE)
        box(m, -1.02, 1.02, DEEP, 0.4, -0.85, 0.85, STONE_DARK)
        for z in (-0.6, 0.6):
            for x in (-0.6, 0.4):
                box(m, x - 0.25, x + 0.35, 1.9, 2.45, z - 0.15, z + 0.15, STONE_PALE)
        for x, y, z in ((-0.5, 0.8, 0.75), (0.4, 1.3, 0.75), (-0.2, 1.4, -0.75), (0.5, 0.8, -0.75)):
            box(m, x - 0.25, x + 0.25, y - 0.12, y + 0.12, z - 0.03, z + 0.03, STONE_PALE, ())
    else:
        for i in range(6):
            x = -0.84 + i * 0.336
            for z in (-0.45, 0.45):
                high = 2.3 + 0.12 * ((i * 7 + (z > 0)) % 3)
                m.rings([((x, DEEP, z), 0.17, 0.17, LOG, 0), ((x, high, z), 0.16, 0.16, LOG if i % 2 else TIMBER, 0)], 5, (False, 0.35))
        box(m, -1.0, 1.0, 0, 1.4, -0.4, 0.4, EARTH)
        for z in (-0.64, 0.64):
            box(m, -1.0, 1.0, 1.5, 1.65, z - 0.06, z + 0.06, LOG_END, ())
    return m


# ---- What is the same for both nations


def scaffold():
    """Poles, floors and ladders around a building, with sides of 1."""
    m = Mesh()
    d, p = 0.5, 0.013
    for x in (-d, 0, d):
        for z in (-d, 0, d):
            if x or z:
                box(m, x - p, x + p, -0.2, 1.0, z - p, z + p, LOG_END)
    for y in (0.36, 0.72):
        for z in (-d, d):
            box(m, -d - 0.03, d + 0.03, y, y + 0.012, z - 0.045, z + 0.045, PLANK, ())
        for x in (-d, d):
            box(m, x - 0.045, x + 0.045, y, y + 0.012, -d, d, PLANK, ())
    for z in (-d - 0.02, d + 0.02):
        for s in (-1, 1):
            box(m, -0.36, 0.36, -0.008, 0.008, -0.006, 0.006, TIMBER, (), turn(roll=s * 35), (s * 0.25, 0.54, z))
    for x in (0.3, 0.36):
        box(m, x - 0.006, x + 0.006, 0, 0.75, d + 0.04, d + 0.052, TIMBER)
    for i in range(8):
        box(m, 0.3, 0.36, 0.06 + i * 0.09, 0.07 + i * 0.09, d + 0.04, d + 0.05, TIMBER, ())
    return m


def plot():
    """The ground of a building that is being built: laid stones and trodden earth."""
    m = Mesh()
    box(m, -0.52, 0.52, -0.25, 0.012, -0.52, 0.52, EARTH)
    for x0, x1, z0, z1 in ((-0.46, 0.46, 0.4, 0.46), (-0.46, 0.46, -0.46, -0.4), (-0.46, -0.4, -0.4, 0.4), (0.4, 0.46, -0.4, 0.4)):
        box(m, x0, x1, -0.2, 0.06, z0, z1, STONE)
    return m


def rubble():
    """What is left of a building: heaps, pieces of walls and burnt beams."""
    m = Mesh()
    rng = random.Random(21)
    box(m, -0.5, 0.5, -0.25, 0.01, -0.5, 0.5, Paint(0x3B332C))
    for x0, x1, z0, z1, h in ((-0.46, -0.1, 0.38, 0.45, 0.2), (0.38, 0.45, -0.2, 0.4, 0.3), (-0.45, -0.38, -0.42, 0.0, 0.26), (-0.2, 0.3, -0.45, -0.39, 0.14)):
        box(m, x0, x1, -0.2, h, z0, z1, STONE_DARK)
    for _ in range(9):
        x, z = rng.uniform(-0.36, 0.36), rng.uniform(-0.36, 0.36)
        rock(m, x, 0.0, z, rng.uniform(0.05, 0.14), rng.choice((STONE, STONE_DARK, BRICK_DARK)), rng, 5)
    for _ in range(9):
        frame = turn(yaw=rng.uniform(0, 180), roll=rng.uniform(-28, 28))
        box(m, -0.26, 0.26, -0.015, 0.015, -0.015, 0.015, DARK, (), frame, (rng.uniform(-0.25, 0.25), rng.uniform(0.06, 0.16), rng.uniform(-0.25, 0.25)))
    return m


def field():
    """4 m of grain in rows."""
    m = Mesh()
    rng = random.Random(3)
    box(m, -2.0, 2.0, -1.2, 0.03, -2.0, 2.0, EARTH)
    for i in range(8):
        z = -1.75 + i * 0.5
        for j in range(4):
            x = -1.5 + j
            h = 0.62 + rng.uniform(-0.1, 0.08)
            low, high = (STRAW, HAY) if (i + j) % 2 else (HAY, STRAW)
            for side in (-1, 1):
                quad = [(x - 0.48, 0.02, z + side * 0.17), (x + 0.48, 0.02, z + side * 0.17), (x + 0.46, h, z + side * 0.05), (x - 0.46, h, z + side * 0.05)]
                m.face(quad if side > 0 else quad[::-1], low, 0)
            m.face([(x - 0.46, h, z + 0.05), (x + 0.46, h, z + 0.05), (x + 0.46, h, z - 0.05), (x - 0.46, h, z - 0.05)], high, 0)
    return m


def ore(paint, seed):
    """A deposit of about 5 m: grey rocks with the ore in them."""
    m = Mesh()
    rng = random.Random(seed)
    for i in range(9):
        a, d = i * 2.4, 0.4 + 0.42 * i
        rock(m, d * math.sin(a), 0.05, d * math.cos(a), rng.uniform(0.45, 1.0), STONE_DARK if i % 3 else STONE, rng)
    for i in range(12):
        a, d = i * 2.4 + 1.1, 0.5 + 0.33 * i
        rock(m, d * math.sin(a), 0.25, d * math.cos(a), rng.uniform(0.22, 0.42), paint, rng, 5)
    return m


def boulders():
    m = Mesh()
    rng = random.Random(12)
    for i in range(12):
        a, d = i * 2.4, 0.5 + 0.42 * i
        rock(m, d * math.sin(a), 0.1, d * math.cos(a), rng.uniform(0.5, 1.35), (STONE, STONE_PALE, STONE_DARK)[i % 3], rng)
    return m


def load_food():
    """Loads have their middle on the shoulder of the one who carries them."""
    m = Mesh()
    for s in (-1, 1):
        m.rings([((s * 0.09, -0.05, -0.42), 0.17, 0.12, STRAW, 0), ((s * 0.04, 0, 0), 0.09, 0.09, HAY, 0), ((s * 0.1, 0.06, 0.4), 0.2, 0.15, STRAW, 0)], 6, (True, True), frame=turn(pitch=90))
    return m


def load_wood():
    m = Mesh()
    for x, y in ((-0.1, 0), (0.1, 0.02), (0, 0.16)):
        m.rings([((x, y, -0.62), 0.09, 0.09, LOG, 0), ((x, y, 0.62), 0.09, 0.09, LOG_END, 0)], 5, (True, True), frame=turn(pitch=90))
    return m


def load_stone():
    m = Mesh()
    rng = random.Random(4)
    m.rings([((0, -0.22, -0.1), 0.16, 0.16, PLANK, 0), ((0, 0.12, -0.1), 0.25, 0.25, LOG_END, 0)], 7, (True, True))
    for x, z in ((-0.1, -0.15), (0.1, -0.02), (0.0, -0.2)):
        rock(m, x, 0.16, z, 0.13, STONE_PALE, rng, 5)
    return m


def stump():
    m = Mesh()
    m.rings([((0, -0.3, 0), 0.34, 0.34, LOG, 0), ((0, 0.42, 0), 0.24, 0.24, LOG_END, 0)], 7, (False, True))
    return m


def broad_tree():
    """7 m high."""
    m = Mesh()
    rng = random.Random(8)
    m.rings([((0, -0.6, 0), 0.34, 0.34, TIMBER, 0), ((0, 2.6, 0), 0.2, 0.2, LOG, 0)], 5)
    for x, y, z, r, paint in ((0, 4.0, 0, 1.9, Paint(0x4C7A34)), (0.9, 5.0, 0.3, 1.35, Paint(0x5E8C3E)), (-0.8, 4.9, -0.5, 1.3, Paint(0x44702F)), (0.1, 6.0, 0, 0.95, Paint(0x6A9846))):
        first = len(m.points)
        m.rings([((x, y - 0.75 * r, z), 0.55 * r, 0.55 * r, paint, 0), ((x, y - 0.1 * r, z), r, r, paint, 0), ((x, y + 0.6 * r, z), 0.65 * r, 0.65 * r, paint, 0)], 7, (0.15 * r, 0.3 * r))
        facet(m, first, rng, 0.13 * r)
    return m


def pine_tree():
    """8 m high."""
    m = Mesh()
    rng = random.Random(9)
    m.rings([((0, -0.6, 0), 0.28, 0.28, TIMBER, 0), ((0, 2.0, 0), 0.2, 0.2, TIMBER, 0)], 5)
    for y, r, high, paint in ((1.4, 1.75, 2.9, Paint(0x2C5230)), (3.2, 1.4, 2.6, Paint(0x34603A)), (4.9, 1.0, 2.9, Paint(0x3D6C42))):
        first = len(m.points)
        m.rings([((0, y, 0), r, r, paint, 0), ((0, y + high * 0.96, 0), 0.05, 0.05, paint, 0)], 8, (0.05, True))
        facet(m, first, rng, 0.1)
    return m


# ---- The guns. They look along z, as the figures do, so `kit` does not turn them.


BRONZE, BRONZE_DARK = Paint(0xB98A3E), Paint(0x8A6228)


def tube(m, a, b, ra, rb, paint, sides=8, close=(True, True)):
    way = sub(b, a)
    m.rings([(a, ra, ra, paint, 0), (b, rb, rb, paint, 0)], sides, close, frame=along(way, (1, 0, 0)))


def wheel(m, x, y, z, r, paint):
    """A rim of flat pieces with 4 beams through the hub. Its axle goes along x."""
    parts = 10
    for i in range(parts):
        frame = turn(pitch=360 / parts * i)
        half = r * math.tan(math.pi / parts)
        box(m, -0.05, 0.05, r - 0.11, r, -half, half, IRON, (), frame, (x, y, z))
    for i in range(4):
        box(m, -0.03, 0.03, 0.1 - r, r - 0.1, -0.04, 0.04, paint, (), turn(pitch=45 * i), (x, y, z))
    tube(m, (x - 0.1, y, z), (x + 0.1, y, z), 0.11, 0.11, TIMBER, 6)


def barrel_of(m, breech, way, long, thick):
    """A barrel from `breech` along the unit vector `way`, with its rings and a dark mouth."""
    at = lambda k: tuple(p + k * long * w for p, w in zip(breech, way))
    tube(m, at(-0.06), at(0.0), thick * 0.45, thick * 0.45, BRONZE_DARK, 6)
    tube(m, at(0.0), at(0.45), thick, thick * 0.86, BRONZE)
    tube(m, at(0.45), at(0.95), thick * 0.8, thick * 0.64, BRONZE)
    tube(m, at(0.95), at(1.0), thick * 0.8, thick * 0.8, BRONZE_DARK)
    tube(m, at(0.99), at(1.005), thick * 0.42, thick * 0.42, DARK)


def gun(n, long, thick, pitch, wide=0.62, march=False):
    m = Mesh()
    r = 0.62
    # On the march the trail lies on the axle of a limber in front, and the mouth looks back.
    front = -1 if march else 1
    rise = 0.0 if march else math.radians(pitch)
    for x in (-wide, wide):
        wheel(m, x, r, 0, r, n.team)
    tube(m, (-wide, r, 0), (wide, r, 0), 0.06, 0.06, TIMBER, 6)
    end = 0.62 if march else 0.1
    for x in (-0.17, 0.17):
        a, b = (x, r + 0.22, 0.28 * front), (x * 0.7, end, -1.75 * front)
        way = sub(b, a)
        size = math.sqrt(sum(c * c for c in way))
        frame = along(way, (0, 1, 0))
        box(m, -0.05, 0.05, 0, size, -0.12, 0.12, n.team, (), frame, a)
    box(m, -0.16, 0.16, r + 0.02, r + 0.12, -0.75, -0.55, TIMBER, ()) if front > 0 else box(m, -0.16, 0.16, r + 0.02, r + 0.12, 0.55, 0.75, TIMBER, ())
    back = 0.42 * long
    way = (0, math.sin(rise), math.cos(rise) * front)
    middle = (0, r + 0.3, 0.05 * front)
    barrel_of(m, tuple(c - back * w for c, w in zip(middle, way)), way, long, thick)
    if march:
        for x in (-0.5, 0.5):
            wheel(m, x, 0.42, 1.8, 0.42, n.team)
        tube(m, (-0.5, 0.42, 1.8), (0.5, 0.42, 1.8), 0.05, 0.05, TIMBER, 6)
        box(m, -0.36, 0.36, 0.52, 0.86, 1.6, 2.02, PLANK, ())
        for x in (-0.2, 0.2):
            tube(m, (x, 0.5, 2.0), (x, 0.75, 3.1), 0.035, 0.035, LOG_END, 5)
    return m


def cannon(n, march=False):
    return gun(n, 1.9, 0.19, 4, march=march)


def howitzer(n, march=False):
    return gun(n, 0.95, 0.26, 32, march=march)


def gun_wreck():
    m = Mesh()
    rng = random.Random(12)
    barrel_of(m, (-0.3, 0.16, -0.7), (0.32, 0.03, 0.947), 1.7, 0.18)
    wheel(m, 0.75, 0.32, -0.2, 0.6, TIMBER)
    for a, b in (((-0.9, 0.06, -0.8), (0.1, 0.12, -1.6)), ((-0.8, 0.05, 0.5), (-0.5, 0.3, -0.6)), ((0.2, 0.05, 0.9), (0.9, 0.08, 0.5))):
        tube(m, a, b, 0.07, 0.05, LOG, 5)
    for x, z in ((-0.6, 0.1), (0.4, -1.0), (0.1, 0.3)):
        rock(m, x, 0.03, z, 0.2, EARTH, rng, 5)
    return m


def ball():
    """0.3 m wide, so that one sees it fly."""
    m = Mesh()
    m.rings([((0, -0.1, 0), 0.1, 0.1, DARK, 0), ((0, 0.02, 0), 0.15, 0.15, IRON, 0), ((0, 0.11, 0), 0.08, 0.08, IRON, 0)], 7, (0.04, 0.03))
    return m


GUNS = [("cannon", cannon), ("cannon_march", lambda n: cannon(n, True)), ("howitzer", howitzer), ("howitzer_march", lambda n: howitzer(n, True))]
BOTH = [("hall", hall), ("home", home), ("mill", mill), ("sails", sails), ("storehouse", storehouse), ("mine", mine), ("barracks", barracks), ("stable", stable), ("foundry", foundry), ("academy", academy), ("market", market), ("harbor", harbor), ("tower", tower), ("wall", wall)]
SAME = [("scaffold", scaffold), ("plot", plot), ("rubble", rubble), ("field", field), ("ore_gold", lambda: ore(GOLD, 1)), ("ore_iron", lambda: ore(Paint(0x9A5236), 2)), ("ore_coal", lambda: ore(Paint(0x1C1C20), 3)), ("boulders", boulders), ("load_food", load_food), ("load_wood", load_wood), ("load_stone", load_stone), ("stump", stump), ("broad_tree", broad_tree), ("pine_tree", pine_tree)]
SIDES = {"hall": 6, "home": 4, "mill": 6, "storehouse": 5, "mine": 5, "barracks": 6, "stable": 7, "foundry": 6, "academy": 6, "market": 6, "harbor": 8, "tower": 3, "wall": 2}


def turned(mesh):
    """The front to -z."""
    half = lambda v: (-v[0], v[1], -v[2])
    mesh.points = [(half(at), half(normal), *rest) for at, normal, *rest in mesh.points]
    return mesh


def grounded(mesh, high):
    """Darker near the ground, where less of the sky shines."""
    points = []
    for at, normal, rgbt, joints in mesh.points:
        k = 0.62 + 0.38 * min(1, max(0, at[1] / high)) if at[1] < high else 1
        points.append((at, normal, (*(c * k for c in rgbt[:3]), rgbt[3]), joints))
    mesh.points = points
    return mesh


if __name__ == "__main__":
    models = []
    for prefix, nation in (("v_", VELDANY), ("k_", KARSK)):
        for name, build in BOTH:
            mesh = turned(build(nation))
            if name in SIDES:
                # Roofs and flags may reach over the edge, above the heads of people.
                wide = max(abs(at[i]) for at, *_ in mesh.points for i in (0, 2) if at[1] < 2)
                if wide > SIDES[name] / 2 + 0.45:
                    sys.exit(f"{prefix}{name} is {2 * wide:.2f} m wide, and its row has {SIDES[name]} m")
                grounded(mesh, 1.6)
            models.append((prefix + name, mesh))
        models += [(prefix + name, build(nation)) for name, build in GUNS]
    models += [(name, turned(build())) for name, build in SAME]
    models += [("gun_wreck", gun_wreck()), ("ball", ball())]
    for name, mesh in models:
        count = len(mesh.triangles)
        print(f"{name}: {count} triangles, {len(mesh.points)} vertices")
        if count > LIMIT:
            sys.exit(f"{name} has more than {LIMIT} triangles")
    save_kit(os.path.normpath(os.path.join(ART, "houses/houses.glb")), models)
