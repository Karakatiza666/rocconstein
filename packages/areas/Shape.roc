import math.Math

## Geometry of `Areas`: outlines, lines with a width and circles become rings of points in
## units of 1/16 m. A point is inside of rings when their winding number is not 0.
Shape :: [].{

	## A point in units of 1/16 m.
	Point : { x : I32, z : I32 }

	## A point in metres.
	Metres : { x : F32, z : F32 }

	## The rings of one area: `rings` of the ring list from number `ring`. `owner` is a lower
	## number, or `none`. The box holds all points of the rings, and is empty without rings.
	Form : { ring : U32, rings : U32, owner : U32, x0 : I32, z0 : I32, x1 : I32, z1 : I32 }

	## The points and rings of all areas.
	Ring : { first : U32, count : U32 }

	none : U32
	none = 0xFFFF_FFFF

	## Whether the rings of a form cover the point `(x, z)`.
	covers : List(Shape.Point), List(Shape.Ring), Shape.Form, I64, I64 -> Bool
	covers = |points, rings, form, x, z| {
		if x < form.x0.to_i64() or x > form.x1.to_i64() or z < form.z0.to_i64() or z > form.z1.to_i64() {
			return False
		}
		var $winding = 0.I32
		var $r = form.ring.to_u64()
		end = $r + form.rings.to_u64()
		while $r < end {
			ring = rings.get($r) ?? { first: 0, count: 0 }
			first = ring.first.to_u64()
			count = ring.count.to_u64()
			var $i = 0.U64
			while $i < count {
				a = points.get(first + $i) ?? { x: 0, z: 0 }
				b = points.get(first + (if ($i + 1 == count) 0 else $i + 1)) ?? { x: 0, z: 0 }
				$winding = $winding + Shape.wind(a, b, x, z)
				$i = $i + 1
			}
			$r = $r + 1
		}
		$winding != 0
	}

	unit : F32 -> I32
	unit = |m| (m * 16 + 0.5).floor_to_i64_try().map_ok(|v| v.to_i32_wrap()) ?? 0

	## A circle. Its sides are at most 1/16 m inside of the true curve.
	circle : Shape.Metres, F32 -> List(Shape.Metres)
	circle = |center, radius| {
		steps = full(radius)
		var $points = List.with_capacity(steps)
		for i in 0.U64..<steps {
			$points = $points.append(on_circle(center, radius, i.to_f32() * turn_rad / steps.to_f32()))
		}
		$points
	}

	## The corners of a closed outline as curves with `radius`. A short side gives a smaller
	## radius to its two corners.
	round_closed : List(Shape.Metres), F32 -> List(Shape.Metres)
	round_closed = |points, radius| {
		n = points.len()
		if radius <= 0 or n < 3 {
			return points
		}
		var $out = List.with_capacity(n * 4)
		for i in 0.U64..<n {
			$out = corner($out, at(points, (i + n - 1) % n), at(points, i), at(points, (i + 1) % n), radius)
		}
		distinct($out)
	}

	## `round_closed` for an open line, which keeps its two ends.
	round_open : List(Shape.Metres), F32 -> List(Shape.Metres)
	round_open = |points, radius| {
		n = points.len()
		if radius <= 0 or n < 3 {
			return points
		}
		var $out = List.with_capacity(n * 4)
		$out = $out.append(at(points, 0))
		for i in 1.U64..<n - 1 {
			$out = corner($out, at(points, i - 1), at(points, i), at(points, i + 1), radius)
		}
		distinct($out.append(at(points, n - 1)))
	}

	## The rings of a line of the half width `half` with round ends and joins: one ring, or
	## two for a closed line (first point = last point). All that the rings cover counts
	## once or more in the winding number, so the union is exact also where the line turns
	## sharply or crosses itself.
	thick : List(Shape.Metres), F32 -> List(List(Shape.Metres))
	thick = |spine, half| {
		points = distinct(spine)
		n = points.len()
		if n < 2 {
			[circle(at(points, 0), half)]
		} else if n >= 4 and at(points, 0) == at(points, n - 1) {
			loop = points.drop_last(1)
			[right_side_closed(loop, half), right_side_closed(backwards(loop), half)]
		} else {
			reversed = backwards(points)
			first = right_side([], points, half)
			capped = cap(first, at(points, n - 2), at(points, n - 1), half)
			second = right_side(capped, reversed, half)
			[cap(second, at(reversed, n - 2), at(reversed, n - 1), half)]
		}
	}

	## The part of a ring that is in the square from 0 to `limit`. The winding numbers in the
	## square do not change, but for points within one unit of a cut side.
	clip : List(Shape.Point), I32 -> List(Shape.Point)
	clip = |ring, limit| {
		low_x = cut(ring, limit, X, Above, 0)
		high_x = cut(low_x, limit, X, Below, limit)
		low_z = cut(high_x, limit, Z, Above, 0)
		tidy(cut(low_z, limit, Z, Below, limit))
	}

	## No point twice in a row, also not the first at the end.
	tidy : List(Shape.Point) -> List(Shape.Point)
	tidy = |ring| {
		var $out = List.with_capacity(ring.len())
		for p in ring {
			if $out.last() != Ok(p) {
				$out = $out.append(p)
			}
		}
		while $out.len() > 1 and $out.last() == $out.first() {
			$out = $out.drop_last(1)
		}
		$out
	}

	## Fewer points: each point that is left out is at most `tolerance` units from the ring
	## that remains (Douglas and Peucker). A ring that would have fewer than 3 points stays.
	simplify : List(Shape.Point), I32 -> List(Shape.Point)
	simplify = |ring, tolerance| {
		n = ring.len()
		if tolerance <= 0 or n <= 3 {
			return ring
		}
		# The two halves of the ring, from its first point to the point furthest from it.
		var $far = 0.U64
		var $far_square = 0.I64
		for i in 1.U64..<n {
			square = square_between(point(ring, 0), point(ring, i))
			if square > $far_square {
				$far = i
				$far_square = square
			}
		}
		var $keep = List.repeat(False, n)
		$keep = $keep.set(0, True) ?? $keep
		$keep = $keep.set($far, True) ?? $keep
		var $todo = [(0.U64, $far), ($far, n)]
		while !$todo.is_empty() {
			(from, to) = $todo.last() ?? (0, 0)
			$todo = $todo.drop_last(1)
			a = point(ring, from)
			b = point(ring, to % n)
			var $worst = 0.U64
			var $worst_over = False
			var $worst_value = 0.I128
			for i in from + 1..<to {
				value = distance_value(point(ring, i), a, b)
				if value > $worst_value {
					$worst = i
					$worst_value = value
					$worst_over = over(value, a, b, tolerance)
				}
			}
			if $worst_over {
				$keep = $keep.set($worst, True) ?? $keep
				$todo = $todo.append((from, $worst)).append(($worst, to))
			}
		}
		var $out = List.with_capacity(n)
		for i in 0.U64..<n {
			if $keep.get(i) ?? False {
				$out = $out.append(point(ring, i))
			}
		}
		if ($out.len() < 3) ring else $out
	}

	## The change of the winding number at `(x, z)` from the side from `a` to `b`, by the ray
	## to +x. A point on a side counts with the point just above and to the right of it.
	wind : Shape.Point, Shape.Point, I64, I64 -> I32
	wind = |a, b, x, z| {
		(ax, az, bx, bz) = (a.x.to_i64(), a.z.to_i64(), b.x.to_i64(), b.z.to_i64())
		if az <= z and z < bz {
			if ((bx - ax) * (z - az) - (bz - az) * (x - ax) > 0) 1 else 0
		} else if bz <= z and z < az {
			if ((bx - ax) * (z - az) - (bz - az) * (x - ax) < 0) -1 else 0
		} else {
			0
		}
	}

	## Whether the sides `a b` and `c d` cross or touch.
	meet : Shape.Point, Shape.Point, Shape.Point, Shape.Point -> Bool
	meet = |a, b, c, d| {
		(d1, d2) = (side_of(c, d, a), side_of(c, d, b))
		(d3, d4) = (side_of(a, b, c), side_of(a, b, d))
		if ((d1 > 0 and d2 < 0) or (d1 < 0 and d2 > 0)) and ((d3 > 0 and d4 < 0) or (d3 < 0 and d4 > 0)) {
			True
		} else {
			(d1 == 0 and between(c, d, a))
				or (d2 == 0 and between(c, d, b))
				or (d3 == 0 and between(a, b, c))
				or (d4 == 0 and between(a, b, d))
		}
	}

	## The distance from `p` to the side from `a` to `b` in units, and the way to the nearest
	## point of it.
	nearest : Shape.Metres, Shape.Point, Shape.Point -> { distance : F32, dx : F32, dz : F32 }
	nearest = |p, a, b| {
		(ax, az) = (a.x.to_f32(), a.z.to_f32())
		(sx, sz) = (b.x.to_f32() - ax, b.z.to_f32() - az)
		square = sx * sx + sz * sz
		t = if (square > 0) (((p.x - ax) * sx + (p.z - az) * sz) / square).max(0).min(1) else 0
		(dx, dz) = (ax + t * sx - p.x, az + t * sz - p.z)
		{ distance: Math.sqrt(dx * dx + dz * dz), dx, dz }
	}
}

turn_rad : F32
turn_rad = 6.2831855

# The sides of a whole circle for an error of at most 1/16 m: the error of `n` sides is about
# radius * pi^2 / (2 n^2).
full : F32 -> U64
full = |radius| (3.1415927 * Math.sqrt(8 * radius)).floor_to_u64_try().map_ok(|n| n + 1) ?? 8

on_circle : Shape.Metres, F32, F32 -> Shape.Metres
on_circle = |center, radius, angle| { x: center.x + radius * Math.cos(angle), z: center.z + radius * Math.sin(angle) }

at : List(Shape.Metres), U64 -> Shape.Metres
at = |points, i| points.get(i) ?? { x: 0, z: 0 }

point : List(Shape.Point), U64 -> Shape.Point
point = |points, i| points.get(i) ?? { x: 0, z: 0 }

distinct : List(Shape.Metres) -> List(Shape.Metres)
distinct = |points| {
	var $out = List.with_capacity(points.len())
	for p in points {
		if $out.last() != Ok(p) {
			$out = $out.append(p)
		}
	}
	$out
}

backwards : List(Shape.Metres) -> List(Shape.Metres)
backwards = |points| {
	var $out = List.with_capacity(points.len())
	var $i = points.len()
	while $i > 0 {
		$i = $i - 1
		$out = $out.append(at(points, $i))
	}
	$out
}

# The unit direction from `a` to `b` and the length. `a` and `b` differ.
way : Shape.Metres, Shape.Metres -> { x : F32, z : F32, length : F32 }
way = |a, b| {
	(dx, dz) = (b.x - a.x, b.z - a.z)
	length = Math.sqrt(dx * dx + dz * dz)
	{ x: dx / length, z: dz / length, length }
}

# The points of an arc of `sweep` radians from the angle `from`, with both ends.
arc : List(Shape.Metres), Shape.Metres, F32, F32, F32 -> List(Shape.Metres)
arc = |out, center, radius, from, sweep| {
	steps = (sweep.abs() / turn_rad * full(radius).to_f32()).floor_to_u64_try().map_ok(|n| n + 1) ?? 1
	var $out = out
	for i in 0.U64..<steps + 1 {
		$out = $out.append(on_circle(center, radius, from + sweep * i.to_f32() / steps.to_f32()))
	}
	$out
}

# The corner at `b` of the sides from `a` and to `c`, as a curve of `radius`.
corner : List(Shape.Metres), Shape.Metres, Shape.Metres, Shape.Metres, F32 -> List(Shape.Metres)
corner = |out, a, b, c, radius| {
	if a == b or b == c {
		return out.append(b)
	}
	(u, v) = (way(a, b), way(b, c))
	cross = u.x * v.z - u.z * v.x
	dot = u.x * v.x + u.z * v.z
	# The tangent of half of the angle by which the line turns.
	half_tan = cross.abs() / (1 + dot)
	if cross.abs() < 0.001 or dot < -0.999 {
		return out.append(b)
	}
	cut_length = (radius * half_tan).min(u.length / 2).min(v.length / 2)
	r = cut_length / half_tan
	turn_sign : F32
	turn_sign = if (cross > 0) 1 else -1
	start = { x: b.x - u.x * cut_length, z: b.z - u.z * cut_length }
	center = { x: start.x - u.z * r * turn_sign, z: start.z + u.x * r * turn_sign }
	from = Math.atan2({ x: start.x - center.x, y: start.z - center.z })
	sweep = Math.atan2({ x: dot, y: cross })
	arc(out, center, r, from, sweep)
}

# The points at `half` to the right of an open line, in its direction.
right_side : List(Shape.Metres), List(Shape.Metres), F32 -> List(Shape.Metres)
right_side = |out, points, half| {
	n = points.len()
	first = way(at(points, 0), at(points, 1))
	var $out = out.append({ x: at(points, 0).x + first.z * half, z: at(points, 0).z - first.x * half })
	for i in 1.U64..<n - 1 {
		$out = join($out, at(points, i - 1), at(points, i), at(points, i + 1), half)
	}
	last = way(at(points, n - 2), at(points, n - 1))
	$out.append({ x: at(points, n - 1).x + last.z * half, z: at(points, n - 1).z - last.x * half })
}

right_side_closed : List(Shape.Metres), F32 -> List(Shape.Metres)
right_side_closed = |loop, half| {
	n = loop.len()
	var $out = List.with_capacity(n * 4)
	for i in 0.U64..<n {
		$out = join($out, at(loop, (i + n - 1) % n), at(loop, i), at(loop, (i + 1) % n), half)
	}
	$out
}

# The right side around the point `b` of a line. On the outer side of a turn it is an arc. On
# the inner side the two sides cross: one point when both are long enough, else the way over
# `b`, which keeps the winding number of all that the line covers above 0.
join : List(Shape.Metres), Shape.Metres, Shape.Metres, Shape.Metres, F32 -> List(Shape.Metres)
join = |out, a, b, c, half| {
	(u, v) = (way(a, b), way(b, c))
	cross = u.x * v.z - u.z * v.x
	dot = u.x * v.x + u.z * v.z
	before = { x: b.x + u.z * half, z: b.z - u.x * half }
	after = { x: b.x + v.z * half, z: b.z - v.x * half }
	if cross > 0.0001 or (cross >= -0.0001 and dot < 0) {
		sweep = if (dot < -0.9999) turn_rad / 2 else Math.atan2({ x: dot, y: cross })
		arc(out, b, half, Math.atan2({ x: u.z, y: -u.x }), sweep)
	} else if cross >= -0.0001 {
		out.append(before)
	} else {
		cut_length = half * (-cross) / (1 + dot)
		if dot > -0.99 and cut_length * 2 <= u.length and cut_length * 2 <= v.length {
			out.append({ x: before.x - u.x * cut_length, z: before.z - u.z * cut_length })
		} else {
			out.append(before).append(b).append(after)
		}
	}
}

# The half circle around the end `b` of a line that comes from `a`, from its right to its left.
cap : List(Shape.Metres), Shape.Metres, Shape.Metres, F32 -> List(Shape.Metres)
cap = |out, a, b, half| {
	u = way(a, b)
	arc(out, b, half, Math.atan2({ x: u.z, y: -u.x }), turn_rad / 2)
}

# One side of the square cuts a ring (Sutherland and Hodgman).
cut : List(Shape.Point), I32, [X, Z], [Above, Below], I32 -> List(Shape.Point)
cut = |ring, _, axis, keep, bound| {
	n = ring.len()
	value = |p| if (axis == X) p.x else p.z
	inside = |p| if (keep == Above) value(p) >= bound else value(p) <= bound
	var $out = List.with_capacity(n + 4)
	for i in 0.U64..<n {
		a = point(ring, i)
		b = point(ring, (i + 1) % n)
		if inside(a) {
			$out = $out.append(a)
		}
		if inside(a) != inside(b) {
			part = (bound - value(a)).to_i64()
			whole = (value(b) - value(a)).to_i64()
			other =
				if axis == X {
					a.z.to_i64() + (b.z - a.z).to_i64() * part // whole
				} else {
					a.x.to_i64() + (b.x - a.x).to_i64() * part // whole
				}
			crossing = if (axis == X) { x: bound, z: other.to_i32_wrap() } else { x: other.to_i32_wrap(), z: bound }
			$out = $out.append(crossing)
		}
	}
	$out
}

square_between : Shape.Point, Shape.Point -> I64
square_between = |a, b| {
	(dx, dz) = ((b.x - a.x).to_i64(), (b.z - a.z).to_i64())
	dx * dx + dz * dz
}

# A number that grows with the distance of `p` from the line through `a` and `b`: the square of
# twice the area of the triangle, or the square of the distance when `a` and `b` are one point.
distance_value : Shape.Point, Shape.Point, Shape.Point -> I128
distance_value = |p, a, b|
	if a == b {
		square_between(a, p).to_i128()
	} else {
		twice = side_of(a, b, p).to_i128()
		twice * twice
	}

over : I128, Shape.Point, Shape.Point, I32 -> Bool
over = |value, a, b, tolerance| {
	limit = tolerance.to_i128() * tolerance.to_i128()
	if (a == b) value > limit else value > limit * square_between(a, b).to_i128()
}

# Twice the signed area of the triangle: positive when `p` is left of the way from `a` to `b`.
side_of : Shape.Point, Shape.Point, Shape.Point -> I64
side_of = |a, b, p| (b.x - a.x).to_i64() * (p.z - a.z).to_i64() - (b.z - a.z).to_i64() * (p.x - a.x).to_i64()

# Whether `p`, on the line through `a` and `b`, is between them.
between : Shape.Point, Shape.Point, Shape.Point -> Bool
between = |a, b, p| p.x >= a.x.min(b.x) and p.x <= a.x.max(b.x) and p.z >= a.z.min(b.z) and p.z <= a.z.max(b.z)
