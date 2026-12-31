import Cut
import Exact
import Tris

## Where the units of one class can walk: the cost of each triangle and the corners that they can
## walk around. A point that lies between two walls has a corner on each side, so no cost passes
## between houses that touch in a point.
Net :: {
	# 4 words for each triangle: the numbers of its three corners, and its cost with bits above it. The
	# cost is the time for a metre, 256 on ground with 100 percent. 0 is a wall. Bits 16 to 18: a
	# unit of this class cannot cross that side. Bit 19: a wall for all, not only for wide units. Bits
	# 20 to 22: the corner lies at a wall or a closed side. Bits 23 to 25: it lies at a wall for all.
	# Bits 26 to 28: a unit cannot pass between the corner and a wall across from it, so the triangles
	# to the left and to the right of this one have other corners there. Bits 29 to 31: a unit
	# cannot walk along that side from one end to the other, because two walls are too near there.
	words : List(I32),
	# For each corner number the place 4 t + k where its triangles begin, in left turn. -1: free.
	first : List(I32),
	# x and z of each corner in metres.
	xz : List(F64),
	free : List(I32),
	touched : List(I32),
	# Of a unit, in metres.
	radius : F64,
}.{
	new : Cut, F32, (I32 -> I32) -> Net
	new = |cut, radius, cost_of| {
		all = List.repeat(0.I32, cut.tris().len().to_u64_wrap()).map_with_index(|_, i| i.to_i32_wrap())
		Net.update({ words: [], first: [], xz: [], free: [], touched: [], radius: radius.to_f64() }, cut, all, cost_of)
	}

	none : Net
	none = { words: [], first: [], xz: [], free: [], touched: [], radius: 0 }

	words : Net -> List(I32)
	words = |n| n.words

	first : Net -> List(I32)
	first = |n| n.first

	xz : Net -> List(F64)
	xz = |n| n.xz

	## The corners that the last `update` made or took away. One can come more than once.
	touched : Net -> List(I32)
	touched = |n| n.touched

	cost : Net, I32 -> I32
	cost = |n, t| at(n.words, t * 4 + 3).bitwise_and(0xFFFF)

	cost_at : List(I32), I32 -> I32
	cost_at = |words, t| at(words, t * 4 + 3).bitwise_and(0xFFFF)

	## Whether a unit cannot cross side k of the triangle.
	shut : List(I32), I32, I32 -> Bool
	shut = |words, t, k| closed(words, t, k)

	## Follow a change of these triangles.
	update : Net, Cut, List(I32), (I32 -> I32) -> Net
	update = |{ words, first, xz, free, touched, radius }, cut, list, cost_of| {
		tris = cut.tris()
		tri_words = tris.all_words()
		points = tris.all_points()
		var $words = words
		while $words.len() < tris.len().to_u64_wrap() * 4 {
			$words = $words.append(-1).append(-1).append(-1).append(0)
		}
		var $first = first
		var $free = free
		var $touched = touched.clear()
		# Remove the corners of the listed triangles.
		for t in list {
			i = t * 4
			for k in [0.I32, 1, 2] {
				n = at($words, i + k)
				if n >= 0 {
					if at($first, n) >= 0 {
						$first = put($first, n, -1)
						$free = $free.append(n)
						$touched = $touched.append(n)
					}
					$words = put($words, i + k, -1)
				}
			}
			cost = if (at(tri_words, t * 10) < 0) 0 else cost_of(t)
			$words = put($words, i + 3, if (cost == 0) wall else cost)
		}
		for t in list {
			if at(tri_words, t * 10) >= 0 {
				if radius > 0 and !is_wall($words, t) and low($words, tri_words, points, t, radius) {
					$words = put($words, t * 4 + 3, 0)
				}
				for k in [0.I32, 1, 2] {
					$words = mark($words, t * 4 + k, 0x4000000, radius > 0 and !is_wall($words, t) and pinched($words, tri_words, points, t, k, radius))
					other = at(tri_words, t * 10 + 3 + k)
					if other >= 0 {
						shut = is_wall($words, t) or is_wall($words, other) or (radius > 0 and narrow($words, tri_words, points, t, k, radius))
						back = if (at(tri_words, other * 10 + 3) == t) 0.I32 else if (at(tri_words, other * 10 + 4) == t) 1 else 2
						bars = radius > 0 and !(is_wall($words, t) and is_wall($words, other)) and !gaps_at($words, tri_words, points, t, k, radius).is_empty()
						$words = $words |> shut_side(t, k, shut) |> shut_side(other, back, shut) |> mark(t * 4 + k, 0x20000000, bars) |> mark(other * 4 + back, 0x20000000, bars)
					}
				}
			}
		}
		for t in list {
			if at(tri_words, t * 10) >= 0 {
				for k in [0.I32, 1, 2] {
					start = t * 4 + k
					var $at = start
					var $go = True
					while $go {
						n = at($words, $at)
						if n >= 0 {
							if at($first, n) >= 0 {
								$first = put($first, n, -1)
								$free = $free.append(n)
								$touched = $touched.append(n)
							}
							$words = put($words, $at, -1)
						}
						$at = left(tri_words, $at)
						$go = $at >= 0 and $at != start
					}
				}
			}
		}
		var $xz = xz
		for t in list {
			for k in [0.I32, 1, 2] {
				start = t * 4 + k
				# The points of the outer square have no corners.
				v = if (at(tri_words, t * 10) < 0) -1 else at(tri_words, t * 10 + k)
				if v > 3 {
					var $at = start
					var $go = True
					while $go {
						if at($words, $at) < 0 and open($words, $at) {
							begin = rightmost($words, tri_words, $at)
							n = match $free.last() {
								Ok(slot) => {
									$free = $free.drop_last(1)
									slot
								}
								Err(_) => {
									$first = $first.append(-1)
									$xz = $xz.append(0).append(0)
									$first.len().to_i32_wrap() - 1
								}
							}
							p = points.get(v.to_u64_wrap()) ?? { x: 0, z: 0 }
							$first = put($first, n, begin)
							$touched = $touched.append(n)
							$xz = $xz.set(n.to_u64_wrap() * 2, p.x.to_f64() / 16) ?? []
							$xz = $xz.set(n.to_u64_wrap() * 2 + 1, p.z.to_f64() / 16) ?? []
							# The corner lies at a wall when the triangles around it do not close a circle.
							before = right(tri_words, begin)
							edge = before < 0 or !open($words, before) or parted($words, begin, before) or closed($words, begin // 4, (begin.bitwise_and(3) + 2) % 3)
							real = is_wall($words, begin // 4) or at_wall($words, tri_words, begin)
							var $c = begin
							while $c >= 0 {
								$words = put($words, $c, n) |> mark($c, 0x100000, edge) |> mark($c, 0x800000, real)
								next = Net.left_of($words, tri_words, $c)
								$c = if (next == begin) -1 else next
							}
						}
						$at = left(tri_words, $at)
						$go = $at >= 0 and $at != start
					}
				}
			}
		}
		{ words: $words, first: $first, xz: $xz, free: $free, touched: $touched, radius }
	}

	## The next place around the same corner in left turn, -1 where a wall or a closed side comes.
	left_of : List(I32), List(I32), I32 -> I32
	left_of = |words, tri_words, place| {
		# The side to the next triangle lies across from the corner after this one.
		next = left(tri_words, place)
		side = (place.bitwise_and(3) + 1) % 3
		if (next < 0 or !open(words, next) or closed(words, place // 4, side) or parted(words, place, next)) -1 else next
	}

	## The same in right turn.
	right_of : List(I32), List(I32), I32 -> I32
	right_of = |words, tri_words, place| {
		next = right(tri_words, place)
		side = (place.bitwise_and(3) + 2) % 3
		if (next < 0 or !open(words, next) or closed(words, place // 4, side) or parted(words, place, next)) -1 else next
	}

	## Whether a unit cannot walk along side k from one end to the other. That holds also when it cannot
	## pass one of the ends, a corner with a wall across from it in this triangle.
	barred : List(I32), I32, I32 -> Bool
	barred = |words, t, k| at(words, t * 4 + 3).shr_zf_wrap(26).bitwise_and((0x3F.I32).bitwise_xor((1.I32).shl_wrap(k.to_u8_wrap())).bitwise_and((8.I32).shl_wrap(k.to_u8_wrap()).bitwise_or(7))) != 0

	## Whether one of the sides is barred.
	split : List(I32), I32 -> Bool
	split = |words, t| at(words, t * 4 + 3).shr_zf_wrap(26) != 0

	## The narrow places between two walls that bar the sides of a triangle, each with its two ends.
	gaps : Net, Tris, I32 -> List(Gap)
	gaps = |net, tris, t| [0.I32, 1, 2].fold([], |list, k| if (Net.barred(net.words, t, k)) list.concat(gaps_at(net.words, tris.all_words(), tris.all_points(), t, k, net.radius)) else list)

	## Whether the triangle is a wall for units of every width.
	wall_at : List(I32), I32 -> Bool
	wall_at = |words, t| is_wall(words, t)

	## Whether a corner of the triangle lies at a wall or a closed side.
	beside_wall : List(I32), I32 -> Bool
	beside_wall = |words, t| at(words, t * 4 + 3).bitwise_and(0x700000) != 0

	## Whether the corner at a place 4 t + k lies at a wall for units of every width.
	at_house : List(I32), I32 -> Bool
	at_house = |words, place| at(words, place.bitwise_or(3)).bitwise_and((0x800000.I32).shl_wrap(place.bitwise_and(3).to_u8_wrap())) != 0

	## Whether the corner at a place 4 t + k lies at a wall or a closed side.
	at_edge : List(I32), I32 -> Bool
	at_edge = |words, place| at(words, place.bitwise_or(3)).bitwise_and((0x100000.I32).shl_wrap(place.bitwise_and(3).to_u8_wrap())) != 0
}

at : List(I32), I32 -> I32
at = |l, i| l.get(i.to_u64_wrap()) ?? -1

put : List(I32), I32, I32 -> List(I32)
put = |l, i, value| l.set(i.to_u64_wrap(), value) ?? []

open : List(I32), I32 -> Bool
open = |words, place| at(words, place.bitwise_or(3)).bitwise_and(0xFFFF) > 0

closed : List(I32), I32, I32 -> Bool
closed = |words, t, side| at(words, t * 4 + 3).bitwise_and((0x10000.I32).shl_wrap(side.to_u8_wrap())) != 0

wall : I32
wall = 0x80000

# Whether the triangles at two places of one point have different corners there.
parted : List(I32), I32, I32 -> Bool
parted = |words, place, next| {
	bit = |p| at(words, p.bitwise_or(3)).bitwise_and((0x4000000.I32).shl_wrap(p.bitwise_and(3).to_u8_wrap())) != 0
	bit(place) or bit(next)
}

is_wall : List(I32), I32 -> Bool
is_wall = |words, t| at(words, t * 4 + 3).bitwise_and(wall) != 0

shut_side : List(I32), I32, I32, Bool -> List(I32)
shut_side = |words, t, side, shut| {
	bit = (0x10000.I32).shl_wrap(side.to_u8_wrap())
	old = at(words, t * 4 + 3)
	put(words, t * 4 + 3, if (shut) old.bitwise_or(bit) else old.bitwise_and(bit.bitwise_xor(-1)))
}

mark : List(I32), I32, I32, Bool -> List(I32)
mark = |words, place, first_bit, yes| {
	bit = first_bit.shl_wrap(place.bitwise_and(3).to_u8_wrap())
	i = place.bitwise_or(3)
	old = at(words, i)
	put(words, i, if (yes) old.bitwise_or(bit) else old.bitwise_and(bit.bitwise_xor(-1)))
}

place_of : List(Exact.Point), List(I32), I32, I32 -> { x : F64, z : F64 }
place_of = |points, tri_words, t, k| {
	p = points.get(at(tri_words, t * 10 + k % 3).to_u64_wrap()) ?? { x: 0, z: 0 }
	{ x: p.x.to_f64() / 16, z: p.z.to_f64() / 16 }
}

# Whether a unit is too wide to pass between a wall along one side of the triangle and a wall at the
# corner across from it.
low : List(I32), List(I32), List(Exact.Point), I32, F64 -> Bool
low = |words, tri_words, points, t, radius| {
	[0.I32, 1, 2].any(
		|k| {
			other = at(tri_words, t * 10 + 3 + k)
			if other >= 0 and is_wall(words, other) {
				(a, b, c) = (place_of(points, tri_words, t, k), place_of(points, tri_words, t, k + 1), place_of(points, tri_words, t, k + 2))
				(dx, dz) = (c.x - b.x, c.z - b.z)
				height = (dx * (a.z - b.z) - dz * (a.x - b.x)) / (dx * dx + dz * dz).sqrt()
				height < 2 * radius and at_wall(words, tri_words, t * 4 + k)
			} else {
				False
			}
		},
	)
}

# Whether a unit is too wide to pass between a corner of a wall and a wall that lies beyond the side across
# from it.
pinched : List(I32), List(I32), List(Exact.Point), I32, I32, F64 -> Bool
pinched = |words, tri_words, points, t, k, radius| {
	(a, b, c) = (place_of(points, tri_words, t, k), place_of(points, tri_words, t, k + 1), place_of(points, tri_words, t, k + 2))
	(dx, dz) = (c.x - b.x, c.z - b.z)
	reach = 2 * radius
	first = at(tri_words, t * 10 + 3 + k)
	height = (dx * (a.z - b.z) - dz * (a.x - b.x)) / (dx * dx + dz * dz).sqrt()
	if height >= reach or first < 0 or is_wall(words, first) or !at_wall(words, tri_words, t * 4 + k) {
		False
	} else {
		# In the part of the ground that the corner sees through that side.
		seen = |p| (b.x - a.x) * (p.z - a.z) - (b.z - a.z) * (p.x - a.x) >= 0 and (p.x - a.x) * (c.z - a.z) - (p.z - a.z) * (c.x - a.x) >= 0
		close = |p, q| {
			(ex, ez) = (q.x - p.x, q.z - p.z)
			f = (((a.x - p.x) * ex + (a.z - p.z) * ez) / (ex * ex + ez * ez)).max(0).min(1)
			near = { x: p.x + f * ex, z: p.z + f * ez }
			far = |v| (v.x - a.x) * (v.x - a.x) + (v.z - a.z) * (v.z - a.z)
			hit = |v| far(v) < reach * reach and seen(v)
			{ meets: far(near) < reach * reach, hit: hit(near) or hit(p) or hit(q) }
		}
		var $list = [t, first]
		var $i = 1.U64
		var $found = False
		while $i < $list.len() {
			u = $list.get($i) ?? 0
			$i = $i + 1
			for j in [0.I32, 1, 2] {
				next = at(tri_words, u * 10 + 3 + j)
				if next >= 0 and !$list.contains(next) {
					side = close(place_of(points, tri_words, u, j + 1), place_of(points, tri_words, u, j + 2))
					if side.meets and is_wall(words, next) {
						$found = $found or side.hit
					} else if side.meets {
						$list = $list.append(next)
					}
				}
			}
		}
		$found
	}
}

# Whether one of the triangles around the corner at this place is a wall.
at_wall : List(I32), List(I32), I32 -> Bool
at_wall = |words, tri_words, start| {
	var $at = left(tri_words, start)
	var $found = False
	while $at != start and $at >= 0 {
		if is_wall(words, $at // 4) {
			$found = True
			$at = start
		} else {
			$at = left(tri_words, $at)
		}
	}
	$found
}

Gap : { a : { x : F64, z : F64 }, b : { x : F64, z : F64 } }

# The places at side k of the triangle where two walls on both sides of it are nearer than two radii: each from
# a corner of one wall to the nearest point or a corner of the other one.
gaps_at : List(I32), List(I32), List(Exact.Point), I32, I32, F64 -> List(Gap)
gaps_at = |words, tri_words, points, t, k, radius| {
	other = at(tri_words, t * 10 + 3 + k)
	reach = 2 * radius
	(e, f) = (place_of(points, tri_words, t, k + 1), place_of(points, tri_words, t, k + 2))
	# From the end that comes first by place, so that both triangles of the side get the same answer.
	(p, q) = if (e.x < f.x or (e.x == f.x and e.z < f.z)) (e, f) else (f, e)
	(x0, z0, x1, z1) = (p.x.min(q.x) - reach, p.z.min(q.z) - reach, p.x.max(q.x) + reach, p.z.max(q.z) + reach)
	var $near = [t, other].keep_if(|u| u >= 0 and !is_wall(words, u))
	var $i = 0.U64
	var $walls = []
	while $i < $near.len() {
		u = $near.get($i) ?? 0
		$i = $i + 1
		for j in [0.I32, 1, 2] {
			next = at(tri_words, u * 10 + 3 + j)
			(c, d) = (place_of(points, tri_words, u, j + 1), place_of(points, tri_words, u, j + 2))
			if next >= 0 and c.x.min(d.x) < x1 and c.x.max(d.x) > x0 and c.z.min(d.z) < z1 and c.z.max(d.z) > z0 {
				if is_wall(words, next) {
					$walls = $walls.append({ c, d })
				} else if !$near.contains(next) {
					$near = $near.append(next)
				}
			}
		}
	}
	walls = $walls
	turn = |a, b, c| (b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x)
	if walls.len() < 2 {
		[]
	} else {
		var $gaps = []
		for w in walls {
			for i in [0.I32, 1] {
				v = if (i == 0) w.c else w.d
				side = turn(p, q, v)
				if side.abs() > 0.000001 {
					for o in walls {
						(ex, ez) = (o.d.x - o.c.x, o.d.z - o.c.z)
						m = (((v.x - o.c.x) * ex + (v.z - o.c.z) * ez) / (ex * ex + ez * ez)).max(0).min(1)
						near = { x: o.c.x + m * ex, z: o.c.z + m * ez }
						for j in [0.I32, 1, 2] {
							n = if (j == 0) near else if (j == 1) o.c else o.d
							far = (n.x - v.x) * (n.x - v.x) + (n.z - v.z) * (n.z - v.z)
							# On both sides of the line, or up to a wall along it, and between its ends.
							beyond = turn(p, q, n)
							crosses = if (side > 0) beyond <= 0.000001 else beyond >= -0.000001
							(tp, tq) = (turn(v, n, p), turn(v, n, q))
							if far < reach * reach and crosses and ((tp > 0.000001 and tq < -0.000001) or (tp < -0.000001 and tq > 0.000001)) {
								$gaps = $gaps.append({ a: v, b: n })
							}
						}
					}
				}
			}
		}
		$gaps
	}
}

Span : { from : F64, to : F64 }

# Whether each point of side k of the triangle is nearer than `radius` to a wall, so that no unit can
# stand on it.
narrow : List(I32), List(I32), List(Exact.Point), I32, I32, F64 -> Bool
narrow = |words, tri_words, points, t, k, radius| {
	other = at(tri_words, t * 10 + 3 + k)
	if roomy(tri_words, points, t, k, radius) and roomy(tri_words, points, other, across(tri_words, other, t), radius) {
		False
	} else {
		(p, q) = (place_of(points, tri_words, t, k + 1), place_of(points, tri_words, t, k + 2))
		# From the end that comes first by place, so that both triangles of the side get the same answer.
		(a, b) = if (p.x < q.x or (p.x == q.x and p.z < q.z)) (p, q) else (q, p)
		(x0, z0, x1, z1) = (a.x.min(b.x) - radius, a.z.min(b.z) - radius, a.x.max(b.x) + radius, a.z.max(b.z) + radius)
		var $near = [t, other]
		var $i = 0.U64
		var $spans = []
		while $i < $near.len() {
			u = $near.get($i) ?? 0
			$i = $i + 1
			for j in [0.I32, 1, 2] {
				next = at(tri_words, u * 10 + 3 + j)
				(c, d) = (place_of(points, tri_words, u, j + 1), place_of(points, tri_words, u, j + 2))
				if next >= 0 and c.x.min(d.x) < x1 and c.x.max(d.x) > x0 and c.z.min(d.z) < z1 and c.z.max(d.z) > z0 {
					if is_wall(words, next) {
						s = shadow(a, b, c, d, radius)
						$spans = if (s.from < s.to) $spans.append(s) else $spans
					} else if !$near.contains(next) {
						$near = $near.append(next)
					}
				}
			}
		}
		$spans.sort_with(|s, o| if (s.from < o.from) Before else if (s.from > o.from) After else Same).fold(0, |end, s| if (s.from <= end) end.max(s.to) else end) >= 1
	}
}

across : List(I32), I32, I32 -> I32
across = |tri_words, t, other| if (at(tri_words, t * 10 + 3) == other) 0 else if (at(tri_words, t * 10 + 4) == other) 1 else 2

# Whether the middle of side k is at least `radius` away from the two other sides.
roomy : List(I32), List(Exact.Point), I32, I32, F64 -> Bool
roomy = |tri_words, points, t, k, radius| {
	(a, b, c) = (place_of(points, tri_words, t, k), place_of(points, tri_words, t, k + 1), place_of(points, tri_words, t, k + 2))
	size = (b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x)
	longest = ((b.x - a.x) * (b.x - a.x) + (b.z - a.z) * (b.z - a.z)).max((c.x - a.x) * (c.x - a.x) + (c.z - a.z) * (c.z - a.z))
	size * size >= 4 * radius * radius * longest
}

# The part of the line from a (0) to b (1) that is nearer than `radius` to the line from c to d. Empty when
# `from` is not below `to`.
shadow : { x : F64, z : F64 }, { x : F64, z : F64 }, { x : F64, z : F64 }, { x : F64, z : F64 }, F64 -> Span
shadow = |a, b, c, d, radius| {
	(dx, dz) = (b.x - a.x, b.z - a.z)
	long = dx * dx + dz * dz
	# Near an end of the wall.
	disc = |e| {
		m = ((e.x - a.x) * dx + (e.z - a.z) * dz) / long
		off = (e.x - a.x) * dz - (e.z - a.z) * dx
		r = radius * radius / long - off * off / (long * long)
		half = if (r > 0) r.sqrt() else 0
		if (r > 0) { from: m - half, to: m + half } else { from: 2, to: -2 }
	}
	(one, two) = (disc(c), disc(d))
	# Beside the wall: between its ends, and nearer than `radius` to its line.
	(ex, ez) = (d.x - c.x, d.z - c.z)
	wide = ex * ex + ez * ez
	between = band(((a.x - c.x) * ex + (a.z - c.z) * ez) / wide, (dx * ex + dz * ez) / wide, 0, 1)
	length = wide.sqrt()
	beside = band(((a.x - c.x) * ez - (a.z - c.z) * ex) / length, (dx * ez - dz * ex) / length, 0 - radius, radius)
	both = { from: between.from.max(beside.from), to: between.to.min(beside.to) }
	three = if (both.from < both.to) both else { from: 2, to: -2 }
	{ from: one.from.min(two.from).min(three.from), to: one.to.max(two.to).max(three.to) }
}

# Where start + s * slope lies between low and high.
band : F64, F64, F64, F64 -> Span
band = |start, slope, least, most| if slope == 0 {
	if (start > least and start < most) { from: -1000000, to: 1000000 } else { from: 2, to: -2 }
} else {
	(s, o) = ((least - start) / slope, (most - start) / slope)
	{ from: s.min(o), to: s.max(o) }
}

left : List(I32), I32 -> I32
left = |tri_words, place| {
	(t, k) = (place // 4, place.bitwise_and(3))
	v = at(tri_words, t * 10 + k)
	next = at(tri_words, t * 10 + 3 + (k + 1) % 3)
	if (next < 0) -1 else next * 4 + corner(tri_words, next, v)
}

right : List(I32), I32 -> I32
right = |tri_words, place| {
	(t, k) = (place // 4, place.bitwise_and(3))
	v = at(tri_words, t * 10 + k)
	next = at(tri_words, t * 10 + 3 + (k + 2) % 3)
	if (next < 0) -1 else next * 4 + corner(tri_words, next, v)
}

corner : List(I32), I32, I32 -> I32
corner = |tri_words, t, v| if (at(tri_words, t * 10) == v) 0 else if (at(tri_words, t * 10 + 1) == v) 1 else 2

# Turn right around a corner to the last place before a wall, or once around.
rightmost : List(I32), List(I32), I32 -> I32
rightmost = |words, tri_words, start| {
	var $at = start
	var $go = True
	while $go {
		next = right(tri_words, $at)
		if next < 0 or !open(words, next) or closed(words, $at // 4, ($at.bitwise_and(3) + 2) % 3) or parted(words, $at, next) or next == start {
			$go = False
			$at = if (next == start) start else $at
		} else {
			$at = next
		}
	}
	$at
}
