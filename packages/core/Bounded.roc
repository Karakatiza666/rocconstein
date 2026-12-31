import Counts
import Store

## The `Near.Within` that `Near.within` makes: a grid over the ground of a world with edges. The
## rows are sorted by cell, row after row of cells, so the cells beside each other are one run.
Bounded :: {
	cell : F32,
	x : F32,
	z : F32,
	width : U64,
	height : U64,
	ground : Bool,
	starts : List(U32),
	rows : List(Bounded.Row),
}.{
	Row : { id : Store.Id, x : F32, y : F32, z : F32, bit : U32 }

	## An entity that a query found, with its place at the time of the fill.
	Found : { id : Store.Id, distance : F32, x : F32, y : F32, z : F32 }

	new : { cell : F32, x : F32, z : F32, width : U64, height : U64, room : U64 } -> Bounded
	new = |{ cell, x, z, width, height, room }|
		{ cell, x, z, width, height, ground: Bool.False, starts: List.repeat(0, width * height + 2), rows: List.with_capacity(room) }

	fill : Bounded, Store(e) -> Bounded where [e.pose : e -> Store.Pose]
	fill = |near, s| sort_in(near, s, Bool.False, |id, e| {
		at = e.pose()
		{ id, x: at.x, y: at.y, z: 0, bit: 1 }
	})

	fill3 : Bounded, Store(e) -> Bounded where [e.pose3 : e -> Store.Pose3]
	fill3 = |near, s| sort_in(near, s, Bool.True, |id, e| {
		at = e.pose3()
		{ id, x: at.x, y: at.y, z: at.z, bit: 1 }
	})

	## `fill` with a mark from 0 to 31 for each entity, such as its side. A set of marks is a
	## number with one bit for each mark: `marks: 6` takes the marks 1 and 2.
	fill_marked : Bounded, Store(e), (e -> U32) -> Bounded where [e.pose : e -> Store.Pose]
	fill_marked = |near, s, mark| sort_in(near, s, Bool.False, |id, e| {
		at = e.pose()
		{ id, x: at.x, y: at.y, z: 0, bit: bit_of(mark(e)) }
	})

	fill_marked3 : Bounded, Store(e), (e -> U32) -> Bounded where [e.pose3 : e -> Store.Pose3]
	fill_marked3 = |near, s, mark| sort_in(near, s, Bool.True, |id, e| {
		at = e.pose3()
		{ id, x: at.x, y: at.y, z: at.z, bit: bit_of(mark(e)) }
	})

	## As `Near.fold`: each entity at most `r` from the point, with its distance, of all marks.
	fold : Bounded, { x : F32, y : F32, r : F32 }, a, (a, Store.Id, F32 -> a) -> a
	fold = |near, { x, y, r }, init, f| near.fold3({ x, y, z: 0, r }, init, f)

	fold3 : Bounded, { x : F32, y : F32, z : F32, r : F32 }, a, (a, Store.Id, F32 -> a) -> a
	fold3 = |near, at, init, f| {
		if !(at.r >= 0) {
			return init
		}
		b = cells_within(near, at)
		var $acc = init
		var $cz = b.z0
		while $cz <= b.z1 {
			var $i = start_of(near, $cz * near.width + b.x0)
			end = start_of(near, $cz * near.width + b.x1 + 1)
			while $i < end {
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
			$cz = $cz + 1
		}
		$acc
	}

	## The nearest entity at most `r` from the point whose mark is in `marks` and for which
	## `keep` is true. Of entities at the same distance, the one in the cell with the lower
	## number, then the one that is first in the store. `keep` sees only entities that are
	## nearer than the best so far. The answer has the place at the time of the fill, so a step
	## that changes the store needs no look into it.
	nearest : Bounded, { x : F32, y : F32, r : F32, marks : U32 }, (Store.Id -> Bool) -> Try(Bounded.Found, [None])
	nearest = |near, { x, y, r, marks }, keep| near.nearest3({ x, y, z: 0, r, marks }, keep)

	nearest3 : Bounded, { x : F32, y : F32, z : F32, r : F32, marks : U32 }, (Store.Id -> Bool) -> Try(Bounded.Found, [None])
	nearest3 = |near, at, keep| {
		if !(at.r >= 0) {
			return Err(None)
		}
		cx = axis_in(at.x, near.x, near.cell, near.width)
		cz = axis_in(if (near.ground) at.z else at.y, near.z, near.cell, near.height)
		last = cx.max(near.width - 1 - cx).max(cz).max(near.height - 1 - cz)
		var $best = { distance: at.r, row: near.rows.len() }
		var $k = 0.U64
		# Ring `k` holds the cells that are `k` cells from that of the point. What is in it is
		# more than `k - 1` cells away; the margin covers the rounding of the cell of a point.
		while $k <= last and ($k < 2 or ($k - 1).to_f32() * near.cell - near.cell * 0.015625 <= $best.distance) {
			z0 = cz - cz.min($k)
			z1 = (cz + $k).min(near.height - 1)
			var $z = z0
			while $z <= z1 {
				if $z + $k == cz or $z == cz + $k {
					x0 = cx - cx.min($k)
					x1 = (cx + $k).min(near.width - 1)
					$best = closest(near, $z * near.width + x0, $z * near.width + x1, at, keep, $best)
				} else {
					if cx >= $k {
						c = $z * near.width + cx - $k
						$best = closest(near, c, c, at, keep, $best)
					}
					if cx + $k < near.width {
						c = $z * near.width + cx + $k
						$best = closest(near, c, c, at, keep, $best)
					}
				}
				$z = $z + 1
			}
			$k = $k + 1
		}
		match near.rows.get($best.row) {
			Ok(row) => Ok(found(row, $best.distance))
			Err(_) => Err(None)
		}
	}

	## The first entity on a straight way, such as that of a bullet: of those whose mark is in
	## `marks` and whose distance from the line is at most `r`, the one that comes first on the
	## way of length `far` from the point along the unit vector (`dx`, `dy`). `distance` is that
	## along the way.
	first : Bounded, { x : F32, y : F32, dx : F32, dy : F32, far : F32, r : F32, marks : U32 } -> Try(Bounded.Found, [None])
	first = |near, { x, y, dx, dy, far, r, marks }| on_way(near, { x, along: y, dx, dz: dy, far, r, marks })

	## `first` on the ground of a grid of `fill3`; the height of the entities does not count.
	first3 : Bounded, { x : F32, z : F32, dx : F32, dz : F32, far : F32, r : F32, marks : U32 } -> Try(Bounded.Found, [None])
	first3 = |near, { x, z, dx, dz, far, r, marks }| on_way(near, { x, along: z, dx, dz, far, r, marks })

	## Whether an entity of `marks` is at most `r` from the point. It stops at the first one.
	any : Bounded, { x : F32, y : F32, r : F32, marks : U32 } -> Bool
	any = |near, { x, y, r, marks }| near.any3({ x, y, z: 0, r, marks })

	any3 : Bounded, { x : F32, y : F32, z : F32, r : F32, marks : U32 } -> Bool
	any3 = |near, at| {
		if !(at.r >= 0) {
			return Bool.False
		}
		b = cells_within(near, { x: at.x, y: at.y, z: at.z, r: at.r })
		var $cz = b.z0
		while $cz <= b.z1 {
			var $i = start_of(near, $cz * near.width + b.x0)
			end = start_of(near, $cz * near.width + b.x1 + 1)
			while $i < end {
				match near.rows.get($i) {
					Ok(row) => {
						if row.bit.bitwise_and(at.marks) != 0 and distance(row, { x: at.x, y: at.y, z: at.z, r: at.r }) <= at.r {
							return Bool.True
						}
					}
					Err(_) => {}
				}
				$i = $i + 1
			}
			$cz = $cz + 1
		}
		Bool.False
	}

	## The way apart from the others of `marks` within `r`, for units that keep their
	## distance: the sum over each of them of the unit vector away from it, times `1 - d / r`.
	## `self` is the unit that asks. Two units at one point part along x.
	push : Bounded, { x : F32, y : F32, r : F32, marks : U32, self : Store.Id } -> { x : F32, y : F32 }
	push = |near, { x, y, r, marks, self }| {
		p = apart(near, { x, along: y, r, marks, self })
		{ x: p.x, y: p.along }
	}

	## `push` on the ground of a grid of `fill3`; the height of the units does not count.
	push3 : Bounded, { x : F32, z : F32, r : F32, marks : U32, self : Store.Id } -> { x : F32, z : F32 }
	push3 = |near, { x, z, r, marks, self }| {
		p = apart(near, { x, along: z, r, marks, self })
		{ x: p.x, z: p.along }
	}
}

bit_of : U32 -> U32
bit_of = |mark| (1.U32).shl_wrap(mark.to_u8_wrap())

# The cell of one axis, at the edge for what is outside and 0 for no number.
axis_in : F32, F32, F32, U64 -> U64
axis_in = |v, corner, cell, n| {
	at = (v - corner) / cell
	if at >= 1 {
		at.min((n - 1).to_f32()).floor_to_i32_try().map_ok(|i| i.to_u32_wrap().to_u64()) ?? 0
	} else {
		0
	}
}

# The cells that hold every entity at most `r` from the point. Moving a point to the edge does
# not take it farther from another, so this holds outside of the grid too.
cells_within : Bounded, { x : F32, y : F32, z : F32, r : F32 } -> { x0 : U64, z0 : U64, x1 : U64, z1 : U64 }
cells_within = |near, at| {
	along = if (near.ground) at.z else at.y
	{
		x0: axis_in(at.x - at.r, near.x, near.cell, near.width),
		z0: axis_in(along - at.r, near.z, near.cell, near.height),
		x1: axis_in(at.x + at.r, near.x, near.cell, near.width),
		z1: axis_in(along + at.r, near.z, near.cell, near.height),
	}
}

start_of : Bounded, U64 -> U64
start_of = |near, c| (near.starts.get(c) ?? 0).to_u64()

# A counting sort by cell, as `fill_with` sorts by bucket.
sort_in : Bounded, Store(e), Bool, (Store.Id, e -> Bounded.Row) -> Bounded
sort_in = |{ cell, x, z, width, height, ground: _, starts, rows }, s, ground, row_of| {
	n = s.len()
	cell_of_row : Bounded.Row -> U64
	cell_of_row = |row| axis_in(if (ground) row.z else row.y, z, cell, height) * width + axis_in(row.x, x, cell, width)
	counts = s.fold(Counts.zeroed(starts), |l, id, e| l.update(cell_of_row(row_of(id, e)) + 2, |k| k + 1) ?? [])
	filled = s.fold(
		{ next: Counts.sums(counts), rows: blank(rows, n) },
		|{ next, rows: placed }, id, e| {
			row = row_of(id, e)
			c = cell_of_row(row) + 1
			i = next.get(c) ?? 0
			{ next: next.set(c, i + 1) ?? [], rows: placed.set(i.to_u64(), row) ?? [] }
		},
	)
	{ cell, x, z, width, height, ground, starts: filled.next, rows: filled.rows }
}

blank : List(Bounded.Row), U64 -> List(Bounded.Row)
blank = |rows, n| {
	var $l = rows.clear()
	var $i = 0.U64
	while $i < n {
		$l = $l.append({ id: Store.Id.none, x: 0, y: 0, z: 0, bit: 0 })
		$i = $i + 1
	}
	$l
}

# The best of `best` and the entities of the cells `first` to `last`, which are in one row.
closest : Bounded, U64, U64, { x : F32, y : F32, z : F32, r : F32, marks : U32 }, (Store.Id -> Bool), { distance : F32, row : U64 } -> { distance : F32, row : U64 }
closest = |near, first, last, at, keep, best| {
	var $best = best
	var $i = start_of(near, first)
	end = start_of(near, last + 1)
	while $i < end {
		match near.rows.get($i) {
			Ok(row) => {
				if row.bit.bitwise_and(at.marks) != 0 {
					d = distance(row, { x: at.x, y: at.y, z: at.z, r: at.r })
					if (d < $best.distance or (d == $best.distance and $i < $best.row)) and keep(row.id) {
						$best = { distance: d, row: $i }
					}
				}
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	$best
}

apart : Bounded, { x : F32, along : F32, r : F32, marks : U32, self : Store.Id } -> { x : F32, along : F32 }
apart = |near, { x, along, r, marks, self }| {
	var $x = 0.F32
	var $along = 0.F32
	if !(r > 0) {
		return { x: $x, along: $along }
	}
	b = cells_within(near, { x, y: along, z: along, r })
	var $cz = b.z0
	while $cz <= b.z1 {
		var $i = start_of(near, $cz * near.width + b.x0)
		end = start_of(near, $cz * near.width + b.x1 + 1)
		while $i < end {
			match near.rows.get($i) {
				Ok(row) => {
					dx = x - row.x
					dz = along - (if (near.ground) row.z else row.y)
					d2 = dx * dx + dz * dz
					if d2 < r * r and row.bit.bitwise_and(marks) != 0 and row.id != self {
						if d2 > 0 {
							d = d2.sqrt()
							part = (1 - d / r) / d
							$x = $x + dx * part
							$along = $along + dz * part
						} else {
							$x = $x + (if (self.key() < row.id.key()) -1 else 1)
						}
					}
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		$cz = $cz + 1
	}
	{ x: $x, along: $along }
}

distance : Bounded.Row, { x : F32, y : F32, z : F32, r : F32 } -> F32
distance = |row, at| {
	dx = row.x - at.x
	dy = row.y - at.y
	dz = row.z - at.z
	(dx * dx + dy * dy + dz * dz).sqrt()
}

found : Bounded.Row, F32 -> Bounded.Found
found = |row, far| { id: row.id, distance: far, x: row.x, y: row.y, z: row.z }

# Points on the way, one cell apart, and the cells around each of them. The best is final when it
# is behind the part of the way that the points so far cover.
on_way : Bounded, { x : F32, along : F32, dx : F32, dz : F32, far : F32, r : F32, marks : U32 } -> Try(Bounded.Found, [None])
on_way = |near, { x, along, dx, dz, far, r, marks }| {
	if !(r >= 0 and far >= 0) {
		return Err(None)
	}
	around = r + near.cell / 2
	var $best = { distance: far, row: near.rows.len() }
	var $at = 0.F32
	while $at - near.cell / 2 <= $best.distance {
		px = x + dx * $at
		pz = along + dz * $at
		b = cells_within(near, { x: px, y: pz, z: pz, r: around })
		var $cz = b.z0
		while $cz <= b.z1 {
			var $i = start_of(near, $cz * near.width + b.x0)
			end = start_of(near, $cz * near.width + b.x1 + 1)
			while $i < end {
				match near.rows.get($i) {
					Ok(row) => {
						ex = row.x - x
						ez = (if (near.ground) row.z else row.y) - along
						ahead = ex * dx + ez * dz
						off = (ex * dz - ez * dx).abs()
						if row.bit.bitwise_and(marks) != 0 and ahead >= 0 and off <= r and (ahead < $best.distance or (ahead == $best.distance and $i < $best.row)) {
							$best = { distance: ahead, row: $i }
						}
					}
					Err(_) => {}
				}
				$i = $i + 1
			}
			$cz = $cz + 1
		}
		$at = $at + near.cell
	}
	match near.rows.get($best.row) {
		Ok(row) => Ok(found(row, $best.distance))
		Err(_) => Err(None)
	}
}
