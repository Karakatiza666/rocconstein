import Put
import math.Math
import math.Vec3

## The lamps of a frame, for the frame buffer. The view is cut into 32 columns, 18 rows and 32 slices
## in depth, and each of these has a mask of the lamps that reach into it. A pixel takes the lamps that
## are in all three of its masks, so no list for each of the 18,432 clusters is necessary. The lamps are in
## the order of their depth. So a slice has its bits in few words, and the pixel reads only those.
Lamps :: {
	# 48 bytes for each lamp, as `light_lamps` of light.wgsl reads them.
	block : List(U8),
	# One list for all of these, because each list of the stage costs code in each function of it:
	#
	# | From | Content |
	# | --- | --- |
	# | 0 | `most_words` words for each column, row and slice: the masks, after `placed` |
	# | `heads` | for each slice its last lamp with the middle there, from 1 on, or 0 |
	# | `nexts` | for each lamp the one before it in this chain, or 0 |
	# | `spans` | for each lamp the first and the last column, row and slice, 5 bits each |
	# | `order` | the lamps by depth, after `placed` |
	words : List(U32),
}.{

	## `outer` and `inner` are cosines. A lamp with `outer` -2 and `inner` -1 shines in all
	## directions.
	Lamp : { at : Vec3.Vec3, range : F32, colour : Vec3.Vec3, toward : Vec3.Vec3, outer : F32, inner : F32 }

	## A sphere in the axes of the picture: x to the right, y down, z forward from the eye.
	Ball : { x : F32, y : F32, z : F32, radius : F32 }

	## Half the picture at distance 1, or half the picture in units if it is not `deep`.
	Lens : { tan_x : F32, tan_y : F32, deep : Bool }

	max : U64
	max = max_lamps

	## No lamps, with the memory for 32 of them. Call it at run time.
	new : {} -> Lamps
	new = |{}| { block: List.with_capacity(32 * lamp_bytes), words: List.repeat(0, order + max_lamps) }

	clear : Lamps -> Lamps
	clear = |{ block, words }| if (block.is_empty()) { block, words } else { block: block.clear(), words: zeroed(words, 0) }

	count : Lamps -> U64
	count = |l| l.block.len() // lamp_bytes

	## Add a lamp, whose `at` is relative to the eye. `ball` encloses all that it lights. There
	## must be fewer than `max` lamps.
	add : Lamps, Lamps.Lamp, Lamps.Ball, Lamps.Lens -> Lamps
	add = |{ block, words }, lamp, ball, lens| {
		number = block.len() // lamp_bytes
		across = tiles_of(ball.x, ball, lens.tan_x, lens.deep, columns)
		down = tiles_of(ball.y, ball, lens.tan_y, lens.deep, rows)
		# A flat view has the distance 1 everywhere.
		(near, middle, far) = if (lens.deep) (slice_of(ball.z - ball.radius), slice_of(ball.z), slice_of(ball.z + ball.radius)) else (0, 0, 0)
		span = 0 |> pack(across) |> pack(down) |> pack({ first: near, last: far })
		{
			block: block
				|> Put.vec3(lamp.at, lamp.range)
				|> Put.vec3(lamp.colour, lamp.outer)
				|> Put.vec3(lamp.toward, lamp.inner),
			words: chained(put_word(words, spans + number, span), heads + middle, number),
		}
	}

	## Puts the lamps in order and makes the masks. Call it before `put`.
	placed : Lamps -> Lamps
	placed = |{ block, words }| if (block.is_empty()) { block, words } else { block, words: place(words, 0, 0, 0) }

	## The bytes of `put` for `n` lamps.
	size : U64 -> U64
	size = |n| if (n == 0) 0 else 16 * ((parts * words_for(n) + slices + 3) // 4) + n * lamp_bytes

	## The masks, 1 word in each for 32 lamps, then the first and the last word with a bit for each slice,
	## and at the next multiple of 16 bytes the lamps.
	put : List(U8), Lamps -> List(U8)
	put = |b, l| {
		n = l.count()
		if n == 0 {
			b
		} else {
			size_of_mask = words_for(n)
			b
				|> put_masks(l.words, size_of_mask, 0)
				|> put_ends(l.words, size_of_mask, 0)
				|> Put.zeros(4 * ((4 - (parts * size_of_mask + slices) % 4) % 4))
				|> put_lamps(l, 0)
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

max_lamps : U64
max_lamps = 256

lamp_bytes : U64
lamp_bytes = 48

columns : U64
columns = 32

rows : U64
rows = 18

slices : U64
slices = 32

# The columns, then the rows, then the slices.
parts : U64
parts = columns + rows + slices

# The words of a mask with a bit for each of `max` lamps.
most_words : U64
most_words = 8

words_for : U64 -> U64
words_for = |n| (n + 31) // 32

# The places in `words`.
heads : U64
heads = parts * most_words

nexts : U64
nexts = heads + slices

spans : U64
spans = nexts + max_lamps

order : U64
order = spans + max_lamps

word_of : List(U32), U64 -> U32
word_of = |words, i| words.get(i) ?? 0

put_word : List(U32), U64, U32 -> List(U32)
put_word = |words, i, value| words.set(i, value) ?? crash "stage: a lamp is outside the masks"

# The masks and the chains.
zeroed : List(U32), U64 -> List(U32)
zeroed = |words, i| if (i == nexts) words else zeroed(put_word(words, i, 0), i + 1)

# Ten more bits of a span.
pack : U32, { first : U64, last : U64 } -> U32
pack = |span, { first, last }| span.shl_wrap(10) + (32 * first + last).to_u32_wrap()

# Put a lamp at the start of the chain `head`. The read comes first, so the list changes in place.
chained : List(U32), U64, U64 -> List(U32)
chained = |words, head, number| {
	before = word_of(words, head)
	put_word(put_word(words, head, number.to_u32_wrap() + 1), nexts + number, before)
}

# Give the lamps their `number`, slice by slice. `at` is the next one of the slice before `slice`, or 0.
place : List(U32), U64, U32, U64 -> List(U32)
place = |words, slice, at, number|
	if at != 0 {
		lamp = at.to_u64() - 1
		# These reads come before the list changes, so it changes in place.
		span = word_of(words, spans + lamp)
		before = word_of(words, nexts + lamp)
		end = |shift| span.shr_zf_wrap(shift).bitwise_and(31).to_u64()
		marked = put_word(words, order + number, at - 1)
			|> mark(number, end(25), end(20))
			|> mark(number, columns + end(15), columns + end(10))
			|> mark(number, columns + rows + end(5), columns + rows + end(0))
		place(marked, slice, before, number + 1)
	} else if slice == slices {
		words
	} else {
		place(words, slice + 1, word_of(words, heads + slice), number)
	}

# Set the bit of a lamp in the parts `i` to `last`.
mark : List(U32), U64, U64, U64 -> List(U32)
mark = |masks, number, i, last|
	if i > last {
		masks
	} else {
		at = i * most_words + number // 32
		mark(put_word(masks, at, word_of(masks, at).bitwise_or(1.U32.shl_wrap((number % 32).to_u8_wrap()))), number, i + 1, last)
	}

# The words that the lamps use.
put_masks : List(U8), List(U32), U64, U64 -> List(U8)
put_masks = |b, masks, words, i|
	if i >= parts * words {
		b
	} else {
		put_masks(Put.u32(b, word_of(masks, i // words * most_words + i % words)), masks, words, i + 1)
	}

# For each slice the first word with a bit, and the last one in the high half. A slice with no lamp has 1
# and 0, so its loop ends at once.
put_ends : List(U8), List(U32), U64, U64 -> List(U8)
put_ends = |b, masks, words, slice|
	if slice == slices {
		b
	} else {
		at = (columns + rows + slice) * most_words
		put_ends(Put.u32(b, ends_of(masks, at, words, 0, 1, 0)), masks, words, slice + 1)
	}

ends_of : List(U32), U64, U64, U64, U32, U32 -> U32
ends_of = |masks, at, words, w, first, last|
	if w == words {
		first + last.shl_wrap(16)
	} else if word_of(masks, at + w) == 0 {
		ends_of(masks, at, words, w + 1, first, last)
	} else {
		n = w.to_u32_wrap()
		ends_of(masks, at, words, w + 1, if (first > last) n else first, n)
	}

put_lamps : List(U8), Lamps, U64 -> List(U8)
put_lamps = |b, l, i|
	if i == l.count() {
		b
	} else {
		lamp = word_of(l.words, order + i).to_u64()
		put_lamps(b.concat(l.block.sublist({ start: lamp * lamp_bytes, len: lamp_bytes })), l, i + 1)
	}

# The slice in depth at a distance along the view: four for each doubling of the distance, from 1 on. The
# bits of the number give it, so the shader finds the same slice with no logarithm.
slice_of : F32 -> U64
slice_of = |depth| if (depth > 0) (depth.to_bits().shr_zf_wrap(21)).minus_saturated(508).to_u64().min(slices - 1) else 0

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

# The bytes for the shader.
shown : Lamps -> List(U8)
shown = |l| Lamps.put([], l.placed())

expect shown(Lamps.new({})) == [] and Lamps.size(0) == 0

# The words of a lamp come after the masks and their ends, which 2 words fill up to a multiple of 16 bytes.
expect {
	b = shown(Lamps.new({}).add(bulb, { x: 0, y: 0, z: 10, radius: 1 }, wide_lens))
	b.len() == 4 * 116 + 48
		and Lamps.size(1) == b.len()
		and List.repeat(0.U32, 12).map_with_index(|_, i| F32.from_bits(word(b, 116 + i))) == [1, 2, 3, 4, 5, 6, 7, -2, 0, 0, 0, -1]
}

# Whether lamp 0 is in the masks of a column, a row and a slice.
reaches : List(U8), U64, U64, U64 -> Bool
reaches = |b, x, y, z| word(b, x).bitwise_and(word(b, columns + y)).bitwise_and(word(b, columns + rows + z)) == 1

# The masks against a search: each point of the surface of a sphere that is in the picture lies in
# a marked cluster, for spheres at many places.
expect {
	var $ok = Bool.True
	var $i = 0.U32
	while $i < 60 {
		n = $i.to_f32()
		ball = { x: Math.sin(n * 2.3) * 9, y: Math.cos(n * 1.7) * 5, z: 4.5 + Math.sin(n) * 3, radius: 0.5 + (Math.cos(n * 3.1) + 1) * 0.9 }
		b = shown(Lamps.new({}).add(bulb, ball, wide_lens))
		var $j = 0.U32
		while $j < 200 {
			m = $j.to_f32()
			ring = Math.sin(m * 0.157)
			p = { x: ball.x + ball.radius * ring * Math.cos(m * 2.4), y: ball.y + ball.radius * ring * Math.sin(m * 2.4), z: ball.z + ball.radius * Math.cos(m * 0.157) }
			u = p.x / (p.z * wide_lens.tan_x)
			v = p.y / (p.z * wide_lens.tan_y)
			if p.z > 0.1 and u.abs() < 1 and v.abs() < 1 {
				$ok = $ok and reaches(b, tile(u, columns), tile(v, rows), slice_of(p.z))
			}
			$j = $j + 1
		}
		$i = $i + 1
	}
	$ok
}

# How many columns, rows and slices have the lamp.
lit_parts : Lamps.Ball, Lamps.Lens -> (U64, U64, U64)
lit_parts = |ball, l| {
	b = shown(Lamps.new({}).add(bulb, ball, l))
	marked = |from, n| List.repeat(0.U8, n).map_with_index(|_, i| word(b, from + i)).count_if(|mask| mask == 1)
	(marked(0, columns), marked(columns, rows), marked(columns + rows, slices))
}

# A small sphere in the middle, and one around the eye. In a flat view the distance has no effect.
expect lit_parts({ x: 0, y: 0, z: 10, radius: 0.5 }, wide_lens) == (2, 2, 2)
	and lit_parts({ x: 0, y: 0, z: 0.5, radius: 1 }, wide_lens) == (32, 18, 3)
	and lit_parts({ x: 0, y: 0, z: 7, radius: 9 }, { tan_x: 160, tan_y: 90, deep: Bool.False }) == (2, 2, 1)

# Four slices for each doubling of the distance. The first and the last one have no end.
expect [-1.F32, 0.2, 1, 1.2, 1.3, 2, 4, 200, 250, 9000].map(slice_of) == [0, 0, 0, 0, 1, 4, 8, 30, 31, 31]

# Lamp 33 has the first bit of the second words, and `clear` takes all away.
expect {
	whole = |l| l.add(bulb, { x: 0, y: 0, z: 0, radius: 1 }, wide_lens)
	small = |l| l.add(bulb, { x: 0, y: 0, z: 10, radius: 1 }, wide_lens)
	two = whole(whole(Lamps.new({})))
	many = List.repeat({}, 33).fold(Lamps.new({}), |l, _| whole(l))
	b = shown(many)
	word(shown(two), 49) == 3
		and (word(b, 0), word(b, 1), word(b, 98), word(b, 99)) == (0xFFFF_FFFF, 1, 0xFFFF_FFFF, 1)
		and b.len() == Lamps.size(33) and Lamps.size(33) == 4 * 196 + 33 * 48
		and many.clear().count() == 0 and shown(small(many.placed().clear())) == shown(small(Lamps.new({})))
}

# The lamps are in the order of their depth, with the last call first in a slice, and each has its bit in the
# slice where it is. A slice tells its first and its last word, and one with no lamp has 1 and 0.
expect {
	at = |l, x, z| l.add({ ..bulb, range: x }, { x: 0, y: 0, z, radius: 0.01 }, wide_lens)
	far = List.repeat({}, 32).fold(Lamps.new({}), |l, _| at(l, 2, 100))
	b = shown(at(at(at(far, 3, 9.9), 4, 3), 5, 9.9))
	range_of = |i| F32.from_bits(word(b, 196 + 12 * i + 3))
	slice = |z| columns + rows + slice_of(z)
	ends = |z| word(b, 164 + slice_of(z))
	[0.U64, 1, 2, 3, 34].map(range_of) == [4, 5, 3, 2, 2]
		and [3.F32, 9.9, 100].map(|z| (word(b, 2 * slice(z)), word(b, 2 * slice(z) + 1), ends(z))) == [(1, 0, 0), (6, 0, 0), (0xFFFF_FFF8, 7, 0x0001_0000)]
		and ends(30) == 1
		and word(shown(at(List.repeat({}, 32).fold(Lamps.new({}), |l, _| at(l, 2, 3)), 2, 100)), 164 + slice_of(100)) == 0x0001_0001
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
