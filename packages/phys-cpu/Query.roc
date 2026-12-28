## Rays and overlaps against the static geometry of the CPU world (`Mesh`), at the pose of its
## body. Shapes without geometry of their own are in `phys.Cast`.
import math.Math
import math.Quat
import math.Vec3
import phys.Cast
import phys.Phys
import phys.Wire
import Collide
import Mesh

Query :: [].{

	## A ray against any shape. The normal of a triangle faces the ray, so a triangle has two sides.
	ray : Mesh.Table, Phys.Shape, V, Q, V, V, F32 -> Cast.Hit
	ray = |meshes, shape, p, q, origin, dir, len| {
		geometry = Mesh.get(meshes, shape)
		if geometry == Nothing {
			return Cast.ray(shape, { x: p.x, y: p.y, z: p.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w }, origin, dir, len)
		}
		back = Quat.conjugate(q)
		o = Quat.rotate(Vec3.sub(origin, p), back)
		l = Quat.rotate(dir, back)
		found = ray_geometry(geometry, o, l, len)
		if found.hit {
			Hit({ t: found.t, point: Vec3.add(origin, Vec3.scale(dir, found.t)), normal: Quat.rotate(found.normal, q) })
		} else {
			Miss
		}
	}

	## The nearest point of any shape to `centre`, when it is within r.
	overlap : Mesh.Table, Phys.Shape, V, Q, V, F32 -> Cast.Hit
	overlap = |meshes, shape, p, q, centre, r| {
		geometry = Mesh.get(meshes, shape)
		if geometry == Nothing {
			return Cast.overlap(shape, { x: p.x, y: p.y, z: p.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w }, centre, r)
		}
		found = near_geometry(geometry, Quat.rotate(Vec3.sub(centre, p), Quat.conjugate(q)), r)
		if found.t <= r {
			Hit({ t: found.t, point: Vec3.add(p, Quat.rotate(found.point, q)), normal: Quat.rotate(found.normal, q) })
		} else {
			Miss
		}
	}
}

V : Vec3.Vec3

Q : Quat.Quat

RayHit : { t : F32, normal : V, hit : Bool }

NearHit : { t : F32, point : V, normal : V }

## The ray o + t l against geometry, in its space.
ray_geometry : Mesh.Geometry, V, V, F32 -> RayHit
ray_geometry = |geometry, o, l, len| {
	var $best = { t: len, normal: Vec3.zero, hit: False }
	match geometry {
		Nothing => {}
		Few(few) =>
			for x in few.tris {
				$best = ray_tri($best, x.tri, o, l)
			}
		Tree(d) => {
			# The mid phase: leaves in index order whose box, grown by the margin, the ray meets
			# before the best hit. A triangle that the ray meets before that is in such a leaf.
			var $i = 1.U64
			while $i != 0 {
				hit = ray_box(Mesh.node(d, $i), d.margin, o, l, $best.t)
				if hit and $i >= d.leaves {
					first = 4 * ($i - d.leaves)
					var $t = first
					while $t < first + 4 {
						match d.tris.get($t) {
							Ok(tri) => {
								$best = ray_tri($best, tri, o, l)
							}
							Err(_) => {}
						}
						$t = $t + 1
					}
				}
				$i = Mesh.next(d, $i, hit)
			}
		}
		Grid(g) => {
			# The part of the ray in the bounds of the grid, then the rows of squares along it, and
			# in each row the squares under the part of the ray in that row. Each part is grown by a
			# margin above the rounding of a square, so no ray passes between two squares.
			m = 0.001 * g.step
			(t0, t1) = box_part({ lo: g.lo, hi: g.hi }, m, o, l, len)
			if t0 <= t1 {
				at = |t| Vec3.add(o, Vec3.scale(l, t))
				grow = |a, b| ({ x: a.x.min(b.x) - m, y: 0.0, z: a.z.min(b.z) - m }, { x: a.x.max(b.x) + m, y: 0.0, z: a.z.max(b.z) + m })
				(lo, hi) = grow(at(t0), at(t1))
				match Mesh.squares(g, lo, hi) {
					Outside => {}
					Squares(all) => {
						var $n = 0.U64
						while $n <= all.k1 - all.k0 {
							# Along the ray, so that a hit ends the walk early.
							k = if (l.z >= 0.0) all.k0 + $n else all.k1 - $n
							(r0, r1) = on_slab(k.to_f32() * g.step - m, (k + 1).to_f32() * g.step + m, o.z, l.z, t0, t1.min($best.t))
							if r0 <= r1 {
								(row_lo, row_hi) = grow(at(r0), at(r1))
								match Mesh.squares(g, row_lo, row_hi) {
									Outside => {}
									Squares(row) => {
										(y0, y1) = (o.y + l.y * r0, o.y + l.y * r1)
										var $i = row.i0
										while $i <= row.i1 {
											(low, high) = Mesh.span(g, $i, k)
											if y0.min(y1) - m <= high and y0.max(y1) + m >= low {
												(a, b) = Mesh.square(g, $i, k)
												$best = ray_tri(ray_tri($best, a.tri, o, l), b.tri, o, l)
											}
											$i = $i + 1
										}
									}
								}
							}
							$n = $n + 1
						}
					}
				}
			}
		}
	}
	$best
}

## Moller-Trumbore.
ray_tri : RayHit, Mesh.Tri, V, V -> RayHit
ray_tri = |best, tri, o, l| {
	e1 = Vec3.sub(tri.b, tri.a)
	e2 = Vec3.sub(tri.c, tri.a)
	h = Vec3.cross(l, e2)
	det = Vec3.dot(e1, h)
	if det.abs() <= 0.0000001 {
		return best
	}
	f = 1.0 / det
	s = Vec3.sub(o, tri.a)
	u = f * Vec3.dot(s, h)
	qv = Vec3.cross(s, e1)
	v = f * Vec3.dot(l, qv)
	t = f * Vec3.dot(e2, qv)
	if u >= 0.0 and v >= 0.0 and u + v <= 1.0 and t >= 0.0 and t <= best.t {
		{ t, normal: if (Vec3.dot(tri.n, l) > 0.0) Vec3.neg(tri.n) else tri.n, hit: True }
	} else {
		best
	}
}

## The point of geometry nearest to c, in its space. `t` is above r when it is farther than r.
near_geometry : Mesh.Geometry, V, F32 -> NearHit
near_geometry = |geometry, c, r| {
	var $best = { t: F32.infinity, point: Vec3.zero, normal: Vec3.zero }
	match geometry {
		Nothing => {}
		Few(few) =>
			for x in few.tris {
				$best = near_tri($best, x.tri, c)
			}
		Tree(d) => {
			# The mid phase: leaves in index order whose box is not farther than the best point and
			# r (with the margin). A farther triangle is not the answer: it is not nearer than the
			# best point, and when it is nearest the answer is Miss.
			var $i = 1.U64
			while $i != 0 {
				hit = box_distance(Mesh.node(d, $i), c) <= $best.t.min(r) + d.margin
				if hit and $i >= d.leaves {
					first = 4 * ($i - d.leaves)
					var $t = first
					while $t < first + 4 {
						match d.tris.get($t) {
							Ok(tri) => {
								$best = near_tri($best, tri, c)
							}
							Err(_) => {}
						}
						$t = $t + 1
					}
				}
				$i = Mesh.next(d, $i, hit)
			}
		}
		Grid(g) =>
			match Mesh.squares(g, { x: c.x - r, y: 0.0, z: c.z - r }, { x: c.x + r, y: 0.0, z: c.z + r }) {
				Outside => {}
				Squares(all) => {
					var $k = all.k0
					while $k <= all.k1 {
						var $i = all.i0
						while $i <= all.i1 {
							(low, high) = Mesh.span(g, $i, $k)
							if c.y - r <= high and c.y + r >= low {
								(a, b) = Mesh.square(g, $i, $k)
								$best = near_tri(near_tri($best, a.tri, c), b.tri, c)
							}
							$i = $i + 1
						}
						$k = $k + 1
					}
				}
			}
	}
	$best
}

near_tri : NearHit, Mesh.Tri, V -> NearHit
near_tri = |best, tri, c| {
	q = Collide.on_triangle(c, tri.a, tri.b, tri.c)
	dist = Vec3.length(Vec3.sub(c, q))
	if dist < best.t {
		{ t: dist, point: q, normal: if (dist > 0.0) Vec3.scale(Vec3.sub(c, q), 1.0 / dist) else tri.n }
	} else {
		best
	}
}

## The ray o + t l, t from 0 to `most`, meets the box grown by m. An empty box: False.
ray_box : Mesh.Aabb, F32, V, V, F32 -> Bool
ray_box = |b, m, o, l, most| {
	(t0, t1) = box_part(b, m, o, l, most)
	b.lo.x <= b.hi.x and t0 <= t1
}

## The part of the ray (its first and last t) in the box grown by m. The first is above the last
## when the ray misses the box.
box_part : Mesh.Aabb, F32, V, V, F32 -> (F32, F32)
box_part = |b, m, o, l, most| {
	(a0, a1) = on_slab(b.lo.x - m, b.hi.x + m, o.x, l.x, 0.0, most)
	(b0, b1) = on_slab(b.lo.y - m, b.hi.y + m, o.y, l.y, a0, a1)
	on_slab(b.lo.z - m, b.hi.z + m, o.z, l.z, b0, b1)
}

# The part of [t0, t1] in which o + t l is between lo and hi on one axis.
on_slab : F32, F32, F32, F32, F32, F32 -> (F32, F32)
on_slab = |lo, hi, o, l, t0, t1|
	if l.abs() < 0.000000001 {
		if o >= lo and o <= hi (t0, t1) else (1.0, 0.0)
	} else {
		u = (lo - o) / l
		w = (hi - o) / l
		(t0.max(u.min(w)), t1.min(u.max(w)))
	}

## The distance from c to the box (0 inside). An empty box: infinity.
box_distance : Mesh.Aabb, V -> F32
box_distance = |b, c| {
	if b.lo.x > b.hi.x {
		return F32.infinity
	}
	dx = (b.lo.x - c.x).max(c.x - b.hi.x).max(0.0)
	dy = (b.lo.y - c.y).max(c.y - b.hi.y).max(0.0)
	dz = (b.lo.z - c.z).max(c.z - b.hi.z).max(0.0)
	Math.sqrt(dx * dx + dy * dy + dz * dz)
}

# Tests.

# The mid phase of a mesh gives the same answers as a walk over all triangles.

hill_mesh : Mesh.Table
hill_mesh = {
	n = 12.U64
	var $points = []
	var $z = 0.U64
	while $z <= n {
		var $x = 0.U64
		while $x <= n {
			h = 0.3 * ((($x * 7 + $z * 13) % 5).to_f32() - 2.0)
			$points = $points.append({ x: $x.to_f32() - 6.0, y: h, z: $z.to_f32() - 6.0 })
			$x = $x + 1
		}
		$z = $z + 1
	}
	var $tris = []
	$z = 0
	while $z < n {
		var $x = 0.U64
		while $x < n {
			a = ($z * (n + 1) + $x).to_u32_wrap()
			c = a + (n + 1).to_u32_wrap()
			$tris = $tris.concat([a, c, a + 1, a + 1, c, c + 1])
			$x = $x + 1
		}
		$z = $z + 1
	}
	Mesh.table([{ id: 5, points: $points, triangles: $tris }])
}

ray_all : Mesh.Table, U32, V, Q, V, V, F32 -> Cast.Hit
ray_all = |meshes, id, pm, qm, origin, dir, len|
	match Mesh.find(meshes, id) {
		Err(_) => Miss
		Ok(d) => {
			back = Quat.conjugate(qm)
			o = Quat.rotate(Vec3.sub(origin, pm), back)
			l = Quat.rotate(dir, back)
			var $best = len
			var $normal = Vec3.zero
			var $found = False
			for tri in d.tris {
				e1 = Vec3.sub(tri.b, tri.a)
				e2 = Vec3.sub(tri.c, tri.a)
				h = Vec3.cross(l, e2)
				det = Vec3.dot(e1, h)
				if det.abs() > 0.0000001 {
					f = 1.0 / det
					s = Vec3.sub(o, tri.a)
					u = f * Vec3.dot(s, h)
					qv = Vec3.cross(s, e1)
					v = f * Vec3.dot(l, qv)
					t = f * Vec3.dot(e2, qv)
					if u >= 0.0 and v >= 0.0 and u + v <= 1.0 and t >= 0.0 and t <= $best {
						$best = t
						$normal = if (Vec3.dot(tri.n, l) > 0.0) Vec3.neg(tri.n) else tri.n
						$found = True
					}
				}
			}
			if $found {
				Hit({ t: $best, point: Vec3.add(origin, Vec3.scale(dir, $best)), normal: Quat.rotate($normal, qm) })
			} else {
				Miss
			}
		}
	}

overlap_all : Mesh.Table, U32, V, Q, V, F32 -> Cast.Hit
overlap_all = |meshes, id, pm, qm, centre, r|
	match Mesh.find(meshes, id) {
		Err(_) => Miss
		Ok(d) => {
			c = Quat.rotate(Vec3.sub(centre, pm), Quat.conjugate(qm))
			var $best = F32.infinity
			var $point = Vec3.zero
			var $normal = Vec3.zero
			for tri in d.tris {
				q = Collide.on_triangle(c, tri.a, tri.b, tri.c)
				dist = Vec3.length(Vec3.sub(c, q))
				if dist < $best {
					$best = dist
					$point = q
					$normal = if (dist > 0.0) Vec3.scale(Vec3.sub(c, q), 1.0 / dist) else tri.n
				}
			}
			if $best <= r {
				Hit({ t: $best, point: Vec3.add(pm, Quat.rotate($point, qm)), normal: Quat.rotate($normal, qm) })
			} else {
				Miss
			}
		}
	}

# Points over and in the hills, from a small hash.
probe : U64 -> V
probe = |k| {
	f = |m, d| ((k * m + d) % 1000).to_f32() / 1000.0
	{ x: 16.0 * f(7919, 13) - 8.0, y: 4.0 * f(104729, 7) - 1.5, z: 16.0 * f(15485863, 3) - 8.0 }
}

expect {
	pm = { x: 1.0, y: -0.5, z: 2.0 }
	qm = Quat.from_axis_angle({ x: 0.0, y: 1.0, z: 0.0 }, 0.4)
	var $same = True
	var $hits = 0.U64
	var $k = 0.U64
	while $k < 300 {
		o = probe($k)
		toward = probe($k + 1000)
		dir0 = Vec3.sub(toward, o)
		dir = if ($k % 3 == 0) { x: 0.0, y: -1.0, z: 0.0 } else dir0
		len = if ($k % 2 == 0) 3.0 else 20.0
		a = Query.ray(hill_mesh, Mesh(5), pm, qm, o, dir, len)
		b = ray_all(hill_mesh, 5, pm, qm, o, dir, len)
		if a != b {
			$same = False
		}
		if a != Miss {
			$hits = $hits + 1
		}
		$k = $k + 1
	}
	$same and $hits > 30
}

expect {
	pm = { x: -1.0, y: 0.5, z: 0.5 }
	qm = Quat.from_axis_angle({ x: 1.0, y: 0.0, z: 0.0 }, 0.2)
	var $same = True
	var $hits = 0.U64
	var $k = 0.U64
	while $k < 300 {
		c = probe($k)
		r = if ($k % 2 == 0) 0.5 else 3.0
		a = Query.overlap(hill_mesh, Mesh(5), pm, qm, c, r)
		b = overlap_all(hill_mesh, 5, pm, qm, c, r)
		if a != b {
			$same = False
		}
		if a != Miss {
			$hits = $hits + 1
		}
		$k = $k + 1
	}
	$same and $hits > 50
}

# A grid gives the rays, overlaps and nearest points of a mesh with the same triangles.

grid_of : U64, F32, (U64, U64 -> F32) -> (Mesh.Table, Phys.Shape, Phys.Shape)
grid_of = |side, step, height| {
	all = List.repeat(0, side * side).map_with_index(|_, n| n)
	at = |n| height(n % side, n // side)
	data = all.fold([], |b, n| Wire.put_f32(b, at(n)))
	points = all.map(|n| { x: (n % side).to_f32() * step, y: at(n), z: (n // side).to_f32() * step })
	squares = side - 1
	triangles = List.repeat(0, squares * squares).map_with_index(|_, c| (c // squares * side + c % squares).to_u32_wrap()).fold(
		[],
		|list, a| {
			s = side.to_u32_wrap()
			list.concat([a, a + s, a + 1, a + s + 1, a + 1, a + s])
		},
	)
	handle = Phys.Geometry.make(0, 0)
	table = Mesh.load(Mesh.sized(Mesh.table([{ id: 1, points, triangles }]), 1), handle, Heights({ side: side.to_u32_wrap(), step }), data, 0, data.len())
	(table, Loaded(handle), Mesh(1))
}

same_hit : Cast.Hit, Cast.Hit -> Bool
same_hit = |a, b|
	match (a, b) {
		(Miss, Miss) => True
		(Hit(x), Hit(y)) => (x.t - y.t).abs() < 0.0001 and Vec3.length(Vec3.sub(x.point, y.point)) < 0.0001
		_ => False
	}

expect {
	(table, grid, mesh) = grid_of(13, 1.25, |i, k| 0.3 * ((i * 7 + k * 13) % 5).to_f32())
	p = { x: -7.0, y: -0.6, z: -7.5 }
	q = Quat.from_axis_angle({ x: 0.6, y: 0.8, z: 0.0 }, 0.2)
	var $same = True
	var $hits = 0.U64
	var $k = 0.U64
	while $k < 400 {
		o = probe($k)
		dir = Vec3.normalize(if ($k % 5 == 0) { x: 0.0, y: -1.0, z: 0.0 } else if ($k % 5 == 1) { x: 0.0, y: 0.0, z: -1.0 } else Vec3.sub(probe($k + 1000), o))
		len = if ($k % 2 == 0) 3.0 else 30.0
		a = Query.ray(table, grid, p, q, o, dir, len)
		r = if ($k % 3 == 0) 0.3 else 2.0
		$same = $same and same_hit(a, Query.ray(table, mesh, p, q, o, dir, len)) and same_hit(Query.overlap(table, grid, p, q, o, r), Query.overlap(table, mesh, p, q, o, r))
		$hits = $hits + (if (a == Miss) 0 else 1)
		$k = $k + 1
	}
	$same and $hits > 60
}

# A ray straight down on a sample or on the edge between two squares passes no gap.
expect {
	(table, grid, _) = grid_of(9, 0.7, |i, k| 0.1 * ((i + 2 * k) % 3).to_f32())
	List.repeat(0, 17 * 17).map_with_index(|_, n| { x: 0.35 * (n % 17).to_f32(), y: 5.0, z: 0.35 * (n // 17).to_f32() }).all(|o| Query.ray(table, grid, Vec3.zero, Quat.identity, o, { x: 0.0, y: -1.0, z: 0.0 }, 9.0) != Miss)
}
