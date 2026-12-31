import Draw
import gpu.Gfx
import math.Math
import math.Vec3
import stage.Stage
import text.Book
import "marks.wgsl" as marks_file : Str

marks_source : Str
marks_source = Gfx.wgsl(marks_file)

## Flat pictures on the ground: rings under selected units, the footprint of a building, scorch
## marks. It needs the picture `Direct` or `Hdr` of `stage`. Models that stand above the ground
## hide them.
##
## ```roc
## m = v.marks.clear().ring(at, Marks.slope(height_at, at.x, at.z, 0.5), 0.6, 0xFF40_FF40)
## s2 = Marks.draw(s1, handles, m)
## ```
##
## Colours have r in the low byte, and alpha. The marks of one frame are one draw for each of the
## three kinds: draped marks first, then pictures, then the others on top.
Marks :: { flats : List(U8), pictures : List(U8), drapes : List(U8) }.{

	Handles : { flats : U64, pictures : U64, drapes : U64, empty : U64, records : U64, art : U64 }

	## Handles before the load. Nothing is drawn with them.
	no_handles : Marks.Handles
	no_handles = { flats: 0, pictures: 0, drapes: 0, empty: 0, records: 0, art: 0 }

	## The shape of a mark. `Ring` and `Frame` have a band along their outline, and a `Frame` is a
	## square with a faint inside. A `Bar` is a full square. An `Arrow` is a bent line that points
	## along `+z` at angle 0, for the way that units look or go.
	Shape : [Ring, Disc, Frame, Bar, Arrow]

	kit : Stage.Config -> Gfx.Kit
	kit = |config| {
		fit = Stage.fit_of(config, Blend(0), Premultiplied)
		shape = |vertex, fragment, group1, topology| {
			contract: 1,
			source: Str.concat(fit.prelude, marks_source),
			vertex,
			fragment,
			buffers: [],
			groups: [fit.group0, group1, fit.records],
			topology,
			cull: None,
			depth: fit.depth,
			color_targets: fit.color_targets,
			samples: fit.samples,
			bias: fit.bias,
		}
		{
			..Gfx.no_kit,
			shapes: [
				shape("vertex", "fragment", [], TriangleStrip),
				shape("picture_vertex", "picture_fragment", Draw.page_slots, TriangleStrip),
				shape("draped_vertex", "fragment", [], Triangles),
			],
			groups: [{ shape: 0, group: 1, entries: [] }],
		}
	}

	## `art` has the pictures for `picture`: the handles of `Draw`, or `Draw.no_handles` in a game
	## with no book, whose pictures are not drawn.
	handles : Stage.Parts, Gfx.Made, Draw.Handles -> Marks.Handles
	handles = |parts, made, art| {
		at = |i| made.pipelines.get(i) ?? 0
		{ flats: at(0), pictures: at(1), drapes: at(2), empty: made.groups.get(0) ?? 0, records: parts.records, art: art.group }
	}

	## No marks, with room for `flats` of them. More of them make the list grow. Call it at run
	## time.
	new : U64 -> Marks
	new = |flats| { flats: List.with_capacity(32 * flats), pictures: List.with_capacity(1024), drapes: List.with_capacity(4 * drape_bytes) }

	## Remove the marks and keep the memory.
	clear : Marks -> Marks
	clear = |{ flats, pictures, drapes }| { flats: flats.clear(), pictures: pictures.clear(), drapes: drapes.clear() }

	count : Marks -> U64
	count = |m| m.flats.len() // 32 + m.pictures.len() // 32 + m.drapes.len() // drape_bytes

	## The normal of the land around (`x`, `z`), from the heights `reach` away: the `slope` of a
	## mark. Its `y` is 1 on flat land, and the cosine of the angle of a slope.
	slope : (F32, F32 -> F32), F32, F32, F32 -> Vec3.Vec3
	slope = |height_at, x, z, reach|
		Vec3.normalize({
			x: height_at(x - reach, z) - height_at(x + reach, z),
			y: 2 * reach,
			z: height_at(x, z - reach) - height_at(x, z + reach),
		})

	## A circle line of `radius` around `at`, on a plane with the normal `normal`, see `slope`.
	ring : Marks, Vec3.Vec3, Vec3.Vec3, F32, U32 -> Marks
	ring = |m, at, normal, radius, colour| flat(m, at, normal, 0, { x: radius, z: radius }, Ring, colour)

	## A filled circle.
	disc : Marks, Vec3.Vec3, Vec3.Vec3, F32, U32 -> Marks
	disc = |m, at, normal, radius, colour| flat(m, at, normal, 0, { x: radius, z: radius }, Disc, colour)

	## A rectangle with the half sizes `half`, turned by `angle` about `+y`, such as the ground
	## that a building takes.
	frame : Marks, Vec3.Vec3, Vec3.Vec3, F32, { x : F32, z : F32 }, U32 -> Marks
	frame = |m, at, normal, angle, half, colour| flat(m, at, normal, angle, half, Frame, colour)

	## An arrow that points along `angle`, `half.x` wide and `half.z` long from its middle.
	arrow : Marks, Vec3.Vec3, Vec3.Vec3, F32, { x : F32, z : F32 }, U32 -> Marks
	arrow = |m, at, normal, angle, half, colour| flat(m, at, normal, angle, half, Arrow, colour)

	## A picture of the book of `art`, tinted by `colour`, such as a scorch mark. Its top is toward
	## `+z` at angle 0.
	picture : Marks, Vec3.Vec3, Vec3.Vec3, F32, { x : F32, z : F32 }, Book.Image, U32 -> Marks
	picture = |{ flats, pictures, drapes }, at, normal, angle, half, image, colour| {
		{ flats, pictures: record(pictures, at, colour, half, normal, turns(angle).bitwise_or(image.cell().shl_wrap(16))), drapes }
	}

	## A large mark that follows the land: the heights of 9 x 9 points of it are read here. The
	## other marks are flat, which is right for a mark of a few metres.
	draped : Marks, (F32, F32 -> F32), { x : F32, z : F32 }, F32, { x : F32, z : F32 }, Marks.Shape, U32 -> Marks
	draped = |{ flats, pictures, drapes }, height_at, at, angle, half, shape, colour| {
		(sin, cos) = (Math.sin(angle), Math.cos(angle))
		head = drapes
			|> words(colour, at.x.to_bits())
			|> words(at.z.to_bits(), half.x.to_bits())
			|> words(half.z.to_bits(), turns(angle).bitwise_or(kind_of(shape, half).shl_wrap(16)))
			|> words(0, 0)
		var $out = head
		var $i = 0.U64
		while $i < 81 {
			(u, v) = (($i % 9).to_f32() * 0.25 - 1, ($i // 9).to_f32() * 0.25 - 1)
			(px, pz) = (u * half.x, v * half.z)
			height = height_at(at.x + cos * px + sin * pz, at.z + cos * pz - sin * px)
			$out = one($out, height.to_bits())
			$i = $i + 1
		}
		# 89 words, filled up to 24 rows of 4.
		{ flats, pictures, drapes: words(words(words($out, 0, 0), 0, 0), 0, 0) |> one(0) }
	}

	## Add the marks to the frame, under all other draws with blending.
	draw : Stage, Marks.Handles, Marks -> Stage
	draw = |stage, set, m| {
		s1 = drawn(stage, set, m.drapes, set.drapes, set.empty, Drapes)
		s2 = if (set.art == 0) s1 else drawn(s1, set, m.pictures, set.pictures, set.art, Quads)
		drawn(s2, set, m.flats, set.flats, set.empty, Quads)
	}
}

# Where the marks lie in the order of the blended draws: farther than any other.
under_all : F32
under_all = 1000000000

drape_bytes : U64
drape_bytes = 24 * 16

drawn : Stage, Marks.Handles, List(U8), U64, U64, [Quads, Drapes] -> Stage
drawn = |stage, set, list, pipeline, group, kind| {
	if list.is_empty() or pipeline == 0 {
		stage
	} else {
		(s1, room) = stage.room(32, |b| b.list(list))
		if room.bytes == 0 {
			s1
		} else {
			first = (room.offset // 32).to_u32_wrap()
			part = match kind {
				Quads => { vertices: 4, instances: (list.len() // 32).to_u32_wrap(), first_vertex: 0, first_instance: first }
				Drapes => { vertices: 384 * (list.len() // drape_bytes).to_u32_wrap(), instances: 1, first_vertex: 0, first_instance: first }
			}
			s1.draw(Blend(under_all), |d| d.pipeline(pipeline).group(1, group).group(2, set.records).draw(part))
		}
	}
}

flat : Marks, Vec3.Vec3, Vec3.Vec3, F32, { x : F32, z : F32 }, Marks.Shape, U32 -> Marks
flat = |{ flats, pictures, drapes }, at, normal, angle, half, shape, colour| {
	{ flats: record(flats, at, colour, half, normal, turns(angle).bitwise_or(kind_of(shape, half).shl_wrap(16))), pictures, drapes }
}

# The 32 bytes of a mark.
record : List(U8), Vec3.Vec3, U32, { x : F32, z : F32 }, Vec3.Vec3, U32 -> List(U8)
record = |list, at, colour, half, normal, last|
	list
		|> words(at.x.to_bits(), at.y.to_bits())
		|> words(at.z.to_bits(), colour)
		|> words(half.x.to_bits(), half.z.to_bits())
		|> words(snorm(normal.x).bitwise_or(snorm(normal.z).shl_wrap(16)), last)

words : List(U8), U32, U32 -> List(U8)
words = |list, a, b| a.to_u64().bitwise_or(b.to_u64().shl_wrap(32)).append_le_bytes_to(list, 8) ?? crash "draw: 8 bytes of two words"

one : List(U8), U32 -> List(U8)
one = |list, a| a.to_u64().append_le_bytes_to(list, 4) ?? crash "draw: 4 bytes of a word"

snorm : F32 -> U32
snorm = |x| (x.max(-1).min(1) * 32767).to_i32_wrap().to_u32_wrap().bitwise_and(0xFFFF)

# The angle as a part of a turn in 16 bits.
turns : F32 -> U32
turns = |angle| (angle * (65536 / 6.2831853)).to_i32_wrap().to_u32_wrap().bitwise_and(0xFFFF)

# The shape and the width of its band: a tenth of a metre or so, at least a twelfth of the size.
kind_of : Marks.Shape, { x : F32, z : F32 } -> U32
kind_of = |shape, half| {
	size = half.x.min(half.z).max(0.001)
	band = (0.12 / size).max(0.08).min(1)
	code = match shape {
		Ring => 0.U32
		Disc => 1
		Frame => 2
		Bar => 3
		Arrow => 4
	}
	code + 256 * (band * 255).to_u32_wrap()
}

# ------------------------------------------------------------ tests

word_at : List(U8), U64 -> U32
word_at = |list, i| U32.from_le_bytes(list, 4 * i) ?? 0

float_at : List(U8), U64 -> F32
float_at = |list, i| F32.from_bits(word_at(list, i))

up : Vec3.Vec3
up = { x: 0, y: 1, z: 0 }

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.001

# The 32 bytes of a ring: place, colour, half sizes, the normal and the shape with its band.
expect {
	m = Marks.new(1).ring({ x: 1, y: 2, z: 3 }, up, 2, 0x0403_0201)
	list = m.flats
	m.count() == 1 and list.len() == 32
		and float_at(list, 0) == 1 and float_at(list, 1) == 2 and float_at(list, 2) == 3 and word_at(list, 3) == 0x0403_0201
		and float_at(list, 4) == 2 and float_at(list, 5) == 2 and word_at(list, 6) == 0
		# Shape 0, and the smallest band of 0.08 of the radius.
		and word_at(list, 7) == 0x1400_0000
}

# A small mark has a wide band, and each shape its code. The angle is a part of a turn.
expect {
	code_of = |m| word_at(m.flats, 7).shr_zf_wrap(16).bitwise_and(0xFF)
	band_of = |m| word_at(m.flats, 7).shr_zf_wrap(24)
	o = Marks.new(1)
	code_of(o.disc(up, up, 1, 0)) == 1 and code_of(o.arrow(up, up, 0, { x: 1, z: 1 }, 0)) == 4 and code_of(o.frame(up, up, 0, { x: 1, z: 1 }, 0)) == 2
		and band_of(o.ring(up, up, 0.24, 0)) == 127 and band_of(o.ring(up, up, 0.05, 0)) == 255
		and word_at(o.frame(up, up, 1.5707964, { x: 1, z: 2 }, 0).flats, 7).bitwise_and(0xFFFF) == 16384
		and word_at(o.frame(up, up, -1.5707964, { x: 1, z: 2 }, 0).flats, 7).bitwise_and(0xFFFF) == 49152
}

# The normal of flat land is up, and that of a slope leans down the hill.
expect Marks.slope(|_, _| 5, 1, 2, 0.5) == up
expect {
	n = Marks.slope(|x, _| x, 0, 0, 0.5)
	near(n.x, -0.7071) and near(n.y, 0.7071) and near(n.z, 0)
}
expect {
	n = Marks.new(1).disc(up, { x: -0.6, y: 0.8, z: 0.0 }, 1, 0)
	word_at(n.flats, 6) == snorm(-0.6) and snorm(-1) == 0x8001 and snorm(1) == 0x7FFF and snorm(2) == 0x7FFF
}

# A draped mark has 24 rows: the heights of its points, turned and placed about its middle.
expect {
	m = Marks.new(0).draped(|x, z| x + 100 * z, { x: 10, z: 20 }, 0, { x: 4, z: 8 }, Ring, 7)
	list = m.drapes
	m.count() == 1 and list.len() == 384 and word_at(list, 0) == 7 and float_at(list, 1) == 10 and float_at(list, 2) == 20
		and float_at(list, 3) == 4 and float_at(list, 4) == 8
		# The first point is (-4, -8), the last one (4, 8), and the second one (-3, -8).
		and float_at(list, 8) == 6 + 1200 and float_at(list, 88) == 14 + 2800 and float_at(list, 9) == 7 + 1200
}
# A quarter turn: the first point (-half.x, -half.z) goes to (-half.z, half.x).
expect {
	m = Marks.new(0).draped(|x, _| x, { x: 10, z: 20 }, 1.5707964, { x: 4, z: 8 }, Disc, 7)
	near(float_at(m.drapes, 8), 2)
}

# `clear` removes all marks.
expect Marks.new(1).ring(up, up, 1, 0).draped(|_, _| 0, { x: 0, z: 0 }, 0, { x: 1, z: 1 }, Ring, 0).clear().count() == 0

open : Stage
open = Stage.new({ ..Stage.solid, frame_bytes: 65536 }).install(Stage.no_parts).turn().begin(Field({ width: 10, height: 10 }), { width: 10, height: 10, scale: 1 })

wired : Marks.Handles
wired = { flats: 3, pictures: 4, drapes: 5, empty: 6, records: 7, art: 8 }

all_kinds : Marks
all_kinds = Marks.new(2).ring(up, up, 1, 0).disc(up, up, 1, 0)
	.draped(|_, _| 0, { x: 0, z: 0 }, 0, { x: 1, z: 1 }, Ring, 0)
	.picture(up, up, 0, { x: 1, z: 1 }, Book.white, 0xFFFF_FFFF)

# One item for each kind that has marks. Pictures need the handles of `Draw`.
expect Marks.draw(open, wired, all_kinds).finish().stats().items == 3
expect Marks.draw(open, { ..wired, art: 0 }, all_kinds).finish().stats().items == 2
expect Marks.draw(open, wired, Marks.new(2)).finish().stats().items == 0
expect Marks.draw(open, Marks.no_handles, all_kinds).finish().stats().items == 0

# Marks that do not fit are dropped and counted.
expect {
	small = Stage.new({ ..Stage.flat, frame_bytes: 8192 }).install(Stage.no_parts).turn().begin(Field({ width: 10, height: 10 }), { width: 10, height: 10, scale: 1 })
	many = List.repeat(0.U64, 300).fold(Marks.new(300), |m, _| m.ring(up, up, 1, 0))
	stats = Marks.draw(small, wired, many).finish().stats()
	stats.items == 0 and stats.dropped == 1
}

# Three pipelines, and the empty group, which `handles` gives with the art of a book.
expect {
	config = Stage.light_solid
	made = { pipelines: [1, 2, 3], buffers: [], textures: [], samplers: [], groups: [9] }
	handles = Marks.handles({ ..Stage.no_parts, records: 4 }, made, { ..Draw.no_handles, group: 5 })
	Marks.kit(config).shapes.len() == 3 and handles == { flats: 1, pictures: 2, drapes: 3, empty: 9, records: 4, art: 5 }
}
