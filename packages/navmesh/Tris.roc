import Exact

## A constrained Delaunay triangulation: points with fixed sides, where each side that is not fixed
## passes the test of `Exact.turns`. The triangles depend only on the set of points and fixed sides,
## not on the order of the calls.
##
## A triangle t has 10 words from 10 t: its corners in left turn (0 to 2), the triangle across from
## each corner (3 to 5), how often the side across from each corner is fixed (6 to 8), and a mark
## for the caller (9). A free triangle has the corner -1 and in word 3 a triangle that lives.
Tris :: {
	words : List(I32),
	points : List(Exact.Point),
	spots : List(I32),
	free_tris : List(I32),
	free_points : List(I32),
	changed : List(I32),
	queue : List(U64),
	last : I32,
}.{

	## A square from -`far` to `width` + `far` in two triangles, with the points 0 to 3.
	square : I64, I64 -> Tris
	square = |width, far| {
		points = [{ x: 0 - far, z: 0 - far }, { x: width + far, z: 0 - far }, { x: width + far, z: width + far }, { x: 0 - far, z: width + far }]
		# The side 0 2 has the least point.
		{ words: [0, 1, 2, -1, 1, -1, 0, 0, 0, 0, 0, 2, 3, -1, -1, 0, 0, 0, 0, 0], points, spots: [0, 0, 0, 1], free_tris: [], free_points: [], changed: [], queue: [], last: 0 }
	}

	all_words : Tris -> List(I32)
	all_words = |t| t.words

	all_points : Tris -> List(Exact.Point)
	all_points = |t| t.points

	## A triangle at each point, -1 for a point that is free.
	all_spots : Tris -> List(I32)
	all_spots = |t| t.spots

	## The triangles that were written since `forget`. One can come more than once, or be free.
	changes : Tris -> List(I32)
	changes = |t| t.changed

	forget : Tris -> Tris
	forget = |{ words, points, spots, free_tris, free_points, changed, queue, last }| { words, points, spots, free_tris, free_points, changed: changed.clear(), queue, last }

	## The number of triangles, with the free ones.
	len : Tris -> I32
	len = |t| (t.words.len() // 10).to_i32_wrap()

	## Write the word for the caller.
	mark : Tris, I32, I32 -> Tris
	mark = |{ words, points, spots, free_tris, free_points, changed, queue, last }, t, value| { words: put(words, t * 10 + 9, value), points, spots, free_tris, free_points, changed, queue, last }

	## A triangle that holds p, by a walk from triangle t.
	find : Tris, I32, Exact.Point -> I32
	find = |t, from, p| walk(t.words, t.points, from, p)

	## The corner of triangle t at p, -1 when p is no corner of it.
	corner_at : Tris, I32, Exact.Point -> I32
	corner_at = |t, i, p| {
		is = |k| point(t.points, at(t.words, i * 10 + k)) == p
		if (is(0)) at(t.words, i * 10) else if (is(1)) at(t.words, i * 10 + 1) else if (is(2)) at(t.words, i * 10 + 2) else -1
	}

	## The number of the point at p, which must be a point of the triangulation. The walk begins
	## at triangle `from`.
	vertex : Tris, I32, Exact.Point -> I32
	vertex = |t, from, p| {
		v = t.corner_at(walk(t.words, t.points, from, p), p)
		if v < 0 {
			crash "navmesh: a point is not in the mesh"
		}
		v
	}

	## A triangle that lives, for one that may have been taken away.
	living : Tris, I32 -> I32
	living = |t, i| {
		var $i = i
		while at(t.words, $i * 10) < 0 {
			$i = at(t.words, $i * 10 + 3)
		}
		$i
	}

	## The triangle around a point in 1/16 of the units of the mesh. A point on a side or a corner belongs
	## to one triangle only: the one that also holds a point slightly to the right and above.
	spot : Tris, I32, Exact.Point -> I32
	spot = |t, from, p| {
		{ words, points, .. } = t
		var $t = t.living(from)
		var $dice = 1.I32
		var $go = True
		while $go {
			$go = False
			var $n = 0.I32
			while $n < 3 {
				k = ($dice // 8 + $n) % 3
				b = point(points, at(words, $t * 10 + (k + 1) % 3))
				c = point(points, at(words, $t * 10 + (k + 2) % 3))
				(dx, dz) = (c.x - b.x, c.z - b.z)
				side = dx * (p.z - 16 * b.z) - dz * (p.x - 16 * b.x)
				if side < 0 or (side == 0 and (dz > 0 or (dz == 0 and dx < 0))) {
					$t = at(words, $t * 10 + 3 + k)
					$go = True
					$n = 3
				} else {
					$n = $n + 1
				}
			}
			$dice = ($dice * 141 + 28411) % 134456
		}
		$t
	}

	## Whether a triangle lies in the square of the map, `width` metres wide.
	inside : Tris, I32, F32 -> Bool
	inside = |t, i, width| {
		(a, b, c) = t.corners(i)
		side = (width * 16).to_i64_wrap()
		[a, b, c].all(|p| p.x >= 0 and p.z >= 0 and p.x <= side and p.z <= side)
	}

	lives : Tris, I32 -> Bool
	lives = |t, i| at(t.words, i * 10) >= 0

	marked : Tris, I32 -> I32
	marked = |t, i| at(t.words, i * 10 + 9)

	## Add the numbers of the three corners in an order that depends on their places only. The first corner of
	## a triangle depends on the changes before, and a sum of floats on its order.
	sum : Tris, I32, F32, F32, F32 -> F32
	sum = |tris, t, a, b, c| {
		(p, q, r) = tris.corners(t)
		first = |u, v| u.x < v.x or (u.x == v.x and u.z < v.z)
		if (first(p, q) and first(p, r)) a + b + c else if (first(q, r)) b + c + a else c + a + b
	}

	corners : Tris, I32 -> (Exact.Point, Exact.Point, Exact.Point)
	corners = |{ words, points, .. }, i| (point(points, at(words, i * 10)), point(points, at(words, i * 10 + 1)), point(points, at(words, i * 10 + 2)))

	## The triangle across from corner k, -1 at the outer border.
	next : Tris, I32, I32 -> I32
	next = |t, i, k| at(t.words, i * 10 + 3 + k)

	## Walk from triangle t to p, up to the first fixed side.
	toward : Tris, I32, Exact.Point -> [Inside(I32), Stopped(I32, I32)]
	toward = |{ words, points, .. }, from, p| {
		var $t = from
		var $answer = Inside(from)
		var $go = True
		while $go {
			(a, b, c) = (at(words, $t * 10), at(words, $t * 10 + 1), at(words, $t * 10 + 2))
			(pa, pb, pc) = (point(points, a), point(points, b), point(points, c))
			k = if (Exact.cross(pa, pb, p) < 0) 2.I32 else if (Exact.cross(pb, pc, p) < 0) 0 else if (Exact.cross(pc, pa, p) < 0) 1 else -1
			if k < 0 {
				$answer = Inside($t)
				$go = False
			} else if at(words, $t * 10 + 6 + k) > 0 {
				$answer = Stopped(at(words, $t * 10 + (k + 1) % 3), at(words, $t * 10 + (k + 2) % 3))
				$go = False
			} else {
				$t = at(words, $t * 10 + 3 + k)
			}
		}
		$answer
	}

	## Add a point, or find the one that is there.
	add : Tris, Exact.Point -> (Tris, I32)
	add = |{ words, points, spots, free_tris, free_points, changed, queue, last }, p| {
		t = walk(words, points, last, p)
		a = at(words, t * 10)
		b = at(words, t * 10 + 1)
		c = at(words, t * 10 + 2)
		pa = point(points, a)
		pb = point(points, b)
		pc = point(points, c)
		if pa == p or pb == p or pc == p {
			v = if (pa == p) a else if (pb == p) b else c
			({ words, points, spots, free_tris, free_points, changed, queue, last: t }, v)
		} else {
			(points2, free_points2, v) = match free_points.last() {
				Ok(slot) => (points.set(slot.to_u64_wrap(), p) ?? [], free_points.drop_last(1), slot)
				Err(_) => (points.append(p), free_points, points.len().to_i32_wrap())
			}
			spots2 = if (v.to_u64_wrap() < spots.len()) spots else spots.append(-1)
			# When p lies on a side, that is the side across from corner r.
			r = if (Exact.cross(pa, pb, p) == 0) 2.I32 else if (Exact.cross(pc, pa, p) == 0) 1 else 0
			on = Exact.cross(pb, pc, p) == 0 or r > 0
			i = t * 10
			(ra, rb, rc) = (at(words, i + r), at(words, i + (r + 1) % 3), at(words, i + (r + 2) % 3))
			(na, nb, nc) = (at(words, i + 3 + r), at(words, i + 3 + (r + 1) % 3), at(words, i + 3 + (r + 2) % 3))
			(fa, fb, fc) = (at(words, i + 6 + r), at(words, i + 6 + (r + 1) % 3), at(words, i + 6 + (r + 2) % 3))
			halves = if (on) fa else 0
			g1 = taken(words, free_tris)
			g2 = taken(g1.words, g1.free_tris)
			(t2, t3) = (g1.t, g2.t)
			# Three triangles around p. When p lies on b c, the first one is flat, and the flip across b c
			# makes it right.
			o = { words: g2.words, spots: spots2, changed }
				|> write(t, { a: v, b: rb, c: rc }, { a: na, b: t2, c: t3 }, { a: if (on) 0 else fa, b: halves, c: halves })
				|> write(t2, { a: v, b: rc, c: ra }, { a: nb, b: t3, c: t }, { a: fb, b: 0, c: halves })
				|> write(t3, { a: v, b: ra, c: rb }, { a: nc, b: t, c: t2 }, { a: fc, b: halves, c: 0 })
				|> relink(nb, t, t2)
				|> relink(nc, t, t3)
			flat = on and na >= 0
			o2 = if (flat) flip(o, t) else o
			queue2 = queue.append(pair(rc, ra)).append(pair(ra, rb))
			queue3 = if flat {
				d = at(o2.words, t * 10 + 2)
				queue2.append(pair(rb, d)).append(pair(d, rc))
			} else {
				queue2.append(pair(rb, rc))
			}
			(settle({ words: o2.words, points: points2, spots: o2.spots, free_tris: g2.free_tris, free_points: free_points2, changed: o2.changed, queue: queue3, last: t }), v)
		}
	}

	## Fix the line from u to v once more. It may run through other points, but not across a
	## fixed side.
	fix : Tris, I32, I32 -> Tris
	fix = |{ words, points, spots, free_tris, free_points, changed, queue, last }, u, v| {
		var $o = { words, spots, changed }
		var $queue = queue
		var $from = u
		while $from != v {
			(o, queue2, end) = joined($o, points, $queue, $from, v)
			(words3, spots3, changed3) = (o.words, o.spots, o.changed)
			words4 = counted(words3, spots3, $from, end, 1)
			$o = { words: words4, spots: spots3, changed: changed3 }
			$queue = queue2
			$from = end
		}
		settle({ words: $o.words, points, spots: $o.spots, free_tris, free_points, changed: $o.changed, queue: $queue, last })
	}

	## Take back one `fix` of the line from u to v.
	loosen : Tris, I32, I32 -> Tris
	loosen = |{ words, points, spots, free_tris, free_points, changed, queue, last }, u, v| {
		var $words = words
		var $queue = queue
		var $from = u
		while $from != v {
			end = ahead($words, spots, points, $from, v)
			if end < 0 {
				crash "navmesh: a side that is not fixed was loosened"
			}
			$words = counted($words, spots, $from, end, -1)
			$queue = $queue.append(pair($from, end))
			$from = end
		}
		settle({ words: $words, points, spots, free_tris, free_points, changed, queue: $queue, last })
	}

	## Take away a point. Fixed lines that run through it stay: each comes and goes in one
	## direction, so its two sides here are fixed equally often.
	drop : Tris, I32 -> Tris
	drop = |t, v| {
		var $t = t
		var $lines = []
		var $side = held_side($t.words, $t.spots, v)
		while $side.times > 0 {
			(u, times) = ($side.u, $side.times)
			(pu, pv) = (point($t.points, u), point($t.points, v))
			w = beyond($t, v, { x: 2 * pv.x - pu.x, z: 2 * pv.z - pu.z })
			if w < 0 {
				crash "navmesh: a point at the end of a fixed side was taken away"
			}
			var $n = times
			while $n > 0 {
				$t = $t.loosen(u, v)
				$t = $t.loosen(v, w)
				$n = $n - 1
			}
			$lines = $lines.append({ u, w, times })
			$side = held_side($t.words, $t.spots, v)
		}
		$t = $t.remove(v)
		for line in $lines {
			var $n = line.times
			while $n > 0 {
				$t = $t.fix(line.u, line.w)
				$n = $n - 1
			}
		}
		$t
	}

	## How often the side from u to v is fixed.
	fixed : Tris, I32, I32 -> I32
	fixed = |{ words, spots, .. }, u, v| {
		s = side_of(words, spots, u, v)
		if (s.t < 0) 0 else at(words, s.t * 10 + 6 + s.k)
	}

	## Whether a fixed side ends at v.
	held : Tris, I32 -> Bool
	held = |{ words, spots, .. }, v| held_side(words, spots, v).times > 0

	## Take away a point that is not `held`. Flips remove the sides at v until three are left.
	remove : Tris, I32 -> Tris
	remove = |{ words, points, spots, free_tris, free_points, changed, queue, last: _ }, v| {
		p = point(points, v)
		var $o = { words, spots, changed }
		var $queue = queue
		var $t = at(spots, v)
		var $left = degree(words, $t, v)
		while $left > 3 {
			# The triangles v a b and v b c. The side v b can turn into a c when a b c turns left and v lies
			# to the left of a c. With four sides, v may lie on a c.
			k = corner($o.words, $t, v)
			a = at($o.words, $t * 10 + (k + 1) % 3)
			b = at($o.words, $t * 10 + (k + 2) % 3)
			next = at($o.words, $t * 10 + 3 + (k + 1) % 3)
			c = at($o.words, next * 10 + (corner($o.words, next, v) + 2) % 3)
			(pa, pc) = (point(points, a), point(points, c))
			away = Exact.cross(pa, pc, p)
			if Exact.cross(pa, point(points, b), pc) > 0 and (away > 0 or (away == 0 and $left == 4)) {
				# `flip` turns the side across from the first corner, here a.
				$o = flip(turned($o, $t, (k + 1) % 3), $t)
				$queue = $queue.append(pair(a, b)).append(pair(b, c)).append(pair(a, c))
				$t = at($o.spots, v)
				$left = $left - 1
			} else {
				$t = next
			}
		}
		# The last three: v a b, v b c and v c a become a b c.
		k = corner($o.words, $t, v)
		(a, b) = (at($o.words, $t * 10 + (k + 1) % 3), at($o.words, $t * 10 + (k + 2) % 3))
		t2 = at($o.words, $t * 10 + 3 + (k + 1) % 3)
		k2 = corner($o.words, t2, v)
		c = at($o.words, t2 * 10 + (k2 + 2) % 3)
		t3 = at($o.words, t2 * 10 + 3 + (k2 + 1) % 3)
		k3 = corner($o.words, t3, v)
		n = { a: at($o.words, t2 * 10 + 3 + k2), b: at($o.words, t3 * 10 + 3 + k3), c: at($o.words, $t * 10 + 3 + k) }
		f = { a: at($o.words, t2 * 10 + 6 + k2), b: at($o.words, t3 * 10 + 6 + k3), c: at($o.words, $t * 10 + 6 + k) }
		o = $o |> write($t, { a, b, c }, n, f) |> relink(n.a, t2, $t) |> relink(n.b, t3, $t)
		words2 = o.words |> put(t2 * 10, -1) |> put(t2 * 10 + 3, $t) |> put(t3 * 10, -1) |> put(t3 * 10 + 3, $t)
		queue2 = $queue.append(pair(a, b)).append(pair(b, c)).append(pair(c, a))
		settle({ words: words2, points, spots: put(o.spots, v, -1), free_tris: free_tris.append(t2).append(t3), free_points: free_points.append(v), changed: o.changed.append(t2).append(t3), queue: queue2, last: $t })
	}

	## The triangle with a side from u to v in left turn, and the corner across from that side. -1: none.
	side_at : Tris, I32, I32 -> { t : I32, k : I32 }
	side_at = |{ words, spots, .. }, u, v| side_of(words, spots, u, v)
}

Three : { a : I32, b : I32, c : I32 }

# The lists that a change of triangles writes.
Out : { words : List(I32), spots : List(I32), changed : List(I32) }

at : List(I32), I32 -> I32
at = |l, i| l.get(i.to_u64_wrap()) ?? -1

put : List(I32), I32, I32 -> List(I32)
put = |l, i, value| l.set(i.to_u64_wrap(), value) ?? []

point : List(Exact.Point), I32 -> Exact.Point
point = |l, i| l.get(i.to_u64_wrap()) ?? { x: 0, z: 0 }

pair : I32, I32 -> U64
pair = |u, v| u.to_u64_wrap().shl_wrap(32).bitwise_or(v.to_u64_wrap())

corner : List(I32), I32, I32 -> I32
corner = |words, t, v| if (at(words, t * 10) == v) 0 else if (at(words, t * 10 + 1) == v) 1 else 2

# Triangle t with corners, neighbours and fixed sides. Each neighbour is across from its corner.
write : Out, I32, Three, Three, Three -> Out
write = |{ words, spots, changed }, t, v, n, f| {
	i = t * 10
	{
		words: words
			|> put(i, v.a)
			|> put(i + 1, v.b)
			|> put(i + 2, v.c)
			|> put(i + 3, n.a)
			|> put(i + 4, n.b)
			|> put(i + 5, n.c)
			|> put(i + 6, f.a)
			|> put(i + 7, f.b)
			|> put(i + 8, f.c),
		spots: spots |> put(v.a, t) |> put(v.b, t) |> put(v.c, t),
		changed: changed.append(t),
	}
}

relink : Out, I32, I32, I32 -> Out
relink = |{ words, spots, changed }, t, from, to| if t < 0 {
	{ words, spots, changed }
} else {
	i = t * 10 + 3
	k = if (at(words, i) == from) 0.I32 else if (at(words, i + 1) == from) 1 else 2
	{ words: put(words, i + k, to), spots, changed }
}

# The place of a new triangle.
taken : List(I32), List(I32) -> { words : List(I32), free_tris : List(I32), t : I32 }
taken = |words, free_tris| match free_tris.last() {
	Ok(t) => { words, free_tris: free_tris.drop_last(1), t }
	Err(_) => {
		t = (words.len() // 10).to_i32_wrap()
		{ words: words.append(0).append(0).append(0).append(-1).append(-1).append(-1).append(0).append(0).append(0).append(0), free_tris, t }
	}
}

# The same triangle with corner k first.
turned : Out, I32, I32 -> Out
turned = |o, t, k| if (k == 0) o else {
	i = t * 10
	three = |words, from| { a: at(words, from + k), b: at(words, from + (k + 1) % 3), c: at(words, from + (k + 2) % 3) }
	v = three(o.words, i)
	n = three(o.words, i + 3)
	f = three(o.words, i + 6)
	write(o, t, v, n, f)
}

# Triangle t = (p, b, c) and the one across b c, with the corner d: flip b c to p d.
flip : Out, I32 -> Out
flip = |o, t| {
	i = t * 10
	(p, b, c) = (at(o.words, i), at(o.words, i + 1), at(o.words, i + 2))
	(n_cp, n_pb) = (at(o.words, i + 4), at(o.words, i + 5))
	(f_cp, f_pb) = (at(o.words, i + 7), at(o.words, i + 8))
	u = at(o.words, i + 3)
	j = u * 10
	k = (corner(o.words, u, c) + 2) % 3
	d = at(o.words, j + k)
	(n_bd, n_dc) = (at(o.words, j + 3 + (k + 1) % 3), at(o.words, j + 3 + (k + 2) % 3))
	(f_bd, f_dc) = (at(o.words, j + 6 + (k + 1) % 3), at(o.words, j + 6 + (k + 2) % 3))
	o
		|> write(t, { a: p, b, c: d }, { a: n_bd, b: u, c: n_pb }, { a: f_bd, b: 0, c: f_pb })
		|> write(u, { a: p, b: d, c }, { a: n_dc, b: n_cp, c: t }, { a: f_dc, b: f_cp, c: 0 })
		|> relink(n_bd, u, t)
		|> relink(n_cp, t, u)
}

side_of : List(I32), List(I32), I32, I32 -> { t : I32, k : I32 }
side_of = |words, spots, u, v| {
	first = at(spots, u)
	var $t = first
	# To the left around u. At the border of the square, to the right from the first triangle again.
	var $turn = 1.I32
	var $found = { t: -1.I32, k: 0.I32 }
	while $t >= 0 {
		k = corner(words, $t, u)
		if at(words, $t * 10 + (k + 1) % 3) == v {
			$found = { t: $t, k: (k + 2) % 3 }
			$t = -1
		} else {
			$t = at(words, $t * 10 + 3 + (k + $turn) % 3)
			if $t < 0 and $turn == 1 {
				$turn = 2
				$t = at(words, first * 10 + 3 + (corner(words, first, u) + 2) % 3)
			} else if $t == first {
				$t = -1
			}
		}
	}
	$found
}

degree : List(I32), I32, I32 -> I32
degree = |words, first, v| {
	var $t = first
	var $n = 0.I32
	var $go = True
	while $go {
		$t = at(words, $t * 10 + 3 + (corner(words, $t, v) + 1) % 3)
		$n = $n + 1
		$go = $t != first
	}
	$n
}

counted : List(I32), List(I32), I32, I32, I32 -> List(I32)
counted = |words, spots, u, v, more| {
	s = side_of(words, spots, u, v)
	r = side_of(words, spots, v, u)
	i = s.t * 10 + 6 + s.k
	j = r.t * 10 + 6 + r.k
	n = at(words, i) + more
	words |> put(i, n) |> put(j, n)
}

walk : List(I32), List(Exact.Point), I32, Exact.Point -> I32
walk = |words, points, from, p| {
	var $t = from
	while at(words, $t * 10) < 0 {
		$t = at(words, $t * 10 + 3)
	}
	var $go = True
	# A walk that tests the sides in a fixed order can loop between fixed sides. A pseudorandom
	# first side ends each loop.
	var $dice = 1.I32
	while $go {
		$go = False
		var $n = 0.I32
		while $n < 3 {
			k = ($dice // 8 + $n) % 3
			b = point(points, at(words, $t * 10 + (k + 1) % 3))
			c = point(points, at(words, $t * 10 + (k + 2) % 3))
			if Exact.cross(b, c, p) < 0 {
				$t = at(words, $t * 10 + 3 + k)
				$go = True
				$n = 3
			} else {
				$n = $n + 1
			}
		}
		$dice = ($dice * 141 + 28411) % 134456
	}
	$t
}

# A fixed side at v: its other end and how often it is fixed. 0: none.
held_side : List(I32), List(I32), I32 -> { u : I32, times : I32 }
held_side = |words, spots, v| {
	first = at(spots, v)
	var $t = first
	var $found = { u: -1.I32, times: 0.I32 }
	while $t >= 0 {
		k = corner(words, $t, v)
		# The side from v to the next corner lies across from the corner after that.
		times = at(words, $t * 10 + 6 + (k + 2) % 3)
		if times > 0 {
			$found = { u: at(words, $t * 10 + (k + 1) % 3), times }
			$t = -1
		} else {
			$t = at(words, $t * 10 + 3 + (k + 1) % 3)
			if $t == first {
				$t = -1
			}
		}
	}
	$found
}

# The neighbour of v on the line from v to p, on the side of p, by a fixed side. -1: none.
beyond : Tris, I32, Exact.Point -> I32
beyond = |{ words, spots, points, .. }, v, p| {
	first = at(spots, v)
	pv = point(points, v)
	var $t = first
	var $found = -1.I32
	while $t >= 0 {
		k = corner(words, $t, v)
		u = at(words, $t * 10 + (k + 1) % 3)
		if at(words, $t * 10 + 6 + (k + 2) % 3) > 0 and on_way(pv, p, point(points, u)) {
			$found = u
			$t = -1
		} else {
			$t = at(words, $t * 10 + 3 + (k + 1) % 3)
			if $t == first {
				$t = -1
			}
		}
	}
	$found
}

# Whether q lies on the ray from a through b, and is not a.
on_way : Exact.Point, Exact.Point, Exact.Point -> Bool
on_way = |a, b, q| Exact.cross(a, b, q) == 0 and (b.x - a.x) * (q.x - a.x) + (b.z - a.z) * (q.z - a.z) > 0

# The neighbour of u on the line from u to v. -1: none.
ahead : List(I32), List(I32), List(Exact.Point), I32, I32 -> I32
ahead = |words, spots, points, u, v| {
	(pu, pv) = (point(points, u), point(points, v))
	first = at(spots, u)
	var $t = first
	var $found = -1.I32
	while $t >= 0 {
		k = corner(words, $t, u)
		w = at(words, $t * 10 + (k + 1) % 3)
		if on_way(pu, pv, point(points, w)) {
			$found = w
			$t = -1
		} else {
			$t = at(words, $t * 10 + 3 + (k + 1) % 3)
			if $t == first {
				$t = -1
			}
		}
	}
	$found
}

# Make a side from u toward v, up to the first point on that line. Flip each side that it crosses.
# The new sides go into the queue. The last part of the answer is the point that it reached.
joined : Out, List(Exact.Point), List(U64), I32, I32 -> (Out, List(U64), I32)
joined = |o, points, queue, u, v| {
	near = ahead(o.words, o.spots, points, u, v)
	if near >= 0 {
		(o, queue, near)
	} else {
		pu = point(points, u)
		pv = point(points, v)
		# The triangle at u through which the line leaves.
		var $t = at(o.spots, u)
		var $k = corner(o.words, $t, u)
		while Exact.cross(pu, pv, point(points, at(o.words, $t * 10 + ($k + 1) % 3))) >= 0 or Exact.cross(pu, pv, point(points, at(o.words, $t * 10 + ($k + 2) % 3))) <= 0 {
			$t = at(o.words, $t * 10 + 3 + ($k + 1) % 3)
			$k = corner(o.words, $t, u)
		}
		# The sides on the way, each from its right to its left end.
		var $right = at(o.words, $t * 10 + ($k + 1) % 3)
		var $left = at(o.words, $t * 10 + ($k + 2) % 3)
		var $sides = [pair($right, $left)]
		var $crossed = at(o.words, $t * 10 + 6 + $k)
		$t = at(o.words, $t * 10 + 3 + $k)
		var $end = -1.I32
		while $end < 0 {
			tip = at(o.words, $t * 10 + 3 - corner(o.words, $t, $right) - corner(o.words, $t, $left))
			side = Exact.cross(pu, pv, point(points, tip))
			if side == 0 {
				$end = tip
			} else {
				behind = corner(o.words, $t, if (side < 0) $right else $left)
				$crossed = $crossed.max(at(o.words, $t * 10 + 6 + behind))
				$t = at(o.words, $t * 10 + 3 + behind)
				if side < 0 {
					$right = tip
				} else {
					$left = tip
				}
				$sides = $sides.append(pair($right, $left))
			}
		}
		if $crossed > 0 {
			crash "navmesh: two fixed sides cross"
		}
		var $o = o
		var $queue = queue
		var $i = 0.U64
		while $i < $sides.len() {
			both = $sides.get($i) ?? 0
			(right, left) = (both.shr_zf_wrap(32).to_i32_wrap(), both.to_i32_wrap())
			s = side_of($o.words, $o.spots, right, left)
			p = at($o.words, s.t * 10 + s.k)
			far = at($o.words, s.t * 10 + 3 + s.k)
			d = at($o.words, far * 10 + 3 - corner($o.words, far, right) - corner($o.words, far, left))
			(pp, pd) = (point(points, p), point(points, d))
			# The side can flip when the two triangles form a convex shape. Else it goes to the end of the queue.
			(r, l) = (Exact.cross(pp, pd, point(points, right)), Exact.cross(pp, pd, point(points, left)))
			if (r > 0 and l < 0) or (r < 0 and l > 0) {
				$o = flip(turned($o, s.t, s.k), s.t)
				sp = Exact.cross(pu, pv, pp)
				sd = Exact.cross(pu, pv, pd)
				if sp < 0 and sd > 0 {
					$sides = $sides.append(pair(p, d))
				} else if sp > 0 and sd < 0 {
					$sides = $sides.append(pair(d, p))
				} else {
					$queue = $queue.append(pair(p, d))
				}
			} else {
				$sides = $sides.append(both)
			}
			$i = $i + 1
		}
		($o, $queue, $end)
	}
}

# Flip sides until each side that is not fixed passes the test. A flip puts the four sides around it
# into the queue.
settle : Tris -> Tris
settle = |{ words, points, spots, free_tris, free_points, changed, queue, last }| {
	var $o = { words, spots, changed }
	var $queue = queue
	while $queue.len() > 0 {
		both = $queue.last() ?? 0
		$queue = $queue.drop_last(1)
		(u, v) = (both.shr_zf_wrap(32).to_i32_wrap(), both.to_i32_wrap())
		s = side_of($o.words, $o.spots, u, v)
		if s.t >= 0 and at($o.words, s.t * 10 + 6 + s.k) == 0 {
			across = at($o.words, s.t * 10 + 3 + s.k)
			if across >= 0 {
				a = at($o.words, s.t * 10 + s.k)
				d = at($o.words, across * 10 + 3 - corner($o.words, across, u) - corner($o.words, across, v))
				if Exact.turns(point(points, a), point(points, u), point(points, v), point(points, d)) {
					$o = flip(turned($o, s.t, s.k), s.t)
					$queue = $queue.append(pair(a, u)).append(pair(u, d)).append(pair(d, v)).append(pair(v, a))
				}
			}
		}
	}
	{ words: $o.words, points, spots: $o.spots, free_tris, free_points, changed: $o.changed, queue: $queue, last }
}
