import gpu.Gfx

## Which tiles of the paint of a terrain are drawn in the atlas, and which to draw next. Level
## `count - 1` covers the map with 8 by 8 tiles, and each finer level has tiles of half the side,
## in a window of 8 by 8 around the point that the camera looks at. A tile has the slot
## (x % 8, z % 8) of its level. The GPU gets for each level the rectangle of the tiles that are
## drawn, so a pixel needs no search. bake.wgsl and baked.wgsl describe the atlas.
Baked := [].{

	## `side`: of the map in metres. `level`: the texels of a side of a level. `table` has the
	## number plus 1 of the tile of each slot, and `drawn` the `change` at which it was drawn.
	## `ready` has for each level x0, z0, x1 and z1 of a rectangle of drawn tiles, in tiles.
	State : { side : F32, level : U32, count : U32, table : List(U32), drawn : List(U32), change : U32, ready : List(U32) }

	## One tile to draw: its level and its place in tiles of that level.
	Tile : { k : U32, x : U32, z : U32 }

	## `level` is 512 or 1024. The finest level has a texel of about 1/64 m, and at most 6 levels
	## are used.
	new : F32, U32 -> Baked.State
	new = |side, level| {
		top = side / (8 * (level // 8 - 4).to_f32())
		count = levels(top, 1)
		slots = count.to_u64() * 64
		{ side, level, count, table: List.repeat(0, slots), drawn: List.repeat(0, slots), change: 1, ready: List.repeat(0, count.to_u64() * 4) }
	}

	## The paint changed: draw all tiles again. The old ones show until then.
	touch : Baked.State -> Baked.State
	touch = |s| { ..s, change: s.change + 1 }

	## The paint changed only inside of a box in metres: draw the tiles again that show a part of it.
	touch_in : Baked.State, { min : { x : F32, z : F32 }, max : { x : F32, z : F32 } } -> Baked.State
	touch_in = |s, box| {
		old = s.drawn.map_with_index(
			|change, at| {
				id = s.table.get(at) ?? 0
				if id == 0 {
					change
				} else {
					n = 8 * pow2(s.count - 1 - (at // 64).to_u32_wrap())
					span = s.side / n.to_f32()
					# The border of a tile shows what is beside it.
					more = 2 * span / content(s).to_f32()
					(x, z) = (((id - 1) % n).to_f32() * span, ((id - 1) // n).to_f32() * span)
					is_apart = box.max.x < x - more or box.min.x > x + span + more or box.max.z < z - more or box.min.z > z + span + more
					if (is_apart) change else 0
				}
			},
		)
		{ ..s, drawn: old }
	}

	## The texels of the atlas.
	atlas : Baked.State -> { width : U32, height : U32 }
	atlas = |s| { width: 2 * s.level, height: aux_top(s) + s.level // 2 * ((s.count + (s.count + 3) // 4 + 3) // 4) }

	## The table buffer as baked.wgsl reads it: 3 vectors of header and one rectangle for each
	## level, in metres. `rough` is the one roughness of the paint, or below 0 when it varies.
	table : Baked.State, F32 -> List(F32)
	table = |s, rough| {
		size = Baked.atlas(s)
		texel = s.side / (8 * content(s)).to_f32()
		head = [
			1 / texel, s.count.to_f32(), 1 / s.side, s.side,
			1 / size.width.to_f32(), 1 / size.height.to_f32(), s.level.to_f32(), aux_top(s).to_f32(),
			rough, 0, 0, 0,
		]
		head.concat(Baked.rects(s))
	}

	## The rectangles of `ready` in metres: the part of `table` that changes, at byte 48.
	rects : Baked.State -> List(F32)
	rects = |s| s.ready.map_with_index(|tiles, i| tiles.to_f32() * s.side / (8 * pow2(s.count - 1 - (i // 4).to_u32_wrap())).to_f32())

	## The tiles to draw in this frame, at most `budget`: those that are not there first, then
	## those of an old paint, coarse before fine and the middle before the rim. `focus` is the
	## point that the camera looks at, and `pixel` the metres of the nearest pixel. The first call
	## draws the coarsest level whole, so that the ground is never bare.
	plan : Baked.State, { x : F32, z : F32 }, F32, U64 -> (Baked.State, List(Baked.Tile))
	plan = |s0, focus, pixel, budget| {
		top = s0.count - 1
		finest_texel = s0.side / (8 * content(s0)).to_f32() / pow2(top).to_f32()
		finest = finer(pixel / finest_texel, 0, top)
		first = (s0.table.get(top.to_u64() * 64) ?? 0) == 0
		var $left = if (first) budget + 64 else budget
		var $s = s0
		var $tiles = []
		for stale in [Bool.False, Bool.True] {
			var $k = s0.count
			while $k > finest and $left > 0 {
				$k = $k - 1
				n = 8 * pow2(top - $k)
				span = s0.side / n.to_f32()
				first_x = window(focus.x / span, n)
				first_z = window(focus.z / span, n)
				for i in ring_order {
					x = first_x + i % 8
					z = first_z + i // 8
					at = ($k * 64 + z % 8 * 8 + x % 8).to_u64()
					id = z * n + x + 1
					there = ($s.table.get(at) ?? 0) == id
					wanted = if (stale) there and ($s.drawn.get(at) ?? 0) != $s.change else !there
					if wanted and $left > 0 {
						$left = $left - 1
						$s = put($s, at, id)
						$tiles = $tiles.append({ k: $k, x, z })
					}
				}
			}
		}
		(mark_ready($s, focus, $tiles), $tiles)
	}

	## The three squares of a tile as bake.wgsl reads them: 3 times 48 bytes.
	squares : Baked.State, Baked.Tile -> List(F32)
	squares = |s, { k, x, z }| {
		tile = s.level // 8
		cell = s.level // 2
		span = s.side / (8 * pow2(s.count - 1 - k)).to_f32()
		texel = span / content(s).to_f32()
		(sx, sz) = (x % 8, z % 8)
		aux = aux_top(s)
		square = s.count + k // 4
		size = Baked.atlas(s)
		one = |u, v, wide, kind, step, border|
			[u.to_f32(), v.to_f32(), wide.to_f32(), kind, x.to_f32() * span, z.to_f32() * span, step, border, size.width.to_f32(), size.height.to_f32(), 0, 0]
		one(k % 2 * s.level + sx * tile, k // 2 * s.level + sz * tile, tile, 0, texel, 2)
			.concat(one(k % 4 * cell + sx * tile // 2, k // 4 * cell + aux + sz * tile // 2, tile // 2, 1, 2 * texel, 1))
			.concat(one(
				square % 4 * cell + k % 2 * cell // 2 + sx * tile // 4,
				square // 4 * cell + aux + k // 2 % 2 * cell // 2 + sz * tile // 4,
				tile // 4,
				2,
				4 * texel,
				0.5,
			))
	}

	## The pipeline that draws the squares, from the source of a paint. Its group 0 reads the
	## data of the paint and then the squares.
	shape : Str, Str -> Gfx.Shape
	shape = |declared, source| {
		paint = { binding: 0, stages: BothStages, kind: Storage({ stride: 4 }) }
		squares_slot = { binding: 1, stages: BothStages, kind: Storage({ stride: 16 }) }
		{
			contract: 1,
			source: "${declared}\n${source}",
			vertex: "bake_vertex",
			fragment: "bake_fragment",
			buffers: [],
			groups: [[paint, squares_slot]],
			topology: Triangles,
			cull: None,
			depth: NoDepth,
			color_targets: [{ format: Rgba8, blend: Replace }],
		}
	}
}

content : Baked.State -> U32
content = |s| s.level // 8 - 4

aux_top : Baked.State -> U32
aux_top = |s| s.level * ((s.count + 1) // 2)

pow2 : U32 -> U32
pow2 = |n| 1.U32.shl_wrap(n.to_u8_wrap())

# Each finer level halves the texel, down to about 1/64 m.
levels : F32, U32 -> U32
levels = |texel, count| if (count == 6 or texel / 2 < 1 / 80) count else levels(texel / 2, count + 1)

# The finest level whose texel is not smaller than the pixel.
finer : F32, U32, U32 -> U32
finer = |texels, k, top| if (k < top and texels >= 2) finer(texels / 2, k + 1, top) else k

# The first of the 8 tiles of a window around `at`, in tiles, within the `n` of the map.
window : F32, U32 -> U32
window = |at, n| (at - 3.5).floor_to_i32_try().map_ok(|i| i.max(0).to_u32_wrap().min(n - 8)) ?? 0

put : Baked.State, U64, U32 -> Baked.State
put = |{ side, level, count, table, drawn, change, ready }, at, id|
	{ side, level, count, table: table.set(at, id) ?? [], drawn: drawn.set(at, change) ?? [], change, ready }

# The rectangle of each level after `tiles` were planned: the window when all of it is there.
# A new tile takes the slot of one outside of the window, so else what is left of the old
# rectangle in the window.
mark_ready : Baked.State, { x : F32, z : F32 }, List(Baked.Tile) -> Baked.State
mark_ready = |s, focus, tiles| {
	var $ready = s.ready
	for k in 0.U32..<s.count {
		n = 8 * pow2(s.count - 1 - k)
		span = s.side / n.to_f32()
		(x, z) = (window(focus.x / span, n), window(focus.z / span, n))
		whole = ring_order.all(
			|i| {
				(tx, tz) = (x + i % 8, z + i // 8)
				(s.table.get((k * 64 + tz % 8 * 8 + tx % 8).to_u64()) ?? 0) == tz * n + tx + 1
			},
		)
		at = k.to_u64() * 4
		before = $ready
		old = |j| before.get(at + j) ?? 0.U32
		rect = if (whole) {
			[x, z, x + 8, z + 8]
		} else if tiles.any(|t| t.k == k) {
			[old(0).max(x), old(1).max(z), old(2).min(x + 8), old(3).min(z + 8)]
		} else {
			[old(0), old(1), old(2), old(3)]
		}
		for j in [0.U64, 1, 2, 3] {
			$ready = $ready.set(at + j, rect.get(j) ?? 0) ?? []
		}
	}
	{ ..s, ready: $ready }
}

# The 64 places of a window, from the middle to the rim.
ring_order : List(U32)
ring_order = [27, 28, 35, 36, 18, 19, 20, 21, 26, 29, 34, 37, 42, 43, 44, 45, 9, 10, 11, 12, 13, 14, 17, 22, 25, 30, 33, 38, 41, 46, 49, 50, 51, 52, 53, 54, 0, 1, 2, 3, 4, 5, 6, 7, 8, 15, 16, 23, 24, 31, 32, 39, 40, 47, 48, 55, 56, 57, 58, 59, 60, 61, 62, 63]

# A map of 512 m has 6 levels, and the coarsest one covers it with 8 tiles of 124 texels.
expect {
	s = Baked.new(512, 1024)
	s.count == 6 and Baked.atlas(s) == { width: 2048, height: 4096 } and Baked.atlas(Baked.new(512, 512)) == { width: 1024, height: 2048 } and Baked.new(64, 1024).count == 3
}

# The first call draws the coarsest level whole and then `budget` tiles of the next, those next
# to the focus first. Then nothing is left in a still picture.
expect {
	(s1, first) = Baked.plan(Baked.new(512, 1024), { x: 256, z: 256 }, 0.2, 4)
	(s2, rest) = Baked.plan(s1, { x: 256, z: 256 }, 0.2, 1000)
	(_, still) = Baked.plan(s2, { x: 256, z: 256 }, 0.2, 1000)
	first.len() == 68 and first.keep_if(|t| t.k == 5).len() == 64 and first.drop_first(64).all(|t| t.k == 4 and t.x >= 7 and t.x <= 8 and t.z >= 7 and t.z <= 8) and !rest.is_empty() and rest.all(|t| t.k == 4 or t.k == 3) and still == []
}

# A move draws only the new column of each window, and a change of the paint draws all again,
# after the tiles that are not there.
expect {
	(s1, _) = Baked.plan(Baked.new(512, 1024), { x: 256, z: 256 }, 1, 1000)
	(s2, moved) = Baked.plan(s1, { x: 264, z: 256 }, 1, 1000)
	(_, again) = Baked.plan(Baked.touch(s2), { x: 264, z: 256 }, 1, 1000)
	moved == [] and again.len() == 64
}

# A change in a box draws only the tiles that meet it, also those with only their border in it.
expect {
	at = { x: 256, z: 256 }
	(s1, _) = Baked.plan(Baked.new(512, 1024), at, 1, 1000)
	again = |x0, x1| Baked.plan(Baked.touch_in(s1, { min: { x: x0, z: 100 }, max: { x: x1, z: 110 } }), at, 1, 1000).1
	place = |tiles| tiles.map(|t| (t.k, t.x, t.z))
	place(again(70, 80)) == [(5, 1, 1)] and place(again(65, 80)) == [(5, 1, 1), (5, 0, 1)] and place(again(-9, -5)) == []
		and Baked.plan(Baked.touch_in(Baked.new(512, 1024), { min: at, max: at }), at, 1, 0).1.len() == 64
}

# The window stays in the map at its edges, and a finer pixel asks for finer levels.
expect {
	(s1, _) = Baked.plan(Baked.new(512, 1024), { x: 0, z: 511 }, 0.01, 10000)
	(_, tiles) = Baked.plan(Baked.new(512, 1024), { x: -40, z: 900 }, 0.01, 10000)
	s1.table.count_if(|id| id != 0) == 384 and tiles.all(|t| t.x < 8 * 32 and t.z < 8 * 32 and (t.k != 5 or t.x < 8))
}

# The squares of different tiles, levels and kinds do not overlap.
expect {
	s = Baked.new(512, 1024)
	var $seen = []
	var $free = Bool.True
	for k in [0.U32, 1, 2, 3, 4, 5] {
		for (x, z) in [(0.U32, 0.U32), (1, 0), (0, 1), (7, 7)] {
			f = Baked.squares(s, { k, x, z })
			for at in [0.U64, 12, 24] {
				(u, v, w) = (f.get(at) ?? 0, f.get(at + 1) ?? 0, f.get(at + 2) ?? 0)
				$free = $free and !$seen.any(|(a, b, c)| u < a + c and a < u + w and v < b + c and b < v + w)
				$seen = $seen.append((u, v, w))
			}
		}
	}
	$free
}

# The squares of a tile stay in the atlas.
expect {
	s = Baked.new(512, 1024)
	size = Baked.atlas(s)
	all = List.map([0.U32, 1, 2, 3, 4, 5], |k| Baked.squares(s, { k, x: 7, z: 7 }))
	inside = all.all(|f| [0.U64, 12, 24].all(|at| (f.get(at) ?? 0) + (f.get(at + 2) ?? 0) <= size.width.to_f32() and (f.get(at + 1) ?? 0) + (f.get(at + 2) ?? 0) <= size.height.to_f32()))
	inside
}

# A level is ready where its window is whole. While a new window is drawn, only the part that it
# shares with the old one is, and a window that was jumped to is not ready at all.
expect {
	ready = |s, k| s.ready.sublist({ start: k * 4, len: 4 })
	(s1, _) = Baked.plan(Baked.new(512, 1024), { x: 200, z: 200 }, 0.2, 1000)
	(s2, _) = Baked.plan(s1, { x: 328, z: 200 }, 0.2, 8)
	(s3, _) = Baked.plan(s2, { x: 328, z: 200 }, 0.2, 1000)
	(s4, _) = Baked.plan(s3, { x: 400, z: 400 }, 0.2, 0)
	ready(s1, 5) == [0, 0, 8, 8] and ready(s1, 4) == [2, 2, 10, 10] and ready(s1, 0) == [0, 0, 0, 0]
		and ready(s2, 4) == [6, 2, 10, 10] and ready(s3, 4) == [6, 2, 14, 10] and ready(s4, 4) == [6, 2, 14, 10]
}

# The header of the table, and the rectangles in metres.
expect {
	(s, _) = Baked.plan(Baked.new(512, 1024), { x: 200, z: 200 }, 0.2, 1000)
	t = Baked.table(s, 0.5)
	t.len() == 36 and t.sublist({ start: 2, len: 2 }) == [1.F32 / 512, 512] and t.get(8) == Ok(0.5) and t.sublist({ start: 12 + 4 * 4, len: 4 }) == [64.F32, 64, 320, 320]
}
