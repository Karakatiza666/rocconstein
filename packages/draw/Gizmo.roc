import gpu.Gfx
import math.Math
import math.Quat
import math.Vec3
import rb.Store
import stage.Stage
import "gizmo.wgsl" as gizmo_file : Str

gizmo_source : Str
gizmo_source = Gfx.wgsl(gizmo_file)

## Lines for debugging: boxes, balls, capsules, axes and arrows, in the world. Models hide them.
## It works in all three pictures. In a flat view z has no effect.
##
## ```roc
## g = m.gizmo.clear().line(from, to, 0xFF00_FFFF).box({ x: 1, y: 1, z: 1 }, pose, 0xFFFF_FFFF)
## s2 = Gizmo.draw(s1, handles, g)
## ```
##
## The picture has one room and one draw for all lines. Colours have r in the low byte.
Gizmo :: { lines : List(U8), width : F32 }.{

	## `empty` is the group 1 of the pipeline. A host may demand that a group without entries is
	## bound too.
	Handles : { pipeline : U64, empty : U64, records : U64 }

	## Handles before the load. Nothing is drawn with them.
	no_handles : Gizmo.Handles
	no_handles = { pipeline: 0, empty: 0, records: 0 }

	kit : Stage.Config -> Gfx.Kit
	kit = |config| {
		fit = Stage.fit_of(config, Debug, Premultiplied)
		shape = {
			contract: 1,
			source: Str.concat(fit.prelude, gizmo_source),
			vertex: "vertex",
			fragment: "fragment",
			buffers: [],
			groups: [fit.group0, [], fit.records],
			topology: TriangleStrip,
			cull: None,
			depth: fit.depth,
			color_targets: fit.color_targets,
			samples: fit.samples,
			bias: fit.bias,
		}
		{ ..Gfx.no_kit, shapes: [shape], groups: [{ shape: 0, group: 1, entries: [] }] }
	}

	handles : Stage.Parts, Gfx.Made -> Gizmo.Handles
	handles = |parts, made| { pipeline: made.pipelines.get(0) ?? 0, empty: made.groups.get(0) ?? 0, records: parts.records }

	## No lines, with room for `lines`. More of them make the list grow. Call it at run time.
	new : U64 -> Gizmo
	new = |lines| { lines: List.with_capacity(line_bytes * lines), width: 1.5 }

	## Remove the lines and keep the memory. The width is 1.5 again.
	clear : Gizmo -> Gizmo
	clear = |g| { lines: g.lines.clear(), width: 1.5 }

	## The width of the lines after this call, in CSS pixels.
	width : Gizmo, F32 -> Gizmo
	width = |g, w| { lines: g.lines, width: w }

	count : Gizmo -> U64
	count = |g| g.lines.len() // line_bytes

	line : Gizmo, Vec3.Vec3, Vec3.Vec3, U32 -> Gizmo
	line = |g, start, end, colour| {
		{ lines, width: w } = g
		{
			lines: lines
				|> words(start.x.to_bits(), start.y.to_bits())
				|> words(start.z.to_bits(), colour)
				|> words(end.x.to_bits(), end.y.to_bits())
				|> words(end.z.to_bits(), w.to_bits()),
			width: w,
		}
	}

	## A line with a head of a fifth of its length at `end`.
	arrow : Gizmo, Vec3.Vec3, Vec3.Vec3, U32 -> Gizmo
	arrow = |g, start, end, colour| {
		way = Vec3.sub(end, start)
		# Any axis that is not along the arrow gives two directions across it.
		helper = if (way.y.abs() > 0.9 * Vec3.length(way)) { x: 1, y: 0, z: 0 } else { x: 0, y: 1, z: 0 }
		side = Vec3.scale(Vec3.normalize(Vec3.cross(way, helper)), 0.1 * Vec3.length(way))
		up = Vec3.scale(Vec3.normalize(Vec3.cross(side, way)), 0.1 * Vec3.length(way))
		neck = Vec3.sub(end, Vec3.scale(way, 0.2))
		g
			.line(start, end, colour)
			.line(end, Vec3.add(neck, side), colour)
			.line(end, Vec3.sub(neck, side), colour)
			.line(end, Vec3.add(neck, up), colour)
			.line(end, Vec3.sub(neck, up), colour)
	}

	## The axes of a pose, `size` long: x red, y green, z blue.
	axes : Gizmo, Store.Pose3, F32 -> Gizmo
	axes = |g, at, size| {
		middle = placed(at, Vec3.zero)
		g
			.line(middle, placed(at, { x: size, y: 0, z: 0 }), 0xFF00_00FF)
			.line(middle, placed(at, { x: 0, y: size, z: 0 }), 0xFF00_FF00)
			.line(middle, placed(at, { x: 0, y: 0, z: size }), 0xFFFF_0000)
	}

	## The 12 edges of a box with half sizes `h`.
	box : Gizmo, Vec3.Vec3, Store.Pose3, U32 -> Gizmo
	box = |g, h, at, colour| {
		edge = |g1, a, b| g1.line(placed(at, { x: a.x * h.x, y: a.y * h.y, z: a.z * h.z }), placed(at, { x: b.x * h.x, y: b.y * h.y, z: b.z * h.z }), colour)
		pillar = |g1, x, z, x2, z2|
			g1
				|> edge({ x, y: -1, z }, { x, y: 1, z })
				|> edge({ x, y: -1, z }, { x: x2, y: -1, z: z2 })
				|> edge({ x, y: 1, z }, { x: x2, y: 1, z: z2 })
		g |> pillar(-1, -1, 1, -1) |> pillar(1, -1, 1, 1) |> pillar(1, 1, -1, 1) |> pillar(-1, 1, -1, -1)
	}

	## Three circles around the axes.
	ball : Gizmo, Vec3.Vec3, F32, U32 -> Gizmo
	ball = |g, middle, radius, colour| {
		at = { x: middle.x, y: middle.y, z: middle.z, qx: 0, qy: 0, qz: 0, qw: 1 }
		(x, y, z) = ({ x: radius, y: 0, z: 0 }, { x: 0, y: radius, z: 0 }, { x: 0, y: 0, z: radius })
		g
			|> arc(at, Vec3.zero, x, y, 0, turn_steps, colour)
			|> arc(at, Vec3.zero, y, z, 0, turn_steps, colour)
			|> arc(at, Vec3.zero, z, x, 0, turn_steps, colour)
	}

	## A capsule along y. `half` is half the length of its straight part.
	capsule : Gizmo, F32, F32, Store.Pose3, U32 -> Gizmo
	capsule = |g, radius, half, at, colour| {
		top = { x: 0, y: half, z: 0 }
		low = { x: 0, y: 0 - half, z: 0 }
		(x, y, z) = ({ x: radius, y: 0, z: 0 }, { x: 0, y: radius, z: 0 }, { x: 0, y: 0, z: radius })
		side = |g1, v| g1.line(placed(at, Vec3.add(low, v)), placed(at, Vec3.add(top, v)), colour)
		half_turn = turn_steps // 2
		g
			|> arc(at, top, z, x, 0, turn_steps, colour)
			|> arc(at, low, z, x, 0, turn_steps, colour)
			|> arc(at, top, x, y, 0, half_turn, colour)
			|> arc(at, top, z, y, 0, half_turn, colour)
			|> arc(at, low, x, y, half_turn, turn_steps, colour)
			|> arc(at, low, z, y, half_turn, turn_steps, colour)
			|> side(x)
			|> side(Vec3.scale(x, -1))
			|> side(z)
			|> side(Vec3.scale(z, -1))
	}

	## Add the lines to the frame, in the phase `Debug`.
	draw : Stage, Gizmo.Handles, Gizmo -> Stage
	draw = |stage, set, g| {
		n = g.count()
		if n == 0 or set.pipeline == 0 {
			stage
		} else {
			(s1, room) = stage.room(32, |b| b.list(g.lines))
			if room.bytes == 0 {
				s1
			} else {
				s1.draw(Debug, |d| d.pipeline(set.pipeline).group(1, set.empty).group(2, set.records).draw({ vertices: 4, instances: n.to_u32_wrap(), first_vertex: 0, first_instance: (room.offset // 32).to_u32_wrap() }))
			}
		}
	}
}

line_bytes : U64
line_bytes = 32

# The lines of a full circle.
turn_steps : U32
turn_steps = 24

words : List(U8), U32, U32 -> List(U8)
words = |list, a, b| a.to_u64().bitwise_or(b.to_u64().shl_wrap(32)).append_le_bytes_to(list, 8) ?? crash "draw: 8 bytes of two words"

# A point of a body in the world.
placed : Store.Pose3, Vec3.Vec3 -> Vec3.Vec3
placed = |at, p| Vec3.add({ x: at.x, y: at.y, z: at.z }, Quat.rotate(p, { x: at.qx, y: at.qy, z: at.qz, w: at.qw }))

# The steps `i` to `last` of a circle around `middle` from `u` to `v`.
arc : Gizmo, Store.Pose3, Vec3.Vec3, Vec3.Vec3, Vec3.Vec3, U32, U32, U32 -> Gizmo
arc = |g, at, middle, u, v, i, last, colour|
	if i == last {
		g
	} else {
		point = |k| {
			angle = 6.2831853 * k.to_f32() / turn_steps.to_f32()
			placed(at, Vec3.add(middle, Vec3.add(Vec3.scale(u, Math.cos(angle)), Vec3.scale(v, Math.sin(angle)))))
		}
		arc(g.line(point(i), point(i + 1), colour), at, middle, u, v, i + 1, last, colour)
	}

# ---- Tests

at_rest : Store.Pose3
at_rest = { x: 10, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }

# The start and the end of line `i`.
ends_of : Gizmo, U64 -> (Vec3.Vec3, Vec3.Vec3)
ends_of = |g, i| {
	float = |word| F32.from_bits(U32.from_le_bytes(g.lines, 32 * i + 4 * word) ?? 0)
	({ x: float(0), y: float(1), z: float(2) }, { x: float(4), y: float(5), z: float(6) })
}

all_ends : Gizmo -> List((Vec3.Vec3, Vec3.Vec3))
all_ends = |g| List.repeat(0.U64, g.count()).map_with_index(|_, i| ends_of(g, i))

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.001

# The 32 bytes of a line, with its colour and width.
expect {
	g = Gizmo.new(1).width(3).line({ x: 1, y: 2, z: 3 }, { x: 4, y: 5, z: 6 }, 0x0403_0201)
	g.lines.len() == 32
		and ends_of(g, 0) == ({ x: 1, y: 2, z: 3 }, { x: 4, y: 5, z: 6 })
		and g.lines.sublist({ start: 12, len: 4 }) == [1, 2, 3, 4]
		and U32.from_le_bytes(g.lines, 28) == Ok((3.F32).to_bits())
}

# `clear` removes the lines and the width.
expect {
	g = Gizmo.new(1).width(9).axes(at_rest, 2)
	g.count() == 3 and g.clear().count() == 0 and U32.from_le_bytes(g.clear().axes(at_rest, 1).lines, 28) == Ok((1.5.F32).to_bits())
}

# A box has 12 edges. 4 are parallel to each axis, and each has the full size of the box.
expect {
	ways = all_ends(Gizmo.new(12).box({ x: 1, y: 2, z: 3 }, at_rest, 0)).map(|(a, b)| Vec3.sub(b, a))
	along = |f, size| ways.count_if(|w| f(w).abs() == size and Vec3.length(w) == size)
	ways.len() == 12 and along(|w| w.x, 2) == 4 and along(|w| w.y, 4) == 4 and along(|w| w.z, 6) == 4
}

# The edges of a box are different ones, and the pose turns them.
expect {
	half_turn = { ..at_rest, qz: 1, qw: 0 }
	middles = |pose| all_ends(Gizmo.new(12).box({ x: 1, y: 2, z: 3 }, pose, 0)).map(|(a, b)| Vec3.add(a, b))
	all_different = |list| list.all(|a| list.count_if(|b| Vec3.length(Vec3.sub(a, b)) < 0.01) == 1)
	all_different(middles(at_rest)) and all_different(middles(half_turn)) and all_ends(Gizmo.new(3).axes(half_turn, 1)).first().map_ok(|(_, x)| near(x.x, 9)) == Ok(Bool.True)
}

# The circles of a ball are closed and lie on it.
expect {
	ends = all_ends(Gizmo.new(72).ball({ x: 1, y: 2, z: 3 }, 2, 0))
	radius = |p| Vec3.length(Vec3.sub(p, { x: 1, y: 2, z: 3 }))
	ends.len() == 72 and ends.all(|(a, b)| near(radius(a), 2) and near(radius(b), 2) and near(Vec3.length(Vec3.sub(a, b)), 0.5221))
}

# All points of a capsule have the radius as their distance from its straight part.
expect {
	ends = all_ends(Gizmo.new(100).capsule(0.5, 2, at_rest, 0))
	away = |p| {
		q = Vec3.sub(p, { x: 10, y: 0, z: 0 })
		Vec3.length({ ..q, y: (q.y.abs() - 2).max(0) })
	}
	top = ends.fold(0.F32, |y, (a, b)| y.max(a.y).max(b.y))
	low = ends.fold(0.F32, |y, (a, b)| y.min(a.y).min(b.y))
	ends.len() == 100 and ends.all(|(a, b)| near(away(a), 0.5) and near(away(b), 0.5)) and near(top, 2.5) and near(low, -2.5)
}

# The head of an arrow has its point at the end, also for an arrow straight up.
expect {
	heads = |end| {
		ends = all_ends(Gizmo.new(5).arrow(Vec3.zero, end, 0))
		ends.len() == 5 and ends.drop_first(1).all(|(a, b)| a == end and near(Vec3.length(Vec3.sub(a, b)), 0.2236068 * Vec3.length(end)))
	}
	heads({ x: 0, y: 5, z: 0 }) and heads({ x: 3, y: 0, z: 4 })
}

# One room and one draw, whose first instance is the place of the room. No lines, no draw.
expect {
	start = Stage.new({ ..Stage.flat, frame_bytes: 8192 }).install(Stage.no_parts).turn().begin(Field({ width: 10, height: 10 }), { width: 10, height: 10, scale: 1 })
	set = { pipeline: 3, empty: 5, records: 4 }
	list = Gizmo.draw(start, set, Gizmo.new(3).axes(at_rest, 1)).finish().commands()
	item = [0x0002_0103, 3, 0x0004_0104, 1, 5, 0, 0x0004_0104, 2, 4, 0, 0x0005_0107, 4, 3, 0, 16].fold([], |l, w| words(l, w, 0).drop_last(4))
	starts = List.repeat(0.U64, list.len() // 4).map_with_index(|_, i| 4 * i)
	starts.count_if(|at| list.sublist({ start: at, len: item.len() }) == item) == 1
		and Gizmo.draw(start, set, Gizmo.new(3)).finish().stats().items == 0
		and Gizmo.draw(start, Gizmo.no_handles, Gizmo.new(3).axes(at_rest, 1)).finish().stats().items == 0
}

# Lines that do not fit are dropped as a whole.
expect {
	start = Stage.new({ ..Stage.flat, frame_bytes: 8192 }).install(Stage.no_parts).turn().begin(Field({ width: 10, height: 10 }), { width: 10, height: 10, scale: 1 })
	many = List.repeat(0.U64, 100).fold(Gizmo.new(300), |g, _| g.axes(at_rest, 1))
	stats = Gizmo.draw(start, { pipeline: 3, empty: 5, records: 4 }, many).finish().stats()
	stats.items == 0 and stats.dropped == 1
}

# The kit has the pipeline and the empty group, in each picture.
expect {
	[Stage.flat, Stage.light_solid, Stage.solid].all(
		|config| {
			kit = Gizmo.kit(config)
			set = Gizmo.handles({ ..Stage.no_parts, records: 7 }, { pipelines: [8], buffers: [], textures: [], samplers: [], groups: [9] })
			kit.shapes.len() == 1 and kit.groups == [{ shape: 0, group: 1, entries: [] }] and set == { pipeline: 8, empty: 9, records: 7 }
		},
	)
}
