import Bounded
import Counts
import Store

## The entities near a point, for games without physics: shots against rocks, a crowd that keeps
## its distance. A grid of cells over the positions of one store. The game fills it once per step
## and then asks it often:
##
##     Game.run("near", |g, _| g.over_with(near, |w| w.rocks, |n, rocks| n.fill(rocks)))
##     Game.each_out("shots", shots, |w| w.near, |shot, c, near, out| ..)
##
## The grid keeps the positions of the last `fill`. `Store.get` gives the entity of the present.
##
## A world with edges takes `Near.within`: its `Near.Within` answers the same questions faster,
## and also `nearest`, `first`, `any` and `push`, with a mark for each entity.
Near :: { cell : F32, starts : List(U32), rows : List(Near.Row) }.{
	Row : { id : Store.Id, x : F32, y : F32, z : F32 }

	## `cell`: the side of a cell, above 0. The usual search radius is a good value. `room`: the
	## entities that fit before `fill` allocates.
	new : { cell : F32, room : U64 } -> Near
	new = |{ cell, room }| {
		if !(cell > 0) {
			crash "Near.new: `cell` must be above 0"
		}
		{ cell, starts: List.repeat(0, buckets_for(room) + 2), rows: List.with_capacity(room) }
	}

	## The entities of `s` in place of those before.
	fill : Near, Store(e) -> Near where [e.pose : e -> Store.Pose]
	fill = |near, s| fill_with(near, s, |id, e| {
		at = e.pose()
		{ id, x: at.x, y: at.y, z: 0 }
	})

	## `fill` for entities in 3D.
	fill3 : Near, Store(e) -> Near where [e.pose3 : e -> Store.Pose3]
	fill3 = |near, s| fill_with(near, s, |id, e| {
		at = e.pose3()
		{ id, x: at.x, y: at.y, z: at.z }
	})

	## Each entity at most `r` from the point, with its distance. The order depends only on the
	## store and the point.
	fold : Near, { x : F32, y : F32, r : F32 }, a, (a, Store.Id, F32 -> a) -> a
	fold = |near, { x, y, r }, init, f| near.fold3({ x, y, z: 0, r }, init, f)

	## `fold` for entities in 3D.
	fold3 : Near, { x : F32, y : F32, z : F32, r : F32 }, a, (a, Store.Id, F32 -> a) -> a
	fold3 = |near, at, init, f| {
		if !(at.r >= 0) {
			return init
		}
		match block_of(near.cell, at) {
			Ok(b) => if b.nx * b.ny * b.nz <= near.rows.len() {
				var $acc = init
				var $k = 0.U64
				n = b.nx * b.ny * b.nz
				while $k < n {
					c = {
						x: b.x + ($k % b.nx).to_i64_wrap(),
						y: b.y + ($k // b.nx % b.ny).to_i64_wrap(),
						z: b.z + ($k // (b.nx * b.ny)).to_i64_wrap(),
					}
					$acc = fold_cell(near, c, at, $acc, f)
					$k = $k + 1
				}
				$acc
			} else {
				fold_all(near, at, init, f)
			}
			# A cell outside of I32: `cell_of` puts such entities elsewhere, so ask all.
			Err(_) => fold_all(near, at, init, f)
		}
	}

	## The grid of a world with edges: `width` by `height` cells of side `cell` from the corner
	## (`x`, `z`), over x and y of `fill`, over x and z of `fill3`. An entity outside goes to the
	## nearest cell of the edge, and its distances stay exact. `room` is as for `new`.
	within : { cell : F32, x : F32, z : F32, width : U32, height : U32, room : U64 } -> Near.Within
	within = |{ cell, x, z, width, height, room }| {
		if !(cell > 0) {
			crash "Near.within: `cell` must be above 0"
		}
		n = width.to_u64() * height.to_u64()
		if n == 0 or n > 0x40_0000 {
			crash "Near.within: the grid must have 1 to 4,194,304 cells"
		}
		Bounded.new({ cell, x, z, width: width.to_u64(), height: height.to_u64(), room })
	}

	## Every mark, for `marks` of `nearest`, `first`, `any` and `push`.
	all_marks : U32
	all_marks = 0xFFFF_FFFF

	## The grid of `within`, with the marks of its entities.
	Within : Bounded
}

Cell : { x : I64, y : I64, z : I64 }

Block : { x : I64, y : I64, z : I64, nx : U64, ny : U64, nz : U64 }

# The cells that the sphere touches.
block_of : F32, { x : F32, y : F32, z : F32, r : F32 } -> Try(Block, [OutOfRange])
block_of = |side, { x, y, z, r }| {
	(x0, nx) = span(side, x, r)?
	(y0, ny) = span(side, y, r)?
	(z0, nz) = span(side, z, r)?
	Ok({ x: x0, y: y0, z: z0, nx, ny, nz })
}

# The first cell from `v - r` to `v + r` on one axis, and the number of cells, at most 2^20: more
# in each axis would overflow the product.
span : F32, F32, F32 -> Try((I64, U64), [OutOfRange])
span = |side, v, r| {
	first = ((v - r) / side).floor_to_i32_try()?.to_i64()
	last = ((v + r) / side).floor_to_i32_try()?.to_i64()
	n = (last - first + 1).to_u64_wrap()
	if (n > 0x10_0000) Err(OutOfRange) else Ok((first, n))
}

axis : F32, F32 -> I64
axis = |side, v| ((v / side).floor_to_i32_try() ?? 0).to_i64()

cell_of : F32, Near.Row -> Cell
cell_of = |side, row| { x: axis(side, row.x), y: axis(side, row.y), z: axis(side, row.z) }

# The bucket of a cell among `n`, a power of 2. Different cells can share a bucket.
bucket_of : Cell, U64 -> U64
bucket_of = |c, n| {
	h = c.x.to_u64_wrap().times_wrap(0x9E37_79B9_7F4A_7C15)
		.bitwise_xor(c.y.to_u64_wrap().times_wrap(0xC2B2_AE3D_27D4_EB4F))
		.bitwise_xor(c.z.to_u64_wrap().times_wrap(0x1656_67B1_9E37_79F9))
	h.bitwise_xor(h.shr_zf_wrap(32)).bitwise_and(n - 1)
}

# The power of 2 that is at least `room`.
buckets_for : U64 -> U64
buckets_for = |room| {
	var $n = 16.U64
	while $n < room {
		$n = $n * 2
	}
	$n
}

# A counting sort of the entities by bucket. During the sort, `starts[b + 1]` is the place of the
# next row of bucket b. After it, bucket b has the rows from `starts[b]` to `starts[b + 1] - 1`.
fill_with : Near, Store(e), (Store.Id, e -> Near.Row) -> Near
fill_with = |{ cell, starts, rows }, s, row_of| {
	n = s.len()
	zeros = if (n + 2 > starts.len()) List.repeat(0, buckets_for(n) + 2) else Counts.zeroed(starts)
	buckets = zeros.len() - 2
	counts = s.fold(zeros, |l, id, e| l.update(bucket_of(cell_of(cell, row_of(id, e)), buckets) + 2, |k| k + 1) ?? [])
	filled = s.fold(
		{ next: Counts.sums(counts), rows: resized(rows, n) },
		|{ next, rows: placed }, id, e| {
			row = row_of(id, e)
			b = bucket_of(cell_of(cell, row), buckets) + 1
			i = next.get(b) ?? 0
			{ next: next.set(b, i + 1) ?? [], rows: placed.set(i.to_u64(), row) ?? [] }
		},
	)
	{ cell, starts: filled.next, rows: filled.rows }
}

# `n` rows of any content in the memory of `rows`.
resized : List(Near.Row), U64 -> List(Near.Row)
resized = |rows, n| {
	var $l = rows.clear()
	var $i = 0.U64
	while $i < n {
		$l = $l.append({ id: Store.Id.none, x: 0, y: 0, z: 0 })
		$i = $i + 1
	}
	$l
}

fold_cell : Near, Cell, { x : F32, y : F32, z : F32, r : F32 }, a, (a, Store.Id, F32 -> a) -> a
fold_cell = |near, c, at, init, f| {
	b = bucket_of(c, near.starts.len() - 2)
	end = (near.starts.get(b + 1) ?? 0).to_u64()
	var $acc = init
	var $i = (near.starts.get(b) ?? 0).to_u64()
	while $i < end {
		match near.rows.get($i) {
			Ok(row) => {
				d = distance(row, at)
				if d <= at.r and cell_of(near.cell, row) == c {
					$acc = f($acc, row.id, d)
				}
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	$acc
}

fold_all : Near, { x : F32, y : F32, z : F32, r : F32 }, a, (a, Store.Id, F32 -> a) -> a
fold_all = |near, at, init, f| {
	n = near.rows.len()
	var $acc = init
	var $i = 0.U64
	while $i < n {
		match near.rows.get($i) {
			Ok(row) => {
				d = distance(row, at)
				if d <= at.r {
					$acc = f($acc, row.id, d)
				}
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	$acc
}

distance : Near.Row, { x : F32, y : F32, z : F32, r : F32 } -> F32
distance = |row, at| {
	dx = row.x - at.x
	dy = row.y - at.y
	dz = row.z - at.z
	(dx * dx + dy * dy + dz * dz).sqrt()
}

# ------------------------------------------------------------ tests

Dot := { x : F32, y : F32, z : F32 }.{
	pose : Dot -> Store.Pose
	pose = |d| { x: d.x, y: d.y, angle: 0 }

	pose3 : Dot -> Store.Pose3
	pose3 = |d| { x: d.x, y: d.y, z: d.z, qx: 0, qy: 0, qz: 0, qw: 1 }
}

# `n` points without order in a box of 20 m around the origin.
scatter : U64 -> List(Dot)
scatter = |n| {
	var $l = []
	var $h = 12345.U32
	var $i = 0.U64
	next = |h| h.times_wrap(1664525).plus_wrap(1013904223)
	at = |h| h.shr_zf_wrap(12).to_f32() / 0x10_0000 * 20 - 10
	while $i < n {
		a = next($h)
		b = next(a)
		c = next(b)
		$l = $l.append({ x: at(a), y: at(b), z: at(c) })
		$h = c
		$i = $i + 1
	}
	$l
}

flat : List(Dot) -> Store(Dot)
flat = |l| l.fold(Store.with_capacity(4), |s, d| s.spawn(d).0)

deep : List(Dot) -> Store(Dot)
deep = |l| l.fold(Store.with_capacity3(4), |s, d| s.spawn3(d).0)

sorted : List(U64) -> List(U64)
sorted = |l| l.sort_with(|a, b| if (a < b) Before else if (a > b) After else Same)

keys2 : Near, { x : F32, y : F32, r : F32 } -> List(U64)
keys2 = |near, at| sorted(near.fold(at, [], |l, id, _| l.append(id.key())))

keys3 : Near, { x : F32, y : F32, z : F32, r : F32 } -> List(U64)
keys3 = |near, at| sorted(near.fold3(at, [], |l, id, _| l.append(id.key())))

# The keys that a test of every entity gives.
slow2 : Store(Dot), { x : F32, y : F32, r : F32 } -> List(U64)
slow2 = |s, at| sorted(s.fold([], |l, id, d| if (((d.x - at.x) * (d.x - at.x) + (d.y - at.y) * (d.y - at.y)).sqrt() <= at.r) l.append(id.key()) else l))

slow3 : Store(Dot), { x : F32, y : F32, z : F32, r : F32 } -> List(U64)
slow3 = |s, at| sorted(s.fold([], |l, id, d| if (((d.x - at.x) * (d.x - at.x) + (d.y - at.y) * (d.y - at.y) + (d.z - at.z) * (d.z - at.z)).sqrt() <= at.r) l.append(id.key()) else l))

# The grid agrees with a test of every entity: small, usual, large and huge radius, also from
# outside of the points. The room of 4 is too small for the 300 points, so the grid grows.
expect {
	s = flat(scatter(300))
	near = Near.new({ cell: 2, room: 4 }).fill(s)
	[0, 0.5, 2, 5, 19, 1000].all(|r| scatter(20).concat([{ x: 40, y: 0, z: 0 }]).all(|d| {
		at = { x: d.x, y: d.y, r }
		keys2(near, at) == slow2(s, at)
	}))
}

expect {
	s = deep(scatter(300))
	near = Near.new({ cell: 2, room: 300 }).fill3(s)
	[0, 0.5, 2, 5, 1000].all(|r| scatter(20).all(|d| {
		at = { x: d.x, y: d.y, z: d.z, r }
		keys3(near, at) == slow3(s, at)
	}))
}

# A new fill replaces the old one, also with fewer entities and with none.
expect {
	near = Near.new({ cell: 2, room: 8 }).fill(flat(scatter(50)))
	few = near.fill(flat(scatter(3)))
	none = few.fill(flat([]))
	all = { x: 0, y: 0, r: 100 }
	keys2(near, all).len() == 50 and keys2(few, all) == [1, 0x1_0000_0001, 0x2_0000_0001] and keys2(none, all) == [] and keys2(Near.new({ cell: 1, room: 0 }), all) == []
}

# The distance, and the limit itself is in.
expect {
	near = Near.new({ cell: 1, room: 4 }).fill(flat([{ x: 3, y: 4, z: 9 }]))
	dist = |r| near.fold({ x: 0, y: 0, r }, [], |l, _, d| l.append(d))
	dist(5) == [5] and dist(4.99) == []
}

# Positions that no cell holds are found, and a radius that is no number finds nothing.
expect {
	near = Near.new({ cell: 0.001, room: 4 }).fill(flat([{ x: 1e12, y: 0, z: 0 }, { x: 0, y: 0, z: 0 }]))
	nan = 0.F32 / 0
	keys2(near, { x: 1e12, y: 0, r: 1 }) == [1] and keys2(near, { x: 0, y: 0, r: 0.001 }) == [0x1_0000_0001]
		and keys2(near, { x: 0, y: 0, r: -1 }) == [] and keys2(near, { x: 0, y: 0, r: nan }) == [] and keys2(near, { x: nan, y: 0, r: 1 }) == []
}

# A `Within` over a part of the points agrees with a test of every entity, also for points that
# are outside of its cells, and with `Near` in the plane of `fill` and of `fill3`.
expect {
	dots = scatter(300)
	s = flat(dots)
	d = deep(dots)
	two = Near.within({ cell: 2, x: -6, z: -4, width: 5, height: 4, room: 4 }).fill(s)
	three = Near.within({ cell: 1.5, x: -6, z: -4, width: 9, height: 3, room: 300 }).fill3(d)
	[0, 0.5, 2, 5, 19, 1000].all(|r| scatter(20).concat([{ x: 40, y: -40, z: 40 }]).all(|p| {
		at = { x: p.x, y: p.y, r }
		at3 = { x: p.x, y: p.y, z: p.z, r }
		sorted(two.fold(at, [], |l, id, _| l.append(id.key()))) == slow2(s, at)
			and sorted(three.fold3(at3, [], |l, id, _| l.append(id.key()))) == slow3(d, at3)
	}))
}

# The mark of a dot in the tests: 0 to 2.
mark_of : Dot -> U32
mark_of = |d| ((d.x + d.y + 20) * 7).floor_to_i32_try().map_ok(|v| v.to_u32_wrap() % 3) ?? 0

# The nearest by a test of every entity: the distance, and the keys at that distance.
slow_nearest : Store(Dot), Dot, F32, U32, (Store.Id -> Bool) -> Try(F32, [None])
slow_nearest = |s, p, r, marks, keep| {
	best = s.fold(-1.F32, |b, id, dot| {
		d = ((dot.x - p.x) * (dot.x - p.x) + (dot.y - p.y) * (dot.y - p.y) + (dot.z - p.z) * (dot.z - p.z)).sqrt()
		if d <= r and (1.U32).shl_wrap(mark_of(dot).to_u8_wrap()).bitwise_and(marks) != 0 and keep(id) and (b < 0 or d < b) d else b
	})
	if (best < 0) Err(None) else Ok(best)
}

# `nearest3` and `any3` agree with a test of every entity: marks, a filter, a small and a large
# radius, and points outside of the grid.
expect {
	s = deep(scatter(300))
	near = Near.within({ cell: 1, x: -7, z: -5, width: 12, height: 11, room: 300 }).fill_marked3(s, mark_of)
	keep = |id| id.parts().slot % 2 == 0
	[0, 0.7, 2, 6, 1000].all(|r| scatter(40).concat([{ x: -30, y: 0, z: 25 }]).all(|p| {
		[1, 6, 7, 0].all(|marks| {
			want = slow_nearest(s, p, r, marks, keep)
			got = near.nearest3({ x: p.x, y: p.y, z: p.z, r, marks }, keep)
			same = match got {
				Ok(n) => want == Ok(n.distance) and keep(n.id) and s.get(n.id).map_ok(|dot| (1.U32).shl_wrap(mark_of(dot).to_u8_wrap()).bitwise_and(marks) != 0) == Ok(Bool.True)
				Err(None) => want == Err(None)
			}
			same and near.any3({ x: p.x, y: p.y, z: p.z, r, marks }) == slow_nearest(s, p, r, marks, |_| Bool.True).is_ok()
		})
	}))
}

# At the same distance the cell with the lower number wins, then the first of the store.
expect {
	s = flat([{ x: 3, y: 1, z: 0 }, { x: 1, y: 3, z: 0 }, { x: 1, y: -1, z: 0 }, { x: -1, y: 1, z: 0 }, { x: -1, y: 1, z: 0 }])
	near = Near.within({ cell: 2, x: -4, z: -4, width: 5, height: 5, room: 8 }).fill(s)
	won = near.nearest({ x: 1, y: 1, r: 5, marks: Near.all_marks }, |_| Bool.True)
	second = near.nearest({ x: 1, y: 1, r: 5, marks: Near.all_marks }, |id| id.parts().slot != 2)
	won.map_ok(|n| n.id.parts().slot) == Ok(2) and second.map_ok(|n| n.id.parts().slot) == Ok(3)
}

# A nearer entity two cells away wins over one in the cell beside.
expect {
	s = flat([{ x: 2.9, y: 1, z: 0 }, { x: 8.05, y: 1, z: 0 }])
	near = Near.within({ cell: 2, x: 0, z: 0, width: 8, height: 1, room: 2 }).fill(s)
	near.nearest({ x: 5.9, y: 1, r: 9, marks: Near.all_marks }, |_| Bool.True).map_ok(|n| n.id.parts().slot) == Ok(1)
}

# The first on a straight way by a test of every entity: how far along, and its place.
slow_first : Store(Dot), Dot, { x : F32, z : F32 }, F32, F32, U32 -> Try({ distance : F32, x : F32, z : F32 }, [None])
slow_first = |s, p, dir, far, r, marks| s.fold(
	Err(None),
	|best, _, dot| {
		ahead = (dot.x - p.x) * dir.x + (dot.z - p.z) * dir.z
		off = ((dot.x - p.x) * dir.z - (dot.z - p.z) * dir.x).abs()
		nearer = match best {
			Ok(b) => ahead < b.distance
			Err(None) => Bool.True
		}
		if (1.U32).shl_wrap(mark_of(dot).to_u8_wrap()).bitwise_and(marks) != 0 and ahead >= 0 and ahead <= far and off <= r and nearer {
			Ok({ distance: ahead, x: dot.x, z: dot.z })
		} else {
			best
		}
	},
)

# `first3` agrees with a test of every entity in 8 directions: marks, a thin and a wide way, a
# short and a long one, and ways that start outside of the grid.
expect {
	s = deep(scatter(300))
	near = Near.within({ cell: 1.5, x: -7, z: -5, width: 9, height: 8, room: 300 }).fill_marked3(s, mark_of)
	dirs = [{ x: 1, z: 0 }, { x: 0, z: 1 }, { x: -1, z: 0 }, { x: 0, z: -1 }, { x: 0.6, z: 0.8 }, { x: -0.8, z: 0.6 }, { x: 0.8, z: -0.6 }, { x: -0.6, z: -0.8 }]
	scatter(30).concat([{ x: -30, y: 0, z: 25 }]).all(|p| dirs.all(|dir| [(3, 0.2), (40, 0.4), (40, 2.5)].all(|(far, r)| [1, 6, 0].all(|marks| {
		want = slow_first(s, p, dir, far, r, marks)
		near.first3({ x: p.x, z: p.z, dx: dir.x, dz: dir.z, far, r, marks }).map_ok(|n| { distance: n.distance, x: n.x, z: n.z }) == want
	}))))
}

# The plane has the same way with y, and an entity behind the start or past the end is no hit.
expect {
	s = flat([{ x: 1, y: 5, z: 0 }, { x: 1.3, y: 9, z: 0 }, { x: 1, y: 1, z: 0 }])
	near = Near.within({ cell: 2, x: 0, z: 0, width: 8, height: 8, room: 8 }).fill(s)
	from = |y, far| near.first({ x: 1.2, y, dx: 0, dy: 1, far, r: 0.4, marks: Near.all_marks }).map_ok(|n| (n.id.parts().slot, n.y))
	# The last piece of the way is half of a cell long, and only it reads the last cell.
	end = Near.within({ cell: 2, x: 0, z: 0, width: 8, height: 8, room: 8 }).fill(flat([{ x: 1, y: 10.3, z: 0 }]))
	end.first({ x: 1, y: 0.5, dx: 0, dy: 1, far: 9.9, r: 0.3, marks: Near.all_marks }).is_ok()
		and from(2, 20) == Ok((0, 5)) and from(5.5, 20) == Ok((1, 9)) and from(2, 2.5) == Err(None) and from(9.5, 20) == Err(None) and from(2, -1) == Err(None)
}

# The push away: from each side, more when nearer, not from itself, not from other marks, and
# two at one point part.
expect {
	s = flat([{ x: 0, y: 0, z: 0 }, { x: 1, y: 0, z: 0 }, { x: 0, y: -0.5, z: 0 }, { x: 9, y: 9, z: 0 }, { x: 9, y: 9, z: 0 }])
	near = Near.within({ cell: 2, x: 0, z: 0, width: 8, height: 8, room: 8 }).fill(s)
	ids = s.fold([], |l, id, _| l.append(id))
	id = |i| ids.get(i) ?? Store.Id.none
	at = |x, y, i| near.push({ x, y, r: 2, marks: Near.all_marks, self: id(i) })
	at(0, 0, 0) == { x: -0.5, y: 0.75 } and at(9, 9, 3) == { x: -1, y: 0 } and at(9, 9, 4) == { x: 1, y: 0 }
		and near.push({ x: 0, y: 0, r: 2, marks: 2, self: id(0) }) == { x: 0, y: 0 } and near.push({ x: 0, y: 0, r: 0, marks: 1, self: id(0) }) == { x: 0, y: 0 }
}

# A new fill replaces the old one, and positions that are no number land in a cell.
expect {
	near = Near.within({ cell: 1, x: 0, z: 0, width: 4, height: 4, room: 0 }).fill(flat(scatter(50)))
	none = near.fill(flat([]))
	nan = 0.F32 / 0
	all = { x: 0, y: 0, r: 100, marks: Near.all_marks }
	near.any(all) and !none.any(all) and !near.any({ ..all, x: nan }) and !near.any({ ..all, r: nan })
		and near.nearest({ ..all, r: -1 }, |_| Bool.True) == Err(None) and near.fold({ x: 0, y: 0, r: nan }, 0, |n, _, _| n + 1) == 0
}
