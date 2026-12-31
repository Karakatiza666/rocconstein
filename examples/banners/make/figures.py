# Makes the figures of the armies: art/foot/foot.glb has all people on foot, and art/horse/horse.glb a
# rider with his horse. Each figure has three levels of detail (600, 192 and 50 triangles at most)
# and shares the 16 joints and the clips of its file. All shapes are our own.
#
# A figure looks along +z and its right hand is at -x. The part of a colour that takes the colour
# of the team is 1 - alpha of the vertex. Hats, weapons and sashes are larger than life, because the
# camera is far above.
# Usage: python3 -I make/figures.py [folder]. Without a folder it is the `art` of this example. The plugin takes
# the files of an app from its own folder, so other examples and tests have a copy that git does not keep.
import math, os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shapes import STILL, Mesh, Paint, add, along, apply, back, cross, dot, mix, mul, save, sub, times, turn, unit

ART = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "../art")
LIMITS = (600, 192, 50)
# How far a level is from the finest one, in metres. A level is drawn when that is less than a pixel: a
# man of 55 pixels has 192 triangles, and one of 25 pixels has 50.
ERRORS = (0, 0.033, 0.072)
RATE = 20

SKIN = Paint(0xD9A27C)
LEATHER = Paint(0x6B4426)
BOOT = Paint(0x35261C)
BUFF = Paint(0xC9A56A)
STEEL = Paint(0xB9C0C8)
IRON = Paint(0x6E757D)
WOOD = Paint(0x8A5A30)
ASH = Paint(0xB98B52)
FELT = Paint(0x2C2A2D)
WHITE = Paint(0xF2EDE0)
LINEN = Paint(0xDDD2B8)
STRAW = Paint(0xDDB856)
BROWN = Paint(0x7A5434)
GOLD = Paint(0xE0B040)
CLOTH = Paint(0xB9B4AA, 0.75)
DARK_CLOTH = Paint(0x8A8680, 0.8)
TEAM = Paint(0xF4F0E8, 1.0)
HIDE = Paint(0x7A4A2A)
HIDE_LOW = Paint(0x4A2E1D)
MANE = Paint(0x2A1C14)

# ---- People on foot

HIPS, CHEST, HEAD, HAT, UPPER_L, LOWER_L, UPPER_R, LOWER_R, THIGH_L, SHIN_L, FOOT_L, THIGH_R, SHIN_R, FOOT_R, WEAPON, SKIRT = range(16)
FOOT_JOINTS = [
    ("hips", None, (0, 0.94, 0)),
    ("chest", HIPS, (0, 1.06, 0)),
    ("head", CHEST, (0, 1.52, 0)),
    ("hat", HEAD, (0, 1.74, 0)),
    ("upper_arm_l", CHEST, (0.24, 1.43, 0)),
    ("lower_arm_l", UPPER_L, (0.24, 1.15, 0)),
    ("upper_arm_r", CHEST, (-0.24, 1.43, 0)),
    ("lower_arm_r", UPPER_R, (-0.24, 1.15, 0)),
    ("thigh_l", HIPS, (0.11, 0.90, 0)),
    ("shin_l", THIGH_L, (0.11, 0.50, 0)),
    ("foot_l", SHIN_L, (0.11, 0.10, 0)),
    ("thigh_r", HIPS, (-0.11, 0.90, 0)),
    ("shin_r", THIGH_R, (-0.11, 0.50, 0)),
    ("foot_r", SHIN_R, (-0.11, 0.10, 0)),
    ("weapon", None, (-0.33, 0.97, 0.10)),
    ("skirt", HIPS, (0, 0.98, 0)),
]
AT = [at for _, _, at in FOOT_JOINTS]
ARM = 0.28
LEG = 0.40


def limb(mesh, joints, x, y, rows, sides, close=(False, False), start=0.5):
    """Rings around a straight limb at (x, 0). A row is (height, radius, paint, place on the limb)."""
    def held(k):
        a, b = joints[int(k)], joints[min(int(k) + 1, len(joints) - 1)]
        return a if k == int(k) else [(a, 0.5), (b, 0.5)]
    mesh.rings([((x, h, z), r, r, paint, held(k)) for h, r, paint, k, z in [(*row, 0.0)[:5] for row in rows]], sides, close, start)


def legs(mesh, level, breeches, stocking, boot):
    for x, joints in ((AT[THIGH_L][0], (THIGH_L, SHIN_L, FOOT_L)), (AT[THIGH_R][0], (THIGH_R, SHIN_R, FOOT_R))):
        if level == 2:
            limb(mesh, joints, x, 0, [(0.05, 0.10, boot, 1), (0.86, 0.12, breeches, 0)], 3, start=0)
            continue
        sides = 6 if level == 0 else 4
        if level == 0:
            limb(mesh, joints, x, 0, [(0.44, 0.085, breeches, 1), (0.50, 0.112, breeches, 0.5), (0.84, 0.105, breeches, 0)], sides)
            limb(mesh, joints, x, 0, [(0.08, 0.065, stocking, 1), (0.30, 0.088, stocking, 1), (0.47, 0.075, stocking, 1)], 5)
            mesh.rings([((x, 0.01, 0.05), 0.062, 0.145, boot, joints[2]), ((x, 0.07, 0.045), 0.062, 0.14, boot, joints[2]), ((x, 0.15, -0.01), 0.055, 0.07, boot, joints[2])], 5, (False, True), 0.5)
        else:
            limb(mesh, joints, x, 0, [(0.04, 0.085, boot, 1), (0.50, 0.10, breeches, 0.5), (0.82, 0.10, breeches, 0)], sides)
            mesh.rings([((x, 0.01, 0.05), 0.065, 0.15, boot, joints[2]), ((x, 0.14, 0.0), 0.05, 0.06, boot, joints[2])], 3, start=0)


def arms(mesh, level, sleeve, cuff):
    if level == 2:
        return
    for x, joints in ((AT[UPPER_L][0], (UPPER_L, LOWER_L)), (AT[UPPER_R][0], (UPPER_R, LOWER_R))):
        if level == 0:
            limb(mesh, joints, x, 0, [(0.98, 0.066, sleeve, 1), (1.15, 0.078, sleeve, 0.5), (1.38, 0.095, sleeve, 0), (1.46, 0.06, sleeve, 0)], 5, (False, True))
            limb(mesh, joints, x, 0, [(0.94, 0.088, cuff, 1), (1.04, 0.082, cuff, 1)], 5)
            limb(mesh, joints, x, 0, [(0.87, 0.052, SKIN, 1), (0.95, 0.052, SKIN, 1)], 5, (0.03, False))
        else:
            limb(mesh, joints, x, 0, [(0.86, 0.065, cuff, 1), (1.15, 0.08, sleeve, 0.5), (1.46, 0.09, sleeve, 0)], 4)


def body(mesh, level, coat, skirt, sash, belt=None, long=0.60, sides=0):
    """The coat, its skirt and the sash over the right shoulder."""
    sides = sides or (8, 6, 5)[level]
    if level == 2:
        mesh.rings([((0, long, 0), 0.27, 0.23, skirt, SKIRT), ((0, 1.10, 0), 0.20, 0.16, sash, CHEST), ((0, 1.50, 0), 0.25, 0.15, coat, CHEST)], sides, start=0.5)
        return
    if level == 1:
        mesh.rings([((0, 1.0, 0), 0.19, 0.15, coat, HIPS), ((0, 1.36, 0.01), 0.23, 0.17, coat, CHEST), ((0, 1.52, 0), 0.12, 0.09, coat, CHEST)], sides, start=0.5)
        mesh.rings([((0, long, 0), 0.28, 0.24, skirt, SKIRT), ((0, 1.02, 0), 0.19, 0.155, skirt, HIPS)], sides, start=0.5)
        band(mesh, sash, sides)
        return
    mesh.rings([
        ((0, 0.96, 0), 0.185, 0.15, coat, HIPS),
        ((0, 1.10, 0.01), 0.185, 0.15, coat, [(HIPS, 0.5), (CHEST, 0.5)]),
        ((0, 1.32, 0.02), 0.225, 0.17, coat, CHEST),
        ((0, 1.46, 0), 0.205, 0.13, coat, CHEST),
        ((0, 1.55, 0), 0.085, 0.085, coat, CHEST),
    ], sides, start=0.5)
    mesh.rings([((0, long, 0), 0.29, 0.25, skirt, SKIRT), ((0, 0.82, 0), 0.245, 0.205, skirt, [(SKIRT, 0.6), (HIPS, 0.4)]), ((0, 1.02, 0), 0.19, 0.155, skirt, HIPS)], sides, start=0.5)
    waist = belt or sash
    mesh.rings([((0, 0.97, 0), 0.215, 0.18, waist, HIPS), ((0, 1.07, 0), 0.20, 0.168, waist, HIPS)], sides, start=0.5)
    band(mesh, sash, sides)


def band(mesh, paint, sides):
    """A sash from the right shoulder to the left hip, as a wide belt around the chest."""
    lean = turn(roll=48)
    up = lean[1]
    low, high = (0.02, 1.17, 0.012), (-0.015, 1.31, 0.012)
    rows = [(low, 0.262, 0.202, paint, CHEST), (high, 0.268, 0.203, paint, CHEST)]
    mesh.rings([(add((0, 1.24, 0.012), mul(up, s * 0.065)), rx, rz, p, j) for (_, rx, rz, p, j), s in zip(rows, (-1, 1))], sides, start=0.5, frame=lean)


def head(mesh, level, hair=BROWN):
    if level == 2:
        mesh.rings([((0, 1.48, 0.01), 0.07, 0.08, SKIN, HEAD), ((0, 1.72, 0.01), 0.11, 0.12, SKIN, HEAD)], 3)
        return
    sides = 7 if level == 0 else 5
    if level == 0:
        mesh.rings([((0, 1.50, 0), 0.06, 0.065, SKIN, CHEST), ((0, 1.57, 0.02), 0.075, 0.085, SKIN, HEAD), ((0, 1.66, 0.015), 0.105, 0.12, SKIN, HEAD), ((0, 1.76, 0), 0.10, 0.11, SKIN, HEAD)], sides)
        mesh.rings([((0, 1.53, -0.055), 0.105, 0.08, hair, HEAD), ((0, 1.64, -0.04), 0.122, 0.105, hair, HEAD), ((0, 1.76, -0.01), 0.108, 0.115, hair, HEAD)], 6, start=0.5)
    else:
        mesh.rings([((0, 1.50, 0), 0.07, 0.07, SKIN, HEAD), ((0, 1.74, 0.01), 0.115, 0.12, SKIN, HEAD)], sides)


def plume(mesh, level, paint, at=(0.10, 1.84, -0.02)):
    """A feather that leans back from the hat."""
    x, y, z = at
    if level == 0:
        mesh.rings([((x, y - 0.04, z + 0.10), 0.03, 0.03, paint, HAT), ((x + 0.03, y + 0.10, z + 0.02), 0.065, 0.06, paint, HAT), ((x + 0.05, y + 0.12, z - 0.16), 0.055, 0.075, paint, HAT)], 4, (False, 0.10))
    elif level == 1:
        mesh.rings([((x, y - 0.03, z + 0.10), 0.05, 0.05, paint, HAT), ((x + 0.04, y + 0.12, z - 0.10), 0.07, 0.10, paint, HAT)], 3, (False, True))


def wide_hat(mesh, level, felt, ribbon, brim=0.27):
    """A round hat with a wide brim. Its top is what the camera sees of a man first."""
    if level == 2:
        mesh.rings([((0, 1.70, 0), brim, brim, felt, HAT)], 5, (False, 0.20))
        return
    sides = 9 if level == 0 else 6
    crown = 8 if level == 0 else 4
    mesh.rings([((0, 1.745, 0), brim, brim, felt, HAT), ((0, 1.765, 0), 0.12, 0.12, felt, HAT)], sides)
    if level == 0:
        mesh.rings([((0, 1.74, 0), brim, brim, felt, HAT)], sides, (True, False))
        mesh.rings([((0, 1.755, 0), 0.142, 0.142, ribbon, HAT), ((0, 1.82, 0), 0.132, 0.132, ribbon, HAT)], crown)
        mesh.rings([((0, 1.81, 0), 0.13, 0.13, felt, HAT), ((0, 1.92, 0), 0.105, 0.105, felt, HAT)], crown, (False, 0.02))
    else:
        mesh.rings([((0, 1.75, 0), 0.15, 0.15, ribbon, HAT), ((0, 1.92, 0), 0.11, 0.11, felt, HAT)], crown, (False, True))


def helmet(mesh, level):
    """A morion: a bowl with a comb and a brim that rises in front and behind."""
    if level == 2:
        mesh.rings([((0, 1.68, 0), 0.19, 0.25, STEEL, HAT)], 5, (False, 0.24))
        return
    sides = 9 if level == 0 else 6
    mesh.rings([((0, 1.73, 0), 0.20, 0.27, STEEL, HAT), ((0, 1.76, 0), 0.135, 0.15, STEEL, HAT)], sides)
    mesh.rings([((0, 1.75, 0), 0.137, 0.152, STEEL, HAT), ((0, 1.86, 0), 0.115, 0.13, STEEL, HAT)], sides if level == 0 else 5, (False, 0.07))
    if level == 0:
        mesh.rings([((0, 1.72, 0), 0.20, 0.27, IRON, HAT)], sides, (True, False))
        for x, front in ((0.012, 1), (-0.012, -1)):
            comb = [(x, 1.86, 0.13), (x, 1.86, -0.13), (x, 1.95, -0.08), (x, 1.97, 0.0), (x, 1.95, 0.08)]
            mesh.face(comb if front > 0 else comb[::-1], STEEL, HAT)


def rod(mesh, low, high, radius, paint, sides=4, close=(False, False), tip=None, joint=WEAPON, at=None):
    """A stick along the weapon, in metres from the right hand."""
    x, y, z = at or AT[joint]
    mesh.rings([((x, y + low, z), radius, radius, paint, joint), ((x, y + high, z), tip if tip is not None else radius, tip if tip is not None else radius, paint, joint)], sides, close)


def pike(mesh, level):
    if level == 2:
        rod(mesh, -0.9, 3.5, 0.035, ASH, 3)
        return
    rod(mesh, -0.95, 3.2, 0.024, ASH, 5 if level == 0 else 3)
    x, y, z = AT[WEAPON]
    mesh.rings([((x, y + 3.15, z), 0.03, 0.03, STEEL, WEAPON), ((x, y + 3.28, z), 0.07, 0.03, STEEL, WEAPON)], 4 if level == 0 else 3, (False, 0.32))
    if level == 0:
        mesh.rings([((x, y + 2.95, z), 0.055, 0.055, TEAM, WEAPON), ((x, y + 3.12, z), 0.035, 0.035, TEAM, WEAPON)], 5, (True, False))


def musket(mesh, level):
    x, y, z = AT[WEAPON]
    if level == 2:
        rod(mesh, -0.36, 1.35, 0.055, WOOD, 3, tip=0.03)
        return
    if level == 1:
        mesh.box((-0.03, -0.38, -0.09), (0.03, 0.10, 0.02), WOOD, WEAPON, at=(x, y, z), skip=("+y",))
        rod(mesh, 0.05, 1.10, 0.032, IRON, 3)
        rod(mesh, 1.08, 1.45, 0.022, STEEL, 3, tip=0.004)
        return
    # The butt, the wrist, the long stock below the barrel, the barrel, the lock and the bayonet.
    mesh.rings([((x, y - 0.40, z - 0.055), 0.028, 0.075, WOOD, WEAPON), ((x, y - 0.12, z - 0.02), 0.026, 0.045, WOOD, WEAPON), ((x, y + 0.05, z), 0.028, 0.036, WOOD, WEAPON), ((x, y + 0.85, z + 0.0), 0.024, 0.026, WOOD, WEAPON)], 5, (True, True))
    mesh.rings([((x, y + 0.08, z + 0.028), 0.02, 0.02, IRON, WEAPON), ((x, y + 1.10, z + 0.028), 0.017, 0.017, IRON, WEAPON)], 5, (False, True))
    mesh.box((-0.045, 0.02, 0.0), (-0.02, 0.15, 0.06), STEEL, WEAPON, at=(x, y, z), skip=("+x",))
    mesh.rings([((x + 0.02, y + 1.02, z + 0.02), 0.02, 0.02, STEEL, WEAPON)], 3, (False, 0.46))


def sword(mesh, level):
    x, y, z = AT[WEAPON]
    if level == 2:
        mesh.rings([((x, y - 0.05, z), 0.06, 0.05, STEEL, WEAPON)], 3, (False, 1.05))
        return
    mesh.rings([((x, y + 0.05, z), 0.012, 0.034, STEEL, WEAPON), ((x, y + 0.78, z), 0.010, 0.026, STEEL, WEAPON)], 4, (False, 0.14))
    rod(mesh, -0.09, 0.06, 0.02, LEATHER, 4 if level == 0 else 3, (True, False))
    if level == 0:
        mesh.rings([((x, y + 0.03, z), 0.05, 0.085, GOLD, WEAPON), ((x, y + 0.06, z), 0.045, 0.08, GOLD, WEAPON)], 6, (True, True))


def tools(mesh, level):
    """A hoe: a long handle with an iron blade across its end."""
    x, y, z = AT[WEAPON]
    if level == 2:
        rod(mesh, -0.5, 1.05, 0.04, ASH, 3)
        mesh.face([(x - 0.13, y + 1.05, z), (x + 0.13, y + 1.05, z), (x, y + 0.9, z + 0.3)], IRON, WEAPON)
        return
    rod(mesh, -0.55, 1.0, 0.024, ASH, 5 if level == 0 else 3, (level == 0, level == 0))
    mesh.box((-0.12, 0.90, -0.03), (0.12, 0.94, 0.27), IRON, WEAPON, at=(x, y, z), skip=() if level == 0 else ("-z", "-x", "+x"))


def drum(mesh, level):
    lean = turn(pitch=14)
    at = (0.03, 0.83, 0.36)
    low, high = add(at, mul(lean[1], -0.16)), add(at, mul(lean[1], 0.16))
    if level == 2:
        mesh.rings([(low, 0.19, 0.19, TEAM, HIPS), (high, 0.19, 0.19, WHITE, HIPS)], 3, (False, True), frame=lean)
        return
    sides = 8 if level == 0 else 6
    mesh.rings([(low, 0.195, 0.195, TEAM, HIPS), (high, 0.195, 0.195, TEAM, HIPS)], sides, frame=lean)
    mesh.rings([(add(high, mul(lean[1], 0.018)), 0.205, 0.205, WHITE, HIPS)], sides, (False, 0.005), frame=lean)
    if level == 0:
        for middle in (low, high):
            mesh.rings([(add(middle, mul(lean[1], -0.02)), 0.21, 0.21, GOLD, HIPS), (add(middle, mul(lean[1], 0.02)), 0.21, 0.21, GOLD, HIPS)], sides, frame=lean)
    for x, joint in ((AT[LOWER_L][0], LOWER_L), (AT[LOWER_R][0], LOWER_R)):
        if level == 0:
            # A stick in the fist, square to the arm.
            stick = turn(pitch=70)
            grip = (x, 0.89, 0.0)
            mesh.rings([(add(grip, mul(stick[1], -0.05)), 0.014, 0.014, ASH, joint), (add(grip, mul(stick[1], 0.34)), 0.011, 0.011, ASH, joint)], 3, (False, True), frame=stick)


def pouch(mesh, x, z):
    mesh.box((-0.05, -0.09, -0.08), (0.05, 0.07, 0.08), LEATHER, HIPS, at=(x, 0.93, z), skip=("-y",))


def pikeman(level):
    mesh = Mesh()
    legs(mesh, level, DARK_CLOTH, WHITE, BOOT)
    body(mesh, level, STEEL if level < 2 else IRON, BUFF, TEAM, LEATHER)
    arms(mesh, level, BUFF, TEAM)
    head(mesh, level)
    helmet(mesh, level)
    if level < 2:
        plume(mesh, 1 if level == 1 else 0, TEAM, (0, 1.90, -0.10))
    pike(mesh, level)
    return mesh


def musketeer(level):
    mesh = Mesh()
    legs(mesh, level, BUFF, WHITE, BOOT)
    body(mesh, level, CLOTH, CLOTH, TEAM, LEATHER)
    arms(mesh, level, CLOTH, TEAM)
    head(mesh, level)
    wide_hat(mesh, level, FELT, TEAM)
    if level == 0:
        pouch(mesh, -0.21, -0.06)
    musket(mesh, level)
    return mesh


def officer(level):
    mesh = Mesh()
    coat = Paint(0x3A3D55, 0.25)
    legs(mesh, level, WHITE, BOOT, BOOT)
    body(mesh, level, coat, coat, TEAM, None, 0.56)
    arms(mesh, level, coat, GOLD)
    head(mesh, level)
    wide_hat(mesh, level, Paint(0x4A3524), GOLD, 0.30)
    plume(mesh, level, WHITE)
    sword(mesh, level)
    return mesh


def drummer(level):
    mesh = Mesh()
    legs(mesh, level, WHITE, WHITE, BOOT)
    body(mesh, level, CLOTH, CLOTH, WHITE if level < 2 else CLOTH, LEATHER, sides=4 if level == 2 else 0)
    arms(mesh, level, CLOTH, WHITE)
    head(mesh, level)
    wide_hat(mesh, level, FELT, WHITE, 0.24)
    drum(mesh, level)
    return mesh


def peasant(level):
    mesh = Mesh()
    legs(mesh, level, BROWN, LINEN, LEATHER)
    body(mesh, level, LINEN, LINEN, BROWN if level < 2 else TEAM, TEAM, 0.66)
    arms(mesh, level, LINEN, SKIN)
    head(mesh, level)
    wide_hat(mesh, level, STRAW, TEAM, 0.29)
    tools(mesh, level)
    return mesh


# ---- The clips of people on foot


def reach(start, goal, a, b, bend):
    """The turns of two bones of the lengths `a` and `b` from `start` to `goal`, that point down at rest.
    The middle goes toward `bend`. A goal too far away is approached."""
    way = sub(goal, start)
    far = min(max(math.sqrt(dot(way, way)), abs(a - b) + 0.01), a + b - 0.002)
    ahead = unit(way)
    side = unit(sub(bend, mul(ahead, dot(bend, ahead))))
    k = (a * a + far * far - b * b) / (2 * far)
    middle = add(add(start, mul(ahead, k)), mul(side, math.sqrt(max(a * a - k * k, 0))))
    end = add(start, mul(ahead, far))
    return along(sub(start, middle), side), along(sub(middle, end), side), middle, end


def stand_pose():
    """What a pose of a clip changes. Feet are (place of the ankle, pitch). The left hand holds the
    weapon `left` metres from the right one, or is at `hand_l`, and the right one is at `hand_r` when it leaves
    the weapon."""
    return {
        "hips": (0, 0.94, 0), "hips_turn": STILL, "chest": STILL, "head": STILL, "skirt": 0.0,
        "foot_l": ((0.12, 0.10, 0.03), 0), "foot_r": ((-0.12, 0.10, -0.03), 0),
        "grip": (-0.34, 0.97, 0.12), "up": (0.03, 1, 0.03), "front": (0, 0, 1),
        "left": None, "hand_l": (0.33, 0.93, 0.05), "hand_r": None, "hat": None, "bend_l": (0.5, 0, -1), "bend_r": (-0.5, 0, -1),
    }


def solve(p):
    """The turn and place of each joint of a pose, in the space of the model."""
    out = [None] * 16
    hips, ht = p["hips"], p["hips_turn"]

    def on(parent, joint, own):
        m, at = out[parent]
        out[joint] = (times(m, own), add(at, apply(m, sub(AT[joint], AT[parent]))))

    out[HIPS] = (ht, hips)
    on(HIPS, CHEST, p["chest"])
    on(CHEST, HEAD, p["head"])
    on(HEAD, HAT, STILL)
    if p["hat"]:
        out[HAT] = p["hat"]
    on(HIPS, SKIRT, turn(pitch=p["skirt"]))
    weapon = along(p["up"], p["front"])
    out[WEAPON] = (weapon, p["grip"])
    for thigh, shin, foot, (goal, pitch) in ((THIGH_L, SHIN_L, FOOT_L, p["foot_l"]), (THIGH_R, SHIN_R, FOOT_R, p["foot_r"])):
        start = add(hips, apply(ht, sub(AT[thigh], AT[HIPS])))
        a, b, middle, end = reach(start, goal, LEG, LEG, apply(ht, (0, 0.1, 1)))
        heading = apply(ht, (0, 0, 1))
        flat = along((0, 1, 0), (heading[0], 0.0001, heading[2]))
        out[thigh], out[shin], out[foot] = (a, start), (b, middle), (times(flat, turn(pitch=pitch)) if p.get("flat", True) else times(b, turn(pitch=pitch)), end)
    left = p["hand_l"] if p["left"] is None else add(p["grip"], mul(weapon[1], p["left"]))
    right = p["hand_r"] or p["grip"]
    chest, at = out[CHEST]
    for upper, lower, goal, bend in ((UPPER_L, LOWER_L, left, p["bend_l"]), (UPPER_R, LOWER_R, right, p["bend_r"])):
        start = add(at, apply(chest, sub(AT[upper], AT[CHEST])))
        a, b, middle, _ = reach(start, goal, ARM, ARM, bend)
        # The rest pose looks along the inside of the elbow.
        flip = turn(yaw=180)
        out[upper], out[lower] = (times(a, flip), start), (times(b, flip), middle)
    return out


def clip(name, seconds, pose, joints, solver, loops=False):
    """Samples `pose(part of the clip)`, relative to the parents."""
    count = max(round(seconds * RATE), 1)
    stamps = [seconds * i / count for i in range(count + 1)]
    tracks = {i: [] for i in range(len(joints))}
    for i in range(count + 1):
        places = solver(pose(0 if loops and i == count else i / count))
        for joint, (_, parent, _) in enumerate(joints):
            m, at = places[joint]
            if parent is not None:
                pm, pat = places[parent]
                m, at = times(back(pm), m), apply(back(pm), sub(at, pat))
            tracks[joint].append((m, at))
    return (name + ("_loop" if loops else ""), stamps, tracks)


def wave(t, shift=0.0):
    return math.sin(2 * math.pi * (t + shift))


def ease(t):
    t = min(max(t, 0), 1)
    return t * t * (3 - 2 * t)


def keys(t, *rows):
    """The value at `t` between rows of (time, value), with soft starts and ends. A value is a number or a tuple."""
    for (t0, a), (t1, b) in zip(rows, rows[1:]):
        if t <= t1:
            k = ease((t - t0) / (t1 - t0)) if t1 > t0 else 1
            return mix(a, b, k) if isinstance(a, tuple) else a + (b - a) * k
    return rows[-1][1]


def step(t, long, high, stance, x):
    """An ankle of a walk: on the ground for `stance` of the time, then forward through the air."""
    t %= 1
    if t < stance:
        k = t / stance
        return ((x, 0.10 + 0.05 * max(k - 0.75, 0) * 4, long * (1 - 2 * k)), 25 * max(k - 0.75, 0) * 4 - 12 * max(0.2 - k, 0) * 5)
    k = (t - stance) / (1 - stance)
    return ((x, 0.10 + high * math.sin(math.pi * k) + 0.05 * (1 - k), long * (2 * ease(k) - 1)), 40 * (1 - k) * math.sin(math.pi * min(k + 0.3, 1)) - 12 * k)


def standing(t):
    p = stand_pose()
    p["hips"] = (0.012 * wave(t), 0.935 + 0.003 * wave(2 * t), 0)
    p["chest"] = turn(pitch=1.2 * wave(2 * t), roll=-1.0 * wave(t))
    p["head"] = turn(yaw=14 * wave(t, 0.1))
    return p


def walking(t):
    p = stand_pose()
    p["foot_l"], p["foot_r"] = step(t, 0.34, 0.12, 0.58, 0.10), step(t + 0.5, 0.34, 0.12, 0.58, -0.10)
    p["hips"] = (0.02 * wave(t, 0.05), 0.90 + 0.02 * wave(2 * t, 0.45), 0)
    p["hips_turn"] = turn(yaw=-7 * wave(t, 0.25), pitch=2)
    p["chest"] = turn(yaw=13 * wave(t, 0.25), pitch=2)
    p["head"] = turn(yaw=-6 * wave(t, 0.25))
    p["skirt"] = 5 * wave(2 * t)
    p["grip"] = (-0.27, 1.12 + 0.02 * wave(2 * t, 0.45), 0.26)
    p["up"] = (-0.10, 1, -0.42)
    p["hand_l"] = (0.33, 0.93 + 0.03 * abs(wave(t, 0.25)), -0.26 * wave(t, 0.25))
    return p


def charge(p, y=1.08, z=0.20):
    p["grip"], p["up"], p["front"], p["left"] = (-0.20, y, z), (0.14, 0.10, 1), (0, 1, 0), 0.38
    p["chest"] = turn(yaw=-24, pitch=10)
    p["head"] = turn(yaw=22, pitch=-6)
    p["bend_r"], p["bend_l"] = (-1, -0.3, -0.6), (0.6, -1, 0)
    return p


def running(t):
    p = charge(stand_pose())
    p["foot_l"], p["foot_r"] = step(t, 0.42, 0.26, 0.40, 0.09), step(t + 0.5, 0.42, 0.26, 0.40, -0.09)
    bob = 0.035 * wave(2 * t, 0.35)
    p["hips"] = (0, 0.89 + bob, 0)
    p["hips_turn"] = turn(yaw=-9 * wave(t, 0.25), pitch=9)
    p["skirt"] = 12 + 9 * wave(2 * t)
    p["grip"] = add(p["grip"], (0, bob, 0.03 * wave(2 * t)))
    return p


def aiming(t):
    p = stand_pose()
    p["foot_l"], p["foot_r"] = ((0.10, 0.10, 0.24), 0), ((-0.16, 0.10, -0.22), 0)
    p["hips"], p["hips_turn"] = (0, 0.90, 0), turn(yaw=-22)
    p["chest"], p["head"] = turn(yaw=-20, pitch=3, roll=0), turn(yaw=36, roll=-12, pitch=6)
    sway = 0.006 * wave(t)
    p["grip"], p["up"], p["front"], p["left"] = (-0.13, 1.43 + sway, 0.29), (0.05, 0.01 + sway, 1), (0, 1, 0), 0.40
    p["bend_r"], p["bend_l"] = (-1, -0.45, 0), (0.3, -1, 0)
    return p


def firing(t):
    p = aiming(0)
    kick = keys(t, (0, 0.0), (0.12, 1.0), (0.6, 0.0), (1, 0.0))
    p["grip"] = add(p["grip"], (0, 0.03 * kick, -0.10 * kick))
    p["up"] = add(p["up"], (0, 0.16 * kick, 0))
    p["chest"] = times(p["chest"], turn(pitch=-9 * kick))
    p["hips"] = add(p["hips"], (0, 0, -0.04 * kick))
    return p


def reloading(t):
    a, p = aiming(0), aiming(0)
    k = keys(t, (0, 0.0), (0.10, 1.0), (0.88, 1.0), (1, 0.0))
    p["grip"], p["up"] = mix(a["grip"], (-0.02, 0.72, 0.36), k), mix(a["up"], (0.10, 1, -0.10), k)
    p["front"] = mix(a["front"], (0, 0, 1), k) if k < 1 else (0, 0, 1)
    p["left"] = 0.40 - 0.08 * k
    p["chest"] = turn(yaw=-20 + 14 * k, pitch=3 + 5 * k)
    p["head"] = turn(yaw=36 - 28 * k, roll=-12 + 12 * k, pitch=6 + 12 * k)
    up = unit(p["up"])
    muzzle = add(p["grip"], mul(up, 0.98))
    hip, lock = (-0.30, 0.96, -0.02), add(p["grip"], mul(up, 0.05))
    down = add(p["grip"], mul(up, 0.70))
    if 0.10 < t < 0.88:
        p["hand_r"] = keys(t, (0.10, p["grip"]), (0.20, hip), (0.30, lock), (0.38, hip), (0.48, muzzle), (0.56, down), (0.62, muzzle), (0.69, down), (0.76, muzzle), (0.88, p["grip"]))
        p["bend_r"] = (-1, -0.2, 0.1)
    return p


def striking(t):
    p = charge(stand_pose())
    push = keys(t, (0, 0.0), (0.28, -1.0), (0.48, 1.6), (0.62, 1.5), (1, 0.0))
    p["grip"] = add(p["grip"], (0.02 * push, 0.08 * max(push, 0), 0.17 * push))
    p["hips"] = (0, 0.87 - 0.04 * max(push, 0), 0.07 * push)
    p["hips_turn"] = turn(yaw=-14 + 9 * push)
    p["chest"] = turn(yaw=-20 + 12 * push, pitch=10 + 5 * push)
    p["head"] = turn(yaw=30 - 18 * push)
    p["foot_l"] = ((0.10, 0.10 + 0.10 * max(0, math.sin(math.pi * min(max((t - 0.28) / 0.2, 0), 1))), keys(t, (0, 0.20), (0.28, 0.16), (0.48, 0.42), (0.7, 0.42), (1, 0.20))), 0)
    p["foot_r"] = ((-0.15, 0.10, -0.24), 0)
    p["skirt"] = 5 * push
    return p


def falling(t):
    """A hit in the chest, a step back, and down on the back. The weapon and the hat fall beside the body."""
    p = stand_pose()
    down = keys(t, (0, 0.0), (0.18, 0.05), (0.62, 1.0), (1, 1.0))
    bounce = 0.03 * max(0, math.sin(math.pi * min(max((t - 0.62) / 0.2, 0), 1)))
    p["hips"] = (0.0, 0.93 - 0.79 * down + bounce, -0.10 * keys(t, (0, 0.0), (0.2, 1.0), (1, 1.0)) - 0.12 * down)
    p["hips_turn"] = turn(pitch=-86 * down, yaw=0)
    p["chest"] = turn(pitch=keys(t, (0, 0.0), (0.12, -18.0), (0.62, 8.0), (0.75, -3.0), (1, 0.0)), yaw=10 * down)
    p["head"] = turn(pitch=keys(t, (0, 0.0), (0.1, 20.0), (0.62, 16.0), (0.8, -4.0), (1, -2.0)), yaw=32 * down)
    p["foot_l"] = (mix((0.12, 0.10, 0.03), (0.26, 0.09, 0.52), down), keys(t, (0, 0.0), (0.62, -60.0), (1, -65.0)))
    p["foot_r"] = (mix((-0.12, 0.10, -0.03), (-0.20, 0.09, 0.66), down), keys(t, (0, 0.0), (0.62, -60.0), (1, -65.0)))
    p["skirt"] = 0
    drop = keys(t, (0, 0.0), (0.15, 0.0), (0.58, 1.0), (1, 1.0))
    p["grip"] = mix((-0.34, 0.97, 0.12), (-0.62, 0.05, -0.10), drop)
    p["up"] = mix((0.03, 1, 0.03), (-0.42, 0.012, 1), drop)
    p["front"] = mix((0, 0, 1), (0.2, 1, 0), drop)
    away = keys(t, (0, 0.0), (0.12, 0.0), (0.7, 1.0), (1, 1.0))
    if t > 0.12:
        p["hand_r"] = mix((-0.34, 0.97, 0.12), (-0.62, 0.08, -0.62), away)
    p["hand_l"] = mix((0.33, 0.93, 0.05), (0.66, 0.08, -0.78), away)
    if t > 0.10:
        fly = min((t - 0.10) / 0.6, 1)
        p["hat"] = (turn(pitch=-160 * ease(fly), roll=14 * fly), (0.42 * fly, 1.74 + 0.9 * fly - 2.5 * fly * fly, -0.05 - 1.35 * fly))
    return p


def working(t):
    p = stand_pose()
    swing = keys(t, (0, 0.0), (0.42, 1.0), (0.62, -0.05), (0.72, 0.0), (1, 0.0))
    p["foot_l"], p["foot_r"] = ((0.13, 0.10, 0.20), 0), ((-0.15, 0.10, -0.14), 0)
    p["hips"] = (0, 0.87 + 0.04 * swing, -0.02)
    p["hips_turn"] = turn(yaw=-8)
    p["chest"] = turn(pitch=26 - 34 * swing, yaw=-6)
    p["head"] = turn(pitch=12 + 6 * swing)
    p["grip"] = mix((-0.06, 0.92, 0.52), (-0.10, 1.62, 0.16), swing)
    a = math.radians(-62 + 160 * swing)
    p["up"], p["front"] = (0.02, math.sin(a), math.cos(a)), (0, -math.cos(a), math.sin(a))
    p["left"] = -0.32
    p["bend_l"], p["bend_r"] = (1, -0.4, 0), (-1, -0.4, 0)
    return p


def beating(p, t):
    for hand, x, shift in (("hand_l", 0.13, 0.0), ("hand_r", -0.10, 0.5)):
        lift = max(0, wave(t, shift)) ** 1.5
        p[hand] = (x + 0.05 * lift * (1 if x > 0 else -1), 1.09 + 0.20 * lift, 0.21)
    p["bend_l"], p["bend_r"] = (1, -0.3, -0.3), (-1, -0.3, -0.3)
    p["grip"], p["up"] = (-0.36, 0.90, -0.05), (0, 1, -0.6)
    return p


def drumming(t):
    p = standing(0)
    p["hips"] = (0, 0.93 + 0.008 * wave(2 * t), 0)
    p["head"] = turn(pitch=4 * wave(2 * t))
    return beating(p, 2 * t)


def marching(t):
    p = walking(t)
    p["chest"] = turn(yaw=3 * wave(t, 0.25))
    p["hips_turn"] = turn(yaw=-3 * wave(t, 0.25))
    return beating(p, 2 * t)


FOOT_CLIPS = [
    ("stand", 3.0, standing, True), ("walk", 1.0, walking, True), ("run", 0.65, running, True), ("aim", 1.6, aiming, True),
    ("fire", 0.7, firing, False), ("reload", 4.0, reloading, False), ("strike", 0.9, striking, False), ("fall", 1.3, falling, False),
    ("work", 1.3, working, True), ("drum", 1.0, drumming, True), ("march", 1.0, marching, True),
]

# ---- A rider with his horse

BODY, NECK, SKULL, TAIL, FORE_L, KNEE_L, FORE_R, KNEE_R, HIND_L, HOCK_L, HIND_R, HOCK_R, RIDER, FACE, SWORD_ARM, REIN_ARM = range(16)
HORSE_JOINTS = [
    ("body", None, (0, 1.15, 0)),
    ("neck", BODY, (0, 1.32, 0.55)),
    ("skull", NECK, (0, 1.88, 0.95)),
    ("tail", BODY, (0, 1.38, -0.75)),
    ("fore_l", BODY, (0.17, 1.02, 0.52)),
    ("knee_l", FORE_L, (0.17, 0.52, 0.52)),
    ("fore_r", BODY, (-0.17, 1.02, 0.52)),
    ("knee_r", FORE_R, (-0.17, 0.52, 0.52)),
    ("hind_l", BODY, (0.18, 1.08, -0.58)),
    ("hock_l", HIND_L, (0.18, 0.55, -0.62)),
    ("hind_r", BODY, (-0.18, 1.08, -0.58)),
    ("hock_r", HIND_R, (-0.18, 0.55, -0.62)),
    ("rider", BODY, (0, 1.52, -0.05)),
    ("face", RIDER, (0, 2.10, -0.05)),
    ("sword_arm", RIDER, (-0.25, 2.00, -0.05)),
    ("rein_arm", RIDER, (0.25, 2.00, -0.05)),
]
HORSE_AT = [at for _, _, at in HORSE_JOINTS]


def horse(mesh, level):
    # Along z, from the tail to the breast.
    lies = along((0, 0, 1), (0, 1, 0))
    if level == 2:
        mesh.rings([((0, 1.16, -0.85), 0.24, 0.24, HIDE, BODY), ((0, 1.16, 0.75), 0.25, 0.27, HIDE, BODY)], 4, (True, False), 0.5, lies)
        neck = along((0, 0.8, 0.6), (0, -0.6, 0.8))
        mesh.rings([((0, 1.22, 0.55), 0.14, 0.24, MANE, NECK), ((0, 1.92, 0.98), 0.09, 0.15, HIDE, NECK)], 3, (False, 0.12), 0.5, neck)
        for joint in (FORE_L, FORE_R, HIND_L, HIND_R):
            x, y, z = HORSE_AT[joint]
            mesh.triangles += [tuple(mesh.point(p, (1 if x > 0 else -1, 0, 0), HIDE_LOW, joint) for p in corners) for corners in (
                ((x + 0.06, 1.0, z + 0.13), (x + 0.06, 1.0, z - 0.13), (x, 0.0, z)) if x > 0 else ((x - 0.06, 1.0, z - 0.13), (x - 0.06, 1.0, z + 0.13), (x, 0.0, z)),
                ((x - 0.06, 1.0, z - 0.13), (x - 0.06, 1.0, z + 0.13), (x, 0.0, z)) if x > 0 else ((x + 0.06, 1.0, z + 0.13), (x + 0.06, 1.0, z - 0.13), (x, 0.0, z)),
            )]
        return
    sides = 7 if level == 0 else 5
    trunk = [(-0.90, 1.24, 0.10, 0.12), (-0.74, 1.20, 0.25, 0.27), (-0.25, 1.13, 0.26, 0.28), (0.25, 1.13, 0.25, 0.28), (0.62, 1.20, 0.23, 0.29), (0.82, 1.24, 0.11, 0.14)]
    if level == 1:
        trunk = [trunk[0], trunk[1], trunk[4]]
    mesh.rings([((0, y, z), rx, rz, HIDE, BODY) for z, y, rx, rz in trunk], sides, (True, True) if level == 0 else (False, True), 0.5, lies)
    neck = along((0, 0.8, 0.6), (0, -0.6, 0.8))
    rows = [((0, 1.28, 0.56), 0.15, 0.26, HIDE, BODY), ((0, 1.62, 0.80), 0.115, 0.18, HIDE, NECK), ((0, 1.96, 0.98), 0.08, 0.12, HIDE, NECK)]
    mesh.rings(rows if level == 0 else [rows[0], rows[2]], 5 if level == 0 else 4, (False, level == 0), 0.5, neck)
    face = along((0, -0.62, 0.78), (0, 0.78, 0.62))
    rows = [((0, 1.97, 0.93), 0.085, 0.12, HIDE, SKULL), ((0, 1.86, 1.14), 0.075, 0.095, HIDE, SKULL), ((0, 1.68, 1.36), 0.055, 0.06, HIDE_LOW, SKULL)]
    mesh.rings(rows if level == 0 else [rows[0], rows[2]], 5 if level == 0 else 3, (True, True) if level == 0 else (False, True), 0.5, face)
    if level == 0:
        for x in (-0.05, 0.05):
            mesh.rings([((x, 2.02, 0.95), 0.03, 0.03, HIDE, SKULL)], 3, (False, 0.14))
    # The mane as a ridge.
    ridge = [((0, 1.44, 0.44), 0.035, 0.09, MANE, BODY), ((0, 1.78, 0.68), 0.045, 0.12, MANE, NECK), ((0, 2.08, 0.92), 0.03, 0.08, MANE, NECK)]
    mesh.rings(ridge if level == 0 else [ridge[0], ridge[2]], 3, (False, level == 0), 0, neck)
    fall = along((0, -1, -0.35), (0, -0.35, 1))
    mesh.rings([((0, 1.36, -0.84), 0.04, 0.04, MANE, TAIL), ((0, 1.10, -1.00), 0.09, 0.08, MANE, TAIL)], 4 if level == 0 else 3, (False, 0.45), 0, fall)
    for upper, lower in ((FORE_L, KNEE_L), (FORE_R, KNEE_R), (HIND_L, HOCK_L), (HIND_R, HOCK_R)):
        (x, y, z), (_, k, kz) = HORSE_AT[upper], HORSE_AT[lower]
        thick = 0.13 if upper in (HIND_L, HIND_R) else 0.10
        if level == 0:
            mesh.rings([((x, 0.10, kz + 0.01), 0.04, 0.045, HIDE_LOW, lower), ((x, k, kz), 0.055, 0.065, HIDE_LOW, [(lower, 0.5), (upper, 0.5)]), ((x, y + 0.08, z), thick * 0.8, thick * 1.35, HIDE, upper)], 4)
            mesh.rings([((x, 0.0, kz + 0.03), 0.065, 0.075, MANE, lower), ((x, 0.12, kz + 0.01), 0.045, 0.05, MANE, lower)], 4)
        else:
            mesh.rings([((x, 0.0, kz + 0.02), 0.06, 0.07, MANE, lower), ((x, k, kz), 0.055, 0.065, HIDE_LOW, [(lower, 0.5), (upper, 0.5)]), ((x, y + 0.05, z), thick * 0.8, thick * 1.35, HIDE, upper)], 3)


def saddle_cloth(mesh, level):
    """The largest sign of the team on a rider."""
    lies = along((0, 0, 1), (0, 1, 0))
    if level == 2:
        return
    sides = 9 if level == 0 else 6
    first = len(mesh.triangles)
    mesh.rings([((0, 1.14, -0.52), 0.285, 0.30, TEAM, BODY), ((0, 1.14, 0.20), 0.285, 0.30, TEAM, BODY)], sides, (False, False), 0.5, lies)
    # Open below the belly.
    mesh.triangles[first:] = [t for t in mesh.triangles[first:] if sum(mesh.points[i][0][1] for i in t) / 3 > 0.98]


def rider_body(mesh, level):
    x, y, z = 0, 1.52, -0.05
    coat = CLOTH
    if level == 2:
        mesh.rings([((0, 1.40, z), 0.36, 0.42, TEAM, RIDER), ((0, 2.08, z), 0.25, 0.16, coat, RIDER)], 4, (False, True), 0.5)
        mesh.rings([((0, 2.26, z), 0.29, 0.29, FELT, FACE)], 4, (False, 0.22))
        return
    sides = 7 if level == 0 else 4
    rows = [((0, 1.46, z), 0.24, 0.25, coat, BODY), ((0, 1.62, z), 0.19, 0.155, coat, RIDER), ((0, 1.90, z + 0.02), 0.225, 0.17, coat, RIDER), ((0, 2.03, z), 0.205, 0.13, coat, RIDER), ((0, 2.12, z), 0.085, 0.085, coat, RIDER)]
    mesh.rings(rows if level == 0 else [rows[0], rows[2], rows[4]], sides, start=0.5)
    if level == 0:
        lean = turn(roll=48)
        mesh.rings([(add((0, 1.80, z + 0.01), mul(lean[1], s * 0.065)), 0.265, 0.203, TEAM, RIDER) for s in (-1, 1)], sides, start=0.5, frame=lean)
    for side in (1, -1):
        # The leg lies along the horse and does not move on its own.
        hip, knee, foot = (side * 0.14, 1.48, z), (side * 0.36, 1.22, 0.24), (side * 0.36, 0.80, 0.08)
        thigh, shin = along(sub(hip, knee), (0, 0, 1)), along(sub(knee, foot), (0, 0, 1))
        if level == 0:
            mesh.rings([(knee, 0.09, 0.09, BUFF, BODY), (hip, 0.12, 0.12, BUFF, BODY)], 5, (True, False), 0.5, thigh)
            mesh.rings([(foot, 0.055, 0.06, BOOT, BODY), (add(knee, (0, 0.03, 0)), 0.095, 0.10, BOOT, BODY)], 5, (False, False), 0.5, shin)
            mesh.rings([((side * 0.36, 0.74, 0.14), 0.05, 0.13, BOOT, BODY), ((side * 0.36, 0.83, 0.10), 0.045, 0.07, BOOT, BODY)], 4)
        else:
            mesh.rings([(foot, 0.07, 0.10, BOOT, BODY), (add(knee, (0, 0.05, 0)), 0.09, 0.12, BOOT, BODY)], 3, (False, True), 0.5, shin)
    if level == 0:
        mesh.rings([((0, 2.08, z), 0.06, 0.065, SKIN, RIDER), ((0, 2.15, z + 0.02), 0.075, 0.085, SKIN, FACE), ((0, 2.24, z + 0.015), 0.105, 0.12, SKIN, FACE), ((0, 2.32, z), 0.10, 0.11, SKIN, FACE)], 5)
        mesh.rings([((0, 2.325, z), 0.28, 0.28, FELT, FACE), ((0, 2.345, z), 0.12, 0.12, FELT, FACE)], 9)
        mesh.rings([((0, 2.32, z), 0.28, 0.28, FELT, FACE)], 9, (True, False))
        mesh.rings([((0, 2.335, z), 0.142, 0.142, TEAM, FACE), ((0, 2.40, z), 0.132, 0.132, TEAM, FACE)], 6)
        mesh.rings([((0, 2.39, z), 0.13, 0.13, FELT, FACE), ((0, 2.49, z), 0.105, 0.105, FELT, FACE)], 6, (False, 0.02))
        mesh.rings([((0.1, 2.38, z + 0.08), 0.03, 0.03, WHITE, FACE), ((0.13, 2.52, z), 0.065, 0.06, WHITE, FACE), ((0.15, 2.54, z - 0.18), 0.055, 0.075, WHITE, FACE)], 3, (False, 0.10))
    else:
        mesh.rings([((0, 2.10, z), 0.07, 0.07, SKIN, FACE), ((0, 2.32, z), 0.11, 0.12, SKIN, FACE)], 3)
        mesh.rings([((0, 2.30, z), 0.29, 0.29, FELT, FACE)], 6, (False, 0.22))
    for joint, side in ((SWORD_ARM, -1), (REIN_ARM, 1)):
        ax, ay, az = HORSE_AT[joint]
        # The right arm is bent up with the sword. The left one holds the reins.
        elbow = (ax + side * 0.06, ay - 0.26, az + 0.03) if side < 0 else (ax + 0.03, ay - 0.27, az + 0.06)
        hand = (ax - 0.08, ay - 0.20, az + 0.29) if side < 0 else (0.10, 1.66, az + 0.30)
        shoulder = (ax, ay + 0.03, az)
        up, low = along(sub(shoulder, elbow), (0, 0, 1)), along(sub(elbow, hand), (0, 1, 0.1))
        n = 4 if level == 0 else 3
        mesh.rings([(elbow, 0.078, 0.078, coat, joint), (shoulder, 0.095, 0.095, coat, joint)], n, (False, True), 0.5, up)
        mesh.rings([(hand, 0.065, 0.065, TEAM, joint), (elbow, 0.078, 0.078, coat, joint)], n, (level == 0, False), 0.5, low)
        if side < 0:
            blade = unit((-0.10, 1, -0.10))
            frame = along(blade, (0, 0, 1))
            if level == 0:
                mesh.rings([(add(hand, mul(blade, 0.03)), 0.05, 0.075, GOLD, joint), (add(hand, mul(blade, 0.06)), 0.045, 0.07, GOLD, joint)], 4, (True, True), 0, frame)
                mesh.rings([(hand, 0.012, 0.034, STEEL, joint), (add(hand, mul(blade, 0.75)), 0.010, 0.032, STEEL, joint)], 4, (False, 0.16), 0, frame)
            else:
                mesh.rings([(hand, 0.03, 0.045, STEEL, joint)], 3, (False, 0.95), 0, frame)


def rider(level):
    mesh = Mesh()
    horse(mesh, level)
    saddle_cloth(mesh, level)
    rider_body(mesh, level)
    if level == 2:
        x, y, z = HORSE_AT[SWORD_ARM]
        mesh.rings([((x - 0.08, y - 0.20, z + 0.29), 0.04, 0.05, STEEL, SWORD_ARM)], 3, (False, 0.98))
    return mesh


def horse_pose():
    return {
        "body": ((0, 1.15, 0), STILL), "neck": 0.0, "skull": 0.0, "tail": 0.0, "tail_side": 0.0, "rider": STILL, "face": STILL, "sword": STILL, "rein": 0.0,
        # The angle of the upper and of the lower half of each leg. More than 0 goes forward.
        "legs": [(0.0, 0.0)] * 4,
    }


def solve_horse(p):
    out = [None] * 16
    at, m = p["body"]
    out[BODY] = (m, at)

    def on(parent, joint, own):
        pm, pat = out[parent]
        out[joint] = (times(pm, own), add(pat, apply(pm, sub(HORSE_AT[joint], HORSE_AT[parent]))))

    on(BODY, NECK, turn(pitch=p["neck"]))
    on(NECK, SKULL, turn(pitch=p["skull"]))
    on(BODY, TAIL, turn(pitch=p["tail"], roll=p["tail_side"]))
    for (upper, lower), (a, b) in zip(((FORE_L, KNEE_L), (FORE_R, KNEE_R), (HIND_L, HOCK_L), (HIND_R, HOCK_R)), p["legs"]):
        on(BODY, upper, turn(pitch=-a))
        on(upper, lower, turn(pitch=-b))
    on(BODY, RIDER, p["rider"])
    on(RIDER, FACE, p["face"])
    on(RIDER, SWORD_ARM, p["sword"])
    on(RIDER, REIN_ARM, turn(pitch=p["rein"]))
    return out


def horse_standing(t):
    p = horse_pose()
    p["neck"], p["skull"] = 5 + 5 * wave(t), 3 * wave(t, 0.2)
    p["tail_side"] = 14 * wave(2 * t)
    p["face"] = turn(yaw=16 * wave(t))
    p["rider"] = turn(pitch=1.5 * wave(t))
    return p


def stride(t, wide, lift, stance):
    """A leg of a horse: straight on the ground, bent on its way forward."""
    t %= 1
    if t < stance:
        return (wide * (1 - 2 * t / stance), 0.0)
    k = (t - stance) / (1 - stance)
    return (wide * (2 * ease(k) - 1) + 0.35 * lift * math.sin(math.pi * k), -lift * math.sin(math.pi * k))


def horse_walking(t):
    p = horse_pose()
    p["legs"] = [stride(t + s, 21, 45, 0.62) for s in (0.25, 0.75, 0.0, 0.5)]
    p["body"] = ((0, 1.15 + 0.012 * wave(2 * t), 0), turn(pitch=1.0 * wave(2 * t), roll=1.2 * wave(t)))
    p["neck"], p["tail_side"] = 5 * wave(2 * t, 0.3), 8 * wave(t)
    p["rider"] = turn(pitch=2 * wave(2 * t, 0.5), roll=-1.5 * wave(t))
    return p


def horse_running(t):
    p = horse_pose()
    p["legs"] = [stride(t + s, 40, 75, 0.36) for s in (0.45, 0.60, 0.0, 0.12)]
    p["body"] = ((0, 1.17 + 0.07 * wave(t, 0.1), 0), turn(pitch=6 * wave(t, 0.35)))
    p["neck"], p["skull"], p["tail"] = 14 + 8 * wave(t, 0.7), -8, 40 + 8 * wave(t)
    p["rider"] = turn(pitch=20 - 5 * wave(t, 0.35))
    p["sword"] = turn(pitch=38 + 4 * wave(t))
    return p


def horse_striking(t):
    p = horse_pose()
    p["neck"] = -8
    p["body"] = ((0, 1.15, 0), turn(pitch=-3 * math.sin(math.pi * t)))
    swing = keys(t, (0, 0.0), (0.35, -45.0), (0.58, 105.0), (0.7, 100.0), (1, 0.0))
    p["sword"] = turn(pitch=swing, roll=-12 * math.sin(math.pi * t))
    p["rider"] = turn(pitch=swing * 0.16, yaw=-swing * 0.16)
    return p


def horse_falling(t):
    """Horse and man go down on the left side."""
    p = horse_pose()
    down = keys(t, (0, 0.0), (0.2, 0.08), (0.7, 1.0), (1, 1.0))
    p["body"] = ((-0.35 * down, 1.15 - 0.87 * down, 0), turn(roll=-84 * down, pitch=5 * math.sin(math.pi * down)))
    p["neck"], p["skull"] = keys(t, (0, 0.0), (0.2, -20.0), (0.75, 34.0), (1, 30.0)), 6 * down
    p["legs"] = [mix((0.0, 0.0), goal, down) for goal in ((36.0, -50.0), (16.0, -22.0), (-6.0, 8.0), (-22.0, -14.0))]
    p["rider"], p["face"] = turn(roll=-14 * down, pitch=-24 * down), turn(roll=-14 * down)
    p["sword"], p["rein"] = turn(pitch=50 * down, roll=-20 * down), -40 * down
    p["tail"] = 10 * down
    return p


HORSE_CLIPS = [
    ("stand", 3.0, horse_standing, True), ("walk", 1.1, horse_walking, True), ("run", 0.55, horse_running, True),
    ("strike", 0.9, horse_striking, False), ("fall", 1.4, horse_falling, False),
]


def write(path, joints, figures, clips, solver):
    meshes = []
    for name, build in figures:
        for level, limit in enumerate(LIMITS):
            mesh = build(level)
            count = len(mesh.triangles)
            print(f"{name} level {level}: {count} triangles, {len(mesh.points)} vertices")
            if count > limit:
                sys.exit(f"{name} has more than {limit} triangles at level {level}")
            meshes.append((name + (f"_lod{level}" if level else ""), mesh, ERRORS[level]))
    save(os.path.normpath(os.path.join(ART, path)), joints, meshes, [clip(name, seconds, pose, joints, solver, loops) for name, seconds, pose, loops in clips])


if __name__ == "__main__":
    write("foot/foot.glb", FOOT_JOINTS, [("pikeman", pikeman), ("musketeer", musketeer), ("officer", officer), ("drummer", drummer), ("peasant", peasant)], FOOT_CLIPS, solve)
    write("horse/horse.glb", HORSE_JOINTS, [("rider", rider)], HORSE_CLIPS, solve_horse)
