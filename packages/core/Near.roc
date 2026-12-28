import Store

## The entities near a point, for games without physics: shots against rocks, a crowd that keeps
## its distance. A grid of cells over the positions of one store. The game fills it once per step
## and then asks it often:
##
##     Game.run("near", |g, _| g.over_with(near, |w| w.rocks, |n, rocks| n.fill(rocks)))
##     Game.each_out("shots", shots, |w| w.near, |shot, c, near, out| ..)
##
## The grid keeps the positions of the last `fill`. `Store.get` gives the entity of the present.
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
	zeros = if (n + 2 > starts.len()) List.repeat(0, buckets_for(n) + 2) else zeroed(starts)
	buckets = zeros.len() - 2
	counts = s.fold(zeros, |l, id, e| l.update(bucket_of(cell_of(cell, row_of(id, e)), buckets) + 2, |k| k + 1) ?? [])
	filled = s.fold(
		{ next: sums(counts), rows: resized(rows, n) },
		|{ next, rows: placed }, id, e| {
			row = row_of(id, e)
			b = bucket_of(cell_of(cell, row), buckets) + 1
			i = next.get(b) ?? 0
			{ next: next.set(b, i + 1) ?? [], rows: placed.set(i.to_u64(), row) ?? [] }
		},
	)
	{ cell, starts: filled.next, rows: filled.rows }
}

zeroed : List(U32) -> List(U32)
zeroed = |l| {
	n = l.len()
	var $l = l
	var $i = 0.U64
	while $i < n {
		$l = $l.set($i, 0) ?? []
		$i = $i + 1
	}
	$l
}

# Each number plus all numbers before it.
sums : List(U32) -> List(U32)
sums = |l| {
	n = l.len()
	var $l = l
	var $sum = 0.U32
	var $i = 0.U64
	while $i < n {
		$sum = $sum + ($l.get($i) ?? 0)
		$l = $l.set($i, $sum) ?? []
		$i = $i + 1
	}
	$l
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
