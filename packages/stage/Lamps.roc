import Put
import math.Math
import math.Vec3

## The lamps of a frame, for the lit block. The picture has 16 x 9 tiles, and each tile has a
## mask of the lamps that can light something in it. The tiles of a lamp are a rectangle, so 16
## masks for the columns and 9 for the rows hold them all.
Lamps :: {
	# 48 bytes for each lamp, the structure `Lamp` of light.wgsl.
	block : List(U8),
	# The masks of the columns, then those of the rows.
	grid : List(U32),
}.{

	## `outer` and `inner` are cosines. A lamp with `outer` -2 and `inner` -1 shines in all
	## directions.
	Lamp : { at : Vec3.Vec3, range : F32, colour : Vec3.Vec3, toward : Vec3.Vec3, outer : F32, inner : F32 }

	## A sphere in the axes of the picture: x to the right, y down, z forward from the eye.
	Ball : { x : F32, y : F32, z : F32, radius : F32 }

	## Half the picture at distance 1, or half the picture in units if it is not `deep`.
	Lens : { tan_x : F32, tan_y : F32, deep : Bool }

	max : U64
	max = 32

	## No lamps, with the memory for all. Call it at run time.
	new : {} -> Lamps
	new = |{}| { block: List.with_capacity(Lamps.max * lamp_bytes), grid: List.repeat(0, columns + rows) }

	clear : Lamps -> Lamps
	clear = |{ block, grid }| if (block.is_empty()) { block, grid } else { block: block.clear(), grid: unmark(grid, 0) }

	count : Lamps -> U64
	count = |l| l.block.len() // lamp_bytes

	## Add a lamp, whose `at` is relative to the eye. `ball` encloses all that it lights. There
	## must be fewer than `max` lamps.
	add : Lamps, Lamps.Lamp, Lamps.Ball, Lamps.Lens -> Lamps
	add = |{ block, grid }, lamp, ball, lens| {
		bit = 1.U32.shl_wrap((block.len() // lamp_bytes).to_u8_wrap())
		across = tiles_of(ball.x, ball, lens.tan_x, lens.deep, columns)
		down = tiles_of(ball.y, ball, lens.tan_y, lens.deep, rows)
		{
			block: block
				|> Put.vec3(lamp.at, lamp.range)
				|> Put.vec3(lamp.colour, lamp.outer)
				|> Put.vec3(lamp.toward, lamp.inner),
			grid: grid |> mark(bit, across.first, across.last) |> mark(bit, columns + down.first, columns + down.last),
		}
	}

	## The masks of the 144 tiles and the 32 lamps, as in the structure `Lit` of light.wgsl.
	put : List(U8), Lamps -> List(U8)
	put = |b, l| {
		used = l.block.len()
		if used == 0 {
			Put.zeros(b, 4 * columns * rows + Lamps.max * lamp_bytes)
		} else {
			put_tiles(b, l.grid, 0).concat(l.block) |> Put.zeros(Lamps.max * lamp_bytes - used)
		}
	}

	## The sphere around the light of a spot: a cone with the angle `outer` from its axis, which
	## ends at `range`. `toward` has length 1.
	around : { at : Vec3.Vec3, range : F32, toward : Vec3.Vec3, outer : F32 } -> { at : Vec3.Vec3, radius : F32 }
	around = |s| {
		cos = Math.cos(s.outer)
		if cos <= 0 {
			{ at: s.at, radius: s.range }
		} else if cos * cos < 0.5 {
			# Wider than 45 degrees: the circle at the end of the cone is the widest part.
			{ at: Vec3.add(s.at, Vec3.scale(s.toward, s.range * cos)), radius: s.range * Math.sin(s.outer) }
		} else {
			# The sphere through the tip and that circle.
			radius = s.range * 0.5 / cos
			{ at: Vec3.add(s.at, Vec3.scale(s.toward, radius)), radius }
		}
	}
}

lamp_bytes : U64
lamp_bytes = 48

columns : U64
columns = 16

rows : U64
rows = 9

mask_at : List(U32), U64 -> U32
mask_at = |grid, i| grid.get(i) ?? 0

set_mask : List(U32), U64, U32 -> List(U32)
set_mask = |grid, i, mask| grid.set(i, mask) ?? crash "stage: a lamp is outside the tiles"

unmark : List(U32), U64 -> List(U32)
unmark = |grid, i| if (i >= columns + rows) grid else unmark(set_mask(grid, i, 0), i + 1)

mark : List(U32), U32, U64, U64 -> List(U32)
mark = |grid, bit, i, last| if (i > last) grid else mark(set_mask(grid, i, mask_at(grid, i).bitwise_or(bit)), bit, i + 1, last)

put_tiles : List(U8), List(U32), U64 -> List(U8)
put_tiles = |b, grid, i|
	if i >= columns * rows {
		b
	} else {
		mask = mask_at(grid, i % columns).bitwise_and(mask_at(grid, columns + i // columns))
		put_tiles(Put.u32(b, mask), grid, i + 1)
	}

# The first and the last of `n` tiles that a sphere touches in one axis of the picture, where `x`
# is its middle and `tan` is half the picture.
tiles_of : F32, Lamps.Ball, F32, Bool, U64 -> { first : U64, last : U64 }
tiles_of = |x, ball, tan, deep, n| {
	{ z, radius, .. } = ball
	if !deep {
		{ first: tile((x - radius) / tan, n), last: tile((x + radius) / tan, n) }
	} else if z <= radius * 1.001 {
		# The sphere reaches the plane of the eye.
		{ first: 0, last: n - 1 }
	} else {
		# The slopes x / z of the two lines from the eye that touch the circle.
		a = z * z - radius * radius
		spread = radius * Math.sqrt((x * x + a).max(0))
		{ first: tile((x * z - spread) / (a * tan) - rounding, n), last: tile((x * z + spread) / (a * tan) + rounding, n) }
	}
}

# The shader computes the tile of a point again, with other rounding.
rounding : F32
rounding = 0.0005

# The tile at `x`, which is -1 at the first side of the picture and 1 at the last.
tile : F32, U64 -> U64
tile = |x, n| {
	at = (x.max(-1).min(1) + 1) * 0.5 * n.to_f32()
	at.to_u64_wrap().min(n - 1)
}

# ---- Tests

wide_lens : Lamps.Lens
wide_lens = { tan_x: 1.6, tan_y: 0.9, deep: Bool.True }

bulb : Lamps.Lamp
bulb = { at: { x: 1, y: 2, z: 3 }, range: 4, colour: { x: 5, y: 6, z: 7 }, toward: Vec3.zero, outer: -2, inner: -1 }

word : List(U8), U64 -> U32
word = |b, i| U32.from_le_bytes(b, 4 * i) ?? 0

expect Lamps.put([], Lamps.new({})) == List.repeat(0, 576 + 1536)

# The words of a lamp come after the tiles, and the rest is zeros.
expect {
	b = Lamps.put([], Lamps.new({}).add(bulb, { x: 0, y: 0, z: 10, radius: 1 }, wide_lens))
	b.len() == 2112
		and List.repeat(0.U32, 12).map_with_index(|_, i| F32.from_bits(word(b, 144 + i))) == [1, 2, 3, 4, 5, 6, 7, -2, 0, 0, 0, -1]
		and word(b, 156) == 0
}

# The tiles against a search: each point of the surface of a sphere that is in the picture lies in
# a marked tile, for spheres at many places. The rectangle is not much larger than the points.
expect {
	var $ok = Bool.True
	var $i = 0.U32
	while $i < 60 {
		n = $i.to_f32()
		ball = { x: Math.sin(n * 2.3) * 9, y: Math.cos(n * 1.7) * 5, z: 4.5 + Math.sin(n) * 3, radius: 0.5 + (Math.cos(n * 3.1) + 1) * 0.9 }
		b = Lamps.put([], Lamps.new({}).add(bulb, ball, wide_lens))
		var $j = 0.U32
		while $j < 200 {
			m = $j.to_f32()
			ring = Math.sin(m * 0.157)
			p = { x: ball.x + ball.radius * ring * Math.cos(m * 2.4), y: ball.y + ball.radius * ring * Math.sin(m * 2.4), z: ball.z + ball.radius * Math.cos(m * 0.157) }
			u = p.x / (p.z * wide_lens.tan_x)
			v = p.y / (p.z * wide_lens.tan_y)
			if p.z > 0.1 and u.abs() < 1 and v.abs() < 1 {
				at = tile(v, 9) * 16 + tile(u, 16)
				$ok = $ok and word(b, at) == 1
			}
			$j = $j + 1
		}
		$i = $i + 1
	}
	$ok
}

# How many tiles have the lamp.
lit_tiles : Lamps.Ball, Lamps.Lens -> U64
lit_tiles = |ball, l| {
	b = Lamps.put([], Lamps.new({}).add(bulb, ball, l))
	List.repeat(0.U8, 144).map_with_index(|_, i| word(b, i)).count_if(|mask| mask == 1)
}

# In the middle, a small sphere touches 2 columns and 1 row. Around the eye it touches all tiles.
# In a flat view the distance has no effect.
expect lit_tiles({ x: 0, y: 0, z: 10, radius: 0.5 }, wide_lens) == 2
	and lit_tiles({ x: 0, y: 0, z: 0.5, radius: 1 }, wide_lens) == 144
	and lit_tiles({ x: 0, y: 0, z: 0, radius: 9 }, { tan_x: 160, tan_y: 90, deep: Bool.False }) == 2

# The second lamp has the second bit, and `clear` takes both away.
expect {
	two = Lamps.new({}).add(bulb, { x: 0, y: 0, z: 0, radius: 1 }, wide_lens).add(bulb, { x: 0, y: 0, z: 0, radius: 1 }, wide_lens)
	word(Lamps.put([], two), 143) == 3 and two.count() == 2 and two.clear().count() == 0 and Lamps.put([], two.clear()) == List.repeat(0, 2112)
}

# The masks of the last frame are gone when a new lamp comes.
expect {
	l = Lamps.new({}).add(bulb, { x: 0, y: 0, z: 0, radius: 1 }, wide_lens).clear().add(bulb, { x: 0, y: 0, z: 10, radius: 0.5 }, wide_lens)
	word(Lamps.put([], l), 0) == 0
}

# The sphere of a spot holds the tip, the rim and the end of its axis. It is not larger than the
# range, and about half of it for a narrow cone.
expect [0.1.F32, 0.6, 0.8, 1.2, 1.5, 2].fold(
	Bool.True,
	|ok, outer| {
		ball = Lamps.around({ at: { x: 1, y: 0, z: 0 }, range: 10, toward: { x: 0, y: 0, z: 1 }, outer })
		holds = |p| Vec3.length(Vec3.sub(p, ball.at)) <= ball.radius + 0.001
		rim = { x: 1 + 10 * Math.sin(outer), y: 0, z: 10 * Math.cos(outer) }
		ok and holds({ x: 1, y: 0, z: 0 }) and holds({ x: 1, y: 0, z: 10 }) and holds(rim) and ball.radius < 10.001 and (outer > 0.6 or ball.radius < 6.1)
	},
)
