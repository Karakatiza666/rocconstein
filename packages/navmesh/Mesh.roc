import Exact
import Near
import Sides
import Tris

## The ground of a map as triangles, made from the polygons of its areas. It does not change
## while the game runs.
Mesh(k) :: {
	side : I64,
	tris : Tris,
	kind_at : List(I32),
	kinds : List(k),
	sides : List(Sides.Side),
	near_sides : Near,
	near_points : Near,
}.{
	Point : { x : F32, z : F32 }
	Area : { x0 : F32, z0 : F32, x1 : F32, z1 : F32 }

	## The polygons of a map, as `areas.outlines` gives them, with lengths in 1/16 m. A shape
	## covers the points around which its rings turn, inside of its owner. Later shapes lie on
	## earlier ones.
	Outlines(kind) : {
		side : I32,
		points : List({ x : I32, z : I32 }),
		rings : List({ first : U32, count : U32 }),
		shapes : List({ ring : U32, rings : U32, owner : U32 }),
		kinds : List(kind),
		below : kind,
	}

	## `side`: the longest side of a triangle in metres. `least`: a side shorter than this is not
	## cut to make better triangles.
	new : Mesh.Outlines(k), { side : F32, least : F32 } -> Mesh(k)
		where [k.is_eq : k, k -> Bool]
	new = |outlines, size| {
		width = outlines.side.to_i64()
		all = Sides.arranged(width, border(width).concat(ring_sides(outlines)), [])
		(kinds, kind_of) = distinct(outlines)
		plain = triangles(width, all, [])
		first_kinds = regions(plain, |p| kind_of.get(top_shape(outlines, p)) ?? 0, width)
		# A side with one kind on both sides has no use.
		kept = all.keep_if(
			|s| {
				(u, v) = (id_of(plain, s.a), id_of(plain, s.b))
				on = |c, d| {
					t = plain.side_at(c, d).t
					first_kinds.get(t.to_u64_wrap()) ?? -1
				}
				on(u, v) != on(v, u)
			},
		)
		var $t = refined(triangles(width, kept, []), width, units(size.side), units(size.least))
		var $sides = fixed_sides($t)
		var $settled = Sides.arranged(width, $sides, inner_points($t))
		while $settled != $sides {
			$t = triangles(width, $settled, inner_points($t))
			$sides = $settled
			$settled = Sides.arranged(width, $sides, inner_points($t))
		}
		kind_at = regions($t, |p| (first_kinds.get(plain.find(0, p).to_u64_wrap()) ?? 0), width)
		points = $t.all_points()
		{
			side: width,
			tris: $t.forget(),
			kind_at,
			kinds,
			sides: $sides,
			near_sides: Near.of(width, $sides.map(|s| Near.around(s.a, s.b, 0))),
			near_points: Near.of(width, points.map(|p| Near.around(p, p, 0))),
		}
	}

	tris : Mesh(k) -> Tris
	tris = |m| m.tris

	## The number of the kind of each triangle in `kinds`, -1 outside of the map.
	kind_under : Mesh(k) -> List(I32)
	kind_under = |m| m.kind_at

	## Each kind once.
	all_kinds : Mesh(k) -> List(k)
	all_kinds = |m| m.kinds

	sides : Mesh(k) -> List(Sides.Side)
	sides = |m| m.sides

	near_sides : Mesh(k) -> Near
	near_sides = |m| m.near_sides

	near_points : Mesh(k) -> Near
	near_points = |m| m.near_points

	## The side of the map in 1/16 m.
	side_units : Mesh(k) -> I64
	side_units = |m| m.side
}

# How far the outer square lies around the map.
margin : I64
margin = 64

units : F32 -> I64
units = |metres| (metres * 16).round_to_i64_try() ?? 1

border : I64 -> List(Sides.Side)
border = |w| {
	(a, b, c, d) = ({ x: 0, z: 0 }, { x: w, z: 0 }, { x: w, z: w }, { x: 0, z: w })
	[{ a, b }, { a: b, b: c }, { a: c, b: d }, { a: d, b: a }]
}

ring_sides : Mesh.Outlines(k) -> List(Sides.Side)
ring_sides = |{ points, rings, .. }| {
	var $out = List.with_capacity(points.len())
	for ring in rings {
		var $i = 0.U32
		while $i < ring.count {
			$out = $out.append({ a: ring_point(points, ring, $i), b: ring_point(points, ring, ($i + 1) % ring.count) })
			$i = $i + 1
		}
	}
	$out
}

ring_point : List({ x : I32, z : I32 }), { first : U32, count : U32 }, U32 -> Exact.Point
ring_point = |points, ring, i| {
	p = points.get((ring.first + i).to_u64()) ?? { x: 0, z: 0 }
	{ x: p.x.to_i64(), z: p.z.to_i64() }
}

# Each kind once with `below` first, and the number of the kind of each shape. The last number is
# that of `below`.
distinct : Mesh.Outlines(k) -> (List(k), List(I32))
	where [k.is_eq : k, k -> Bool]
distinct = |{ kinds, below, .. }| {
	var $all = [below]
	var $of = List.with_capacity(kinds.len() + 1)
	for kind in kinds {
		n = $all.find_first_index(|other| other == kind) ?? $all.len()
		if n == $all.len() {
			$all = $all.append(kind)
		}
		$of = $of.append(n.to_i32_wrap())
	}
	($all, $of.append(0))
}

# The number of the top shape at a point, or the number of shapes when none is there.
top_shape : Mesh.Outlines(k), Exact.Point -> U64
top_shape = |{ points, rings, shapes, .. }, p| {
	var $found = shapes.len()
	var $i = shapes.len()
	while $i > 0 {
		$i = $i - 1
		if covers(points, rings, shapes, $i, p) {
			$found = $i
			$i = 0
		}
	}
	$found
}

covers : List({ x : I32, z : I32 }), List({ first : U32, count : U32 }), List({ ring : U32, rings : U32, owner : U32 }), U64, Exact.Point -> Bool
covers = |points, rings, shapes, i, p| {
	shape = shapes.get(i) ?? { ring: 0, rings: 0, owner: 0xFFFF_FFFF }
	var $turns = 0.I64
	var $r = shape.ring
	while $r < shape.ring + shape.rings {
		ring = rings.get($r.to_u64()) ?? { first: 0, count: 0 }
		var $n = 0.U32
		while $n < ring.count {
			a = ring_point(points, ring, $n)
			b = ring_point(points, ring, ($n + 1) % ring.count)
			$turns = $turns + turn(a, b, p)
			$n = $n + 1
		}
		$r = $r + 1
	}
	$turns != 0 and (shape.owner == 0xFFFF_FFFF or covers(points, rings, shapes, shape.owner.to_u64(), p))
}

# What the side from a to b adds to the number of turns around p.
turn : Exact.Point, Exact.Point, Exact.Point -> I64
turn = |a, b, p| if a.z <= p.z {
	if (b.z > p.z and Exact.cross(a, b, p) > 0) 1 else 0
} else {
	if (b.z <= p.z and Exact.cross(a, b, p) < 0) -1 else 0
}

id_of : Tris, Exact.Point -> I32
id_of = |t, p| t.corner_at(t.find(0, p), p)

triangles : I64, List(Sides.Side), List(Exact.Point) -> Tris
triangles = |width, sides, points| {
	var $t = Tris.square(width, margin)
	for p in points {
		$t = $t.add(p).0.forget()
	}
	for s in sides {
		(t1, u) = $t.add(s.a)
		(t2, v) = t1.add(s.b)
		$t = t2.fix(u, v).forget()
	}
	$t
}

# The points but for the four of the outer square.
inner_points : Tris -> List(Exact.Point)
inner_points = |t| t.all_points().drop_first(4)

# Each fixed side once.
fixed_sides : Tris -> List(Sides.Side)
fixed_sides = |t| {
	words = t.all_words()
	points = t.all_points()
	var $out = []
	var $i = 0.U64
	while $i < words.len() {
		for k in [0.U64, 1, 2] {
			a = at(points, words, $i + (k + 1) % 3)
			b = at(points, words, $i + (k + 2) % 3)
			if (words.get($i + 6 + k) ?? 0) > 0 and Exact.less(a, b) {
				$out = $out.append({ a, b })
			}
		}
		$i = $i + 10
	}
	$out.sort_with(|s, o| if (s.a == o.a and s.b == o.b) Same else if (Exact.less(s.a, o.a) or (s.a == o.a and Exact.less(s.b, o.b))) Before else After)
}

at : List(Exact.Point), List(I32), U64 -> Exact.Point
at = |points, words, i| points.get((words.get(i) ?? 0).to_u64_wrap()) ?? { x: 0, z: 0 }

# One look at the kind for each region between fixed sides, in the middle of its largest triangle.
regions : Tris, (Exact.Point -> I32), I64 -> List(I32)
regions = |t, kind_of, width| {
	words = t.all_words()
	points = t.all_points()
	count = words.len() // 10
	var $kinds = List.repeat(-2.I32, count)
	var $from = 0.U64
	while $from < count {
		if ($kinds.get($from) ?? 0) == -2 {
			var $region = [$from]
			$kinds = $kinds.set($from, -1) ?? []
			var $n = 0.U64
			var $best = { size: 0.I64, middle: { x: -1.I64, z: -1.I64 } }
			while $n < $region.len() {
				i = ($region.get($n) ?? 0) * 10
				a = at(points, words, i)
				b = at(points, words, i + 1)
				c = at(points, words, i + 2)
				size = Exact.cross(a, b, c)
				if size > $best.size {
					$best = { size, middle: { x: (a.x + b.x + c.x) // 3, z: (a.z + b.z + c.z) // 3 } }
				}
				for k in [0.U64, 1, 2] {
					next = words.get(i + 3 + k) ?? -1
					if next >= 0 and (words.get(i + 6 + k) ?? 0) == 0 and ($kinds.get(next.to_u64_wrap()) ?? 0) == -2 {
						$kinds = $kinds.set(next.to_u64_wrap(), -1) ?? []
						$region = $region.append(next.to_u64_wrap())
					}
				}
				$n = $n + 1
			}
			m = $best.middle
			# The border of the map is fixed, so a region lies inside or outside as a whole.
			first = ($region.get(0) ?? 0) * 10
			outside = [0.U64, 1, 2].any(
				|k| {
					p = at(points, words, first + k)
					p.x < 0 or p.z < 0 or p.x > width or p.z > width
				},
			)
			kind = if (outside or m.x < 0 or m.z < 0 or m.x >= width or m.z >= width) -1 else kind_of(m)
			for i in $region {
				$kinds = $kinds.set(i, kind) ?? []
			}
		}
		$from = $from + 1
	}
	$kinds
}

# Add points until each triangle in the map has sides of at most `most` and no small angle. The angle of
# a triangle with a side of `least` or shorter stays.
refined : Tris, I64, I64, I64 -> Tris
refined = |t, width, most, least| {
	var $t = t
	var $more = True
	var $round = 0.U64
	while $more and $round < 40 {
		before = $t.len()
		var $i = 0.I32
		while $i < $t.len() {
			var $try = 0.U64
			while $try < 8 {
				$try = match fault($t, $i, width, most, least) {
					Good => 8
					Point(p) => {
						$t = $t.add(p).0.forget()
						$try + 1
					}
					Side(u, v) => {
						$t = halved($t, u, v)
						$try + 1
					}
				}
			}
			$i = $i + 1
		}
		$more = $t.len() > before
		$round = $round + 1
	}
	$t
}

# What makes triangle t better: a point in the middle of its circle, or, when a fixed side lies on the
# way there, a point on that side.
fault : Tris, I32, I64, I64, I64 -> [Good, Point(Exact.Point), Side(I32, I32)]
fault = |t, i, width, most, least| {
	words = t.all_words()
	points = t.all_points()
	first = i.to_u64_wrap() * 10
	a = at(points, words, first)
	b = at(points, words, first + 1)
	c = at(points, words, first + 2)
	(mx, mz) = (a.x + b.x + c.x, a.z + b.z + c.z)
	ab = Exact.square(a, b)
	bc = Exact.square(b, c)
	ca = Exact.square(c, a)
	low = ab.min(bc).min(ca)
	high = ab.max(bc).max(ca)
	mid = ab + bc + ca - low - high
	size = Exact.cross(a, b, c)
	# The sine of the least angle is below 1 / sqrt 8, about 21 degrees.
	thin = low > least * least and high.to_i128() * mid.to_i128() > 8 * size.to_i128() * size.to_i128()
	if mx <= 0 or mz <= 0 or mx >= 3 * width or mz >= 3 * width or !(thin or high > most * most) {
		Good
	} else {
		(bx, bz, cx, cz) = ((b.x - a.x).to_i128(), (b.z - a.z).to_i128(), (c.x - a.x).to_i128(), (c.z - a.z).to_i128())
		twice = 2 * size.to_i128()
		middle = {
			x: a.x + ((cz * ab.to_i128() - bz * ca.to_i128()) // twice).to_i64_wrap(),
			z: a.z + ((bx * ca.to_i128() - cx * ab.to_i128()) // twice).to_i64_wrap(),
		}
		match t.toward(i, middle) {
			Inside(p_triangle) => if (t.corner_at(p_triangle, middle) >= 0) Good else Point(middle)
			Stopped(u, v) => {
				(pu, pv) = (point(points, u), point(points, v))
				if (Exact.square(pu, pv) > 4 * least * least) Side(u, v) else Good
			}
		}
	}
}

point : List(Exact.Point), I32 -> Exact.Point
point = |points, i| points.get(i.to_u64_wrap()) ?? { x: 0, z: 0 }

# Cut a fixed side in its middle. The middle is rounded, so the halves can bend a little.
halved : Tris, I32, I32 -> Tris
halved = |t, u, v| {
	times = t.fixed(u, v)
	(pu, pv) = (point(t.all_points(), u), point(t.all_points(), v))
	var $t = t
	var $n = times
	while $n > 0 {
		$t = $t.loosen(u, v)
		$n = $n - 1
	}
	(t2, m) = $t.add({ x: (pu.x + pv.x) // 2, z: (pu.z + pv.z) // 2 })
	$t = t2
	while $n < times {
		$t = $t.fix(u, m)
		$t = $t.fix(m, v)
		$n = $n + 1
	}
	$t.forget()
}
