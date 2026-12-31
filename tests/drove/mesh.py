#!/usr/bin/env python3
"""mesh.py OUT [SIDE LEAST]: writes a copy of the flocks and of their check that walks on `navmesh` in place of `navgrid`.

The copy comes from examples/drove/flocks and from app.roc and Watch.roc here by the replacements below, so the two
programs differ only in the ground. The outlines of the cliffs and tops come from the height of `Land`.
"""
import math, pathlib, re, sys

here = pathlib.Path(__file__).resolve().parent
flocks = here.parent.parent / "examples/drove/flocks"
out = pathlib.Path(sys.argv[1]).resolve()
side, least = (sys.argv[2:4] + ["20", "2.5"][len(sys.argv) - 2:]) if len(sys.argv) > 2 else ("20", "2.5")

# ---- the land, as in Land.roc
def smooth(v):
    t = min(1, max(0, v))
    return t * t * (3 - 2 * t)
gap = lambda d, near, far: 1 - smooth((d - near) / (far - near))
ridge_z = lambda x: 268 + 12 * math.sin(x * 0.017) + 5 * math.sin(x * 0.051 + 1)
river_z = lambda x: 128 + 13 * math.sin(x * 0.014 + 2) + 4 * math.sin(x * 0.043)
road_x = lambda z: 191 + 22 * smooth((z - 300) / 120) - 26 * smooth((100 - z) / 80)

def height(x, z):
    low = 3.2 * math.sin(x * 0.031 + 0.7) * math.sin(z * 0.027 + 1.9) + 1.6 * math.sin(x * 0.067 + z * 0.049) + 5
    wall = 1 + ((z - ridge_z(x)) / 24) ** 2
    saddle = 1 / (1 + ((x - 72) / 34) ** 4)
    tall = 44 * (1 - smooth((x - 340) / 90)) * (1 - 0.56 * saddle) * (1 - gap(abs(x - 191), 13, 30))
    from_river = abs(z - river_z(x))
    bed = (3 - 2.3 * gap(abs(x - 392), 18, 34)) * gap(from_river, 3, 13)
    return (low + tall / (wall * wall)) * (0.35 + 0.65 * smooth((from_river - 6) / 26)) - bed

N = 256
H = [[height(2 * i, 2 * k) for i in range(N + 1)] for k in range(N + 1)]
steep = [[math.hypot(H[k][i + 1] - H[k][i], H[k + 1][i] - H[k][i]) / 2 for i in range(N)] for k in range(N)]
high = [[H[k][i] for i in range(N)] for k in range(N)]

def rings(field, level):
    """The outlines of the points above a level, by marching squares over the middles of the cells."""
    val = lambda i, k: field[k][i] if 0 <= i < N and 0 <= k < N and not (i in (0, N - 1) or k in (0, N - 1)) else -1e3
    def cut(a, b):
        t = (level - val(*a)) / (val(*b) - val(*a))
        t = min(0.95, max(0.05, t))
        return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)
    after = {}
    for k in range(-1, N):
        for i in range(-1, N):
            corners = [(i, k), (i + 1, k), (i + 1, k + 1), (i, k + 1)]
            above = [val(*c) > level for c in corners]
            cross = [(e, above[e]) for e in range(4) if above[e] != above[(e + 1) % 4]]
            edge = lambda e: tuple(sorted((corners[e], corners[(e + 1) % 4])))
            # From an edge where the line goes out of the area to the next one where it comes in.
            for n, (e, was) in enumerate(cross):
                if was:
                    after[edge(e)] = edge(cross[(n + 1) % len(cross)][0])
    found = []
    while after:
        first, nxt = after.popitem()
        ring = [first]
        while nxt != first:
            ring.append(nxt)
            nxt = after.pop(nxt)
        found.append([(2 * x + 1, 2 * z + 1) for x, z in (cut(*e) for e in ring)])
    return found

def thinner(points, far):
    """Douglas-Peucker for a closed ring."""
    def run(ps):
        (ax, az), (bx, bz) = ps[0], ps[-1]
        long = math.hypot(bx - ax, bz - az) or 1
        best, at = max(((abs((bx - ax) * (z - az) - (bz - az) * (x - ax)) / long, n) for n, (x, z) in enumerate(ps)), default=(0, 0))
        return run(ps[: at + 1])[:-1] + run(ps[at:]) if best > far and 0 < at < len(ps) - 1 else [ps[0], ps[-1]]
    half = len(points) // 2
    return run(points[: half + 1])[:-1] + run(points[half:] + points[:1])[:-1]

area = lambda ps: sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(ps, ps[1:] + ps[:1])) / 2
pts = lambda ps: "[" + ", ".join(f"({x:.2f}, {z:.2f})" for x, z in ps) + "]"

def contour(field, level, kind, hole):
    """Larger rings first: a hole lies above its area, and an area in a hole above the hole."""
    all_rings = [r for r in rings(field, level) if abs(area(r)) > 16]
    sign = 1 if area(max(all_rings, key=lambda r: abs(area(r)))) > 0 else -1
    return [f"Areas.outline({kind if area(r) * sign > 0 else hole}, {pts(thinner(r, 0.4))})" for r in sorted(all_rings, key=lambda r: -abs(area(r)))]

def river(x0, x1, kind):
    xs = [x0 + (x1 - x0) * n / max(1, round((x1 - x0) / 8)) for n in range(max(1, round((x1 - x0) / 8)) + 1)]
    return f"Areas.outline({kind}, {pts([(x, river_z(x) - 6) for x in xs] + [(x, river_z(x) + 6) for x in reversed(xs)])})"

ellipse = lambda kind, s: f"Areas.outline({kind}, {pts([(366 + 48 * s * math.cos(a / 24 * math.tau), 196 + 26 * s * math.sin(a / 24 * math.tau)) for a in range(24)])})"
rect = lambda kind, x0, z0, x1, z1: f"Areas.outline({kind}, {pts([(x0, z0), (x1, z0), (x1, z1), (x0, z1)])})"
land = (flocks / "Land.roc").read_text()
groves = re.findall(r"\{ x: (\d+), z: (\d+), r: (\d+) \}", land)
road = [(road_x(z), z) for z in range(30, 471, 10)]
shapes = [ellipse("swamp", 1), ellipse("deep_swamp", 0.5 ** 0.5), f"Areas.line(road, 10, {pts(road)})"]
shapes += contour(high, 15, "tops", "meadow") + contour(steep, 1, "nothing", "tops")
shapes += [f"Areas.circle(nothing, {x}, {z}, {r})" for x, z, r in groves]
shapes += [river(0, 180, "nothing"), river(180, 202, "road"), river(202, 372, "nothing"), river(372, 412, "water"), river(412, 512, "nothing")]
shapes += [rect("nothing", 0, 0, 512, 2), rect("nothing", 0, 510, 512, 512), rect("nothing", 0, 2, 2, 510), rect("nothing", 510, 2, 512, 510)]

def changed(text, pairs):
    for old, new, *count in pairs:
        n = text.count(old)
        assert n == (count[0] if count else 1), f"{old!r} is there {n} times"
        text = text.replace(old, new)
    return text

# ---- the ground of the copy
land = changed(land, [
    ("import math.Math\n", "import areas.Areas\nimport math.Math\nimport navmesh.Mesh\n"),
    ("	## The kind of `grounds` at a point,", "	mesh : {} -> Mesh(U32)\n	mesh = |{}|\n		Areas.new({ side: Land.side, below: meadow }).add([\n			" + ",\n			".join(shapes) + f",\n		]).build().outlines(0.1) |> Mesh.new({{ side: {side}, least: {least} }})\n\n	## The kind of `grounds` at a point,"),
])
drove = (flocks / "Drove.roc").read_text()
drove = drove[: drove.index("# A step that slides along a wall.")] + drove[drove.index("# ------------------------------------------------------------ the ground"):]
drove = drove[: drove.index("# The layers of the ground, from the shape of the land.")]
drove = changed(drove, [
    ("import navgrid.Flows\nimport navgrid.Grid\n", "import navmesh.Ground\nimport navmesh.Ways\n"),
    ("rests : Bool }.{", "rests : Bool, spot : Ground.Spot, aim : Ways.Aim }.{"),
    ("rests: True }).0", "rests: True, spot: grid.spot(Ground.nowhere, at), aim: Ways.no_aim }).0"),
    ("grid : Grid,\n		flows : Flows,", "grid : Ground,\n		flows : Ways,\n		house : U32,"),
    ("Flows.new(grid, { slots: 16 }),", "Ways.new({ slots: 16 }),\n			house: 0,"),
    ("layered(Grid.square({ width: Land.cells, height: Land.cells, cell: Land.cell, x: 0, z: 0 }), heights)", "layered(heights)"),
    ("{ ..w, slide: True, grid: laid(w.grid, \"blocks\", Land.slide, 1) }", "built({ ..w, slide: True }, Land.slide)"),
    ("{ ..w, slide: False, grid: laid(w.grid, \"blocks\", Land.slide, 0) }", "{ ..w, slide: False, grid: w.grid.clear(w.house) }"),
    ("{ ..w, broken: True, grid: laid(w.grid, \"blocks\", Land.gap_of_bridge, 1) }", "built({ ..w, broken: True }, Land.gap_of_bridge)"),
    ("{ ..w, broken: False, grid: laid(w.grid, \"blocks\", Land.gap_of_bridge, 0) }", "{ ..w, broken: False, grid: w.grid.clear(w.house) }"),
    ("laid(w.grid, \"snow\", Land.snowfall, 1)", "w.grid.lay_on(\"snow\", Land.snowfall, 1)"),
    ("laid(w.grid, \"snow\", Land.snowfall, 0)", "w.grid.lay_on(\"snow\", Land.snowfall, 0)"),
    ("slide, broken, tick }", "slide, broken, house, tick }", 3),
    ("slide, broken, tick: tick + 1 }", "slide, broken, house, tick: tick + 1 }"),
    (", reach })", ", reach, class: 0 })", 2),
    ("flows1.distance(grid, next, here)", "flows1.distance(grid, next, grid.spot(Ground.nowhere, here), here)"),
    ("metre = 25", "metre = 1"),
    ("in_wall = grid.cost(at) == Grid.wall", "in_wall = grid.percent(b.spot, 0) == 0"),
    ("grid.pace(at, 0)", "grid.pace(b.spot, at, 0)"),
    ("		{ x: at.x + out.x * dt * 2, z: at.z + out.z * dt * 2 }", "		to = { x: at.x + out.x * dt * 2, z: at.z + out.z * dt * 2 }\n		{ spot: grid.spot(b.spot, to), at: to }"),
    ("		slid(grid, at, mx, mz)\n	}\n", "		grid.step(b.spot, at, { x: at.x + mx, z: at.z + mz }, 0)\n	}\n"),
    ("	next = if in_wall {", "	gone = if in_wall {"),
    ("	# The speed that it really had, so", "	next = gone.at\n	# The speed that it really had, so"),
    ("number: b.number, rests }), sums)", "number: b.number, rests, spot: gone.spot, aim: plan.aim }), sums)"),
    ("flows.distance(grid, flock.route, at)", "flows.distance(grid, flock.route, b.spot, at)"),
    ("Ok(d) => d.to_f32()", "Ok(d) => d"),
    # Each animal keeps the place to which it walks.
    ("	head = match flows.way(grid, flock.route, at) {", "	(ahead, aim) = flows.follow(grid, flock.route, b.aim, b.spot, at)\n	head = match ahead {"),
    ("left: from_goal * metre, rests: True }", "left: from_goal * metre, rests: True, aim: b.aim }"),
    ("wish: 0, left, rests: True }", "wish: 0, left, rests: True, aim }"),
    ("wish, left, rests: False }", "wish, left, rests: False, aim }"),
    ("rests: b.rests and fear <= 0 and !in_wall }", "rests: b.rests and fear <= 0 and !in_wall, aim: b.aim }"),
    ("grid.cost({ x: px, z: pz }) == Grid.wall", "grid.percent(grid.spot(b.spot, { x: px, z: pz }), 0) == 0"),
    ("grid.open(at, { x: at.x + aimed.x * 1.5, z: at.z + aimed.z * 1.5 })", "grid.open(b.spot, at, { x: at.x + aimed.x * 1.5, z: at.z + aimed.z * 1.5 }, 0)"),
    ("grid.open(at, { x: at.x - head.z * outer * 2.5, z: at.z + head.x * outer * 2.5 })", "grid.open(b.spot, at, { x: at.x - head.z * outer * 2.5, z: at.z + head.x * outer * 2.5 }, 0)"),
    ("Grid.slope_pace", "Ground.slope_pace"),
]).replace("Flows.", "Ways.")
drove += """# The layers of the ground, from the shape of the land.
layered : List(F32) -> Ground
layered = |heights| {
	steep = |at| {
		h = |dx, dz| height_at(heights, { x: at.x - 1 + dx, z: at.z - 1 + dz })
		(sx, sz) = ((h(2, 0) - h(0, 0)) / 2, (h(0, 2) - h(0, 0)) / 2)
		(sx * sx + sz * sz).sqrt()
	}
	Ground.new(Land.mesh({}), { radii: [0.3], paces: |kind| Land.grounds.get(kind.to_u64()) ?? [0], houses: [[0]] })
		.layer("slope", Land.slopes, |at| Land.slope(steep(at)))
		.layer("snow", Land.falls, |_| 0)
}

built : W, Ground.Area -> W
built = |w, { x0, z0, x1, z1 }| {
	(grid, house) = w.grid.build({ corners: [{ x: x0, z: z0 }, { x: x1, z: z0 }, { x: x1, z: z1 }, { x: x0, z: z1 }], kind: 0 })
	{ ..w, grid, house }
}
"""
watch = changed((here / "Watch.roc").read_text(), [
    ("import navgrid.Grid\n", ""),
    ("w.grid.cost({ x: b.x, z: b.z }) == Grid.wall", "w.grid.percent(b.spot, 0) == 0"),
    ("w.grid.open({ x: b.x, z: b.z }, to)", "w.grid.open(b.spot, { x: b.x, z: b.z }, to, 0)"),
])
deep = "../" * (len(out.relative_to(here.parent.parent).parts))
app = (here / "app.roc").read_text()
app = app[: app.index("	if shows {\n		for c in")] + app[app.index("	steps = Script.steps(kind)"):]
app = changed(app, [
    ("../../examples/drove/flocks/", "flocks/"),
    ("	navgrid: \"../../packages/navgrid/main.roc\",\n", ""),
    ("../../packages/", deep + "packages/"),
    ("../determinism/", deep + "tests/determinism/"),
])
main = changed((flocks / "main.roc").read_text(), [
    ("../../../packages/navgrid/main.roc", "../../../packages/navmesh/main.roc"),
    ("		navgrid:", "		areas: \"../../../packages/areas/main.roc\",\n		navmesh:"),
    ("../../../packages/", deep + "../packages/", 4),
])
(out / "flocks").mkdir(parents=True, exist_ok=True)
for name, text in {"flocks/Land.roc": land, "flocks/Drove.roc": drove, "flocks/Script.roc": (flocks / "Script.roc").read_text(), "flocks/main.roc": main, "Watch.roc": watch, "app.roc": app}.items():
    (out / name).write_text(text)
print(f"{len(shapes)} areas, {sum(s.count('(') for s in shapes)} points")
