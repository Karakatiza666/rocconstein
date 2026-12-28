## The static geometry of a world, in the local space of its body: the triangle meshes of
## `Mesh(id)` shapes, and the meshes and height grids of `Loaded` shapes. A world gets the
## meshes with an id when it is made (`CpuWorld.new`). A Worker service gets them as bytes
## (`encode`, `decode`) in its start message. The `Load` and `Unload` records of a batch change
## the other ones.
import Keys
import math.Vec3
import phys.Phys
import phys.Wire

Mesh :: [].{

	## `triangles`: three indices into `points` for each triangle.
	Source : { id : U32, points : List(Vec3.Vec3), triangles : List(U32) }

	## A triangle with its unit normal (right hand, a to b to c) and its bounds.
	Tri : { a : Vec3.Vec3, b : Vec3.Vec3, c : Vec3.Vec3, n : Vec3.Vec3, lo : Vec3.Vec3, hi : Vec3.Vec3 }

	## The triangles of one mesh and the bounds of all of them. `nodes`: the mid phase, a
	## binary tree in heap order (node 1 is the root, the children of node i are 2i and 2i+1)
	## over leaves of 4 triangles in index order. Node i at `leaves` or above is the leaf of
	## triangles 4(i - leaves) to 4(i - leaves) + 3. A leaf with no triangle has an empty box
	## (lo above hi). `margin`: a distance above the rounding of a test in mesh space.
	Data : { id : U32, tris : List(Mesh.Tri), lo : Vec3.Vec3, hi : Vec3.Vec3, nodes : List(Mesh.Aabb), leaves : U64, margin : F32 }

	Aabb : { lo : Vec3.Vec3, hi : Vec3.Vec3 }

	## A square grid of heights (`Phys.Collider`). Triangle 2c is the one at sample (i, k) of
	## square c = k (side - 1) + i, and triangle 2c + 1 the one at (i + 1, k + 1).
	Grid : { side : U64, step : F32, heights : List(F32), lo : Vec3.Vec3, hi : Vec3.Vec3 }

	## A triangle with its index in its geometry.
	Numbered : { index : U32, tri : Mesh.Tri }

	## `Few`: the triangles of a geometry near one body, in index order, in a part of a step.
	## `solid`: they are from a grid.
	Geometry : [Nothing, Tree(Mesh.Data), Grid(Mesh.Grid), Few({ tris : List(Mesh.Numbered), solid : Bool })]

	## A slot of `Sim.load`. `gone_at`: the step that unloaded it, or `present`. A world keeps
	## unloaded geometry for its history, because a correction can go back to a step that used it.
	Loaded : { gen : U32, gone_at : U64, geometry : Mesh.Geometry }

	present : U64
	present = 0xFFFFFFFFFFFFFFFF

	no_loaded : Mesh.Loaded
	no_loaded = { gen: 0, gone_at: 0, geometry: Nothing }

	## `made`: by id. `loaded`: by slot. `leaving`: how many slots hold unloaded geometry.
	## `past`: `get` gives unloaded geometry too, for a query against the pose history.
	Table : { made : List(Mesh.Data), loaded : List(Mesh.Loaded), leaving : U32, past : Bool }

	## The table of the sources, with no slot for `Sim.load`. A triangle with an index out of
	## range is left out.
	table : List(Mesh.Source) -> Mesh.Table
	table = |sources| {
		var $made = List.with_capacity(sources.len())
		for s in sources {
			$made = put_by_id($made, Mesh.data(s))
		}
		{ made: $made, loaded: [], leaving: 0, past: False }
	}

	## The geometry of a shape. `Nothing` for a shape with none, and for a stale handle.
	get : Mesh.Table, Phys.Shape -> Mesh.Geometry
	get = |t, shape|
		match shape {
			Mesh(id) =>
				match Mesh.find(t, id) {
					Ok(d) => Tree(d)
					Err(_) => Nothing
				}
			Loaded(g) => {
				l = t.loaded.get(g.slot().to_u64()) ?? Mesh.no_loaded
				if (l.gen == g.gen() and (t.past or l.gone_at == Mesh.present)) l.geometry else Nothing
			}
			_ => Nothing
		}

	## The table with `n` slots for `Sim.load`.
	sized : Mesh.Table, U64 -> Mesh.Table
	sized = |t, n| {
		{ made, loaded, leaving, past } = t
		if loaded.len() == n {
			{ made, loaded, leaving, past }
		} else {
			{ made, loaded: List.repeat(Mesh.no_loaded, n), leaving: 0, past }
		}
	}

	## Geometry in a slot, from the `len` bytes at `at` of a batch. A slot out of range is ignored.
	load : Mesh.Table, Phys.Geometry, Wire.Collider, List(U8), U64, U64 -> Mesh.Table
	load = |t, handle, what, batch, at, len| {
		geometry =
			match what {
				Triangles => Tree(Mesh.data(source_at(batch, at)))
				Heights(h) => Grid(grid_at(h.side.to_u64(), h.step, batch, at, len))
			}
		Mesh.put(t, handle, { gen: handle.gen(), gone_at: Mesh.present, geometry })
	}

	## The geometry of a handle is gone from this step on. Its data stays until `drop_before`.
	unload : Mesh.Table, Phys.Geometry, U64 -> Mesh.Table
	unload = |t, handle, step| {
		l = t.loaded.get(handle.slot().to_u64()) ?? Mesh.no_loaded
		if (l.gen == handle.gen() and l.gone_at == Mesh.present) Mesh.put(t, handle, { ..l, gone_at: step }) else t
	}

	put : Mesh.Table, Phys.Geometry, Mesh.Loaded -> Mesh.Table
	put = |t, handle, l| {
		{ made, loaded, leaving, past } = t
		i = handle.slot().to_u64()
		if i >= loaded.len() {
			{ made, loaded, leaving, past }
		} else {
			was = if (is_leaving(loaded.get(i) ?? Mesh.no_loaded)) 1 else 0
			now = if (is_leaving(l)) 1 else 0
			{ made, loaded: Keys.put(loaded, i, l), leaving: leaving + now - was, past }
		}
	}

	## Frees the geometry that was unloaded before `step`.
	drop_before : Mesh.Table, U64 -> Mesh.Table
	drop_before = |t, step| {
		if t.leaving == 0 {
			return t
		}
		{ made, loaded: loaded0, leaving, past } = t
		var $loaded = loaded0
		var $leaving = leaving
		var $i = 0.U64
		while $i < $loaded.len() {
			l = $loaded.get($i) ?? Mesh.no_loaded
			if is_leaving(l) and l.gone_at < step {
				$loaded = Keys.put($loaded, $i, { ..l, geometry: Nothing })
				$leaving = $leaving - 1
			}
			$i = $i + 1
		}
		{ made, loaded: $loaded, leaving: $leaving, past }
	}

	## The handles of the loaded geometry, in slot order.
	names : Mesh.Table -> List(Phys.Geometry)
	names = |t| {
		var $out = []
		var $i = 0.U32
		for l in t.loaded {
			if l.gone_at == Mesh.present {
				$out = $out.append(Phys.Geometry.make($i, l.gen))
			}
			$i = $i + 1
		}
		$out
	}

	## The table of a step in the past, at which exactly this geometry was loaded. `Err`: some of
	## it is not here. Geometry that is loaded later stays as unloaded at `step`, so `revive`
	## can bring it back.
	restore : Mesh.Table, List(Phys.Geometry), U64 -> Try(Mesh.Table, [Missing])
	restore = |t, handles, step| {
		all = { ..t, past: True }
		if !handles.all(|g| Mesh.get(all, Loaded(g)) != Nothing) {
			return Err(Missing)
		}
		var $t = t
		for g in Mesh.names(t) {
			if !handles.contains(g) {
				$t = Mesh.unload($t, g, step)
			}
		}
		for g in handles {
			$t = Mesh.revive($t, g) ?? $t
		}
		Ok($t)
	}

	## Unloaded geometry whose data is still here, loaded again.
	revive : Mesh.Table, Phys.Geometry -> Try(Mesh.Table, [Missing])
	revive = |t, handle| {
		l = t.loaded.get(handle.slot().to_u64()) ?? Mesh.no_loaded
		if (l.gen != handle.gen() or l.geometry == Nothing) Err(Missing) else Ok(Mesh.put(t, handle, { ..l, gone_at: Mesh.present }))
	}

	## `f` over the triangles whose bounds meet the box, in index order. The box is in the space
	## of the geometry.
	fold_near : Mesh.Geometry, Vec3.Vec3, Vec3.Vec3, a, (a, Mesh.Numbered -> a) -> a
	fold_near = |geometry, lo, hi, init, f| {
		var $acc = init
		match geometry {
			Nothing => {}
			Few(few) =>
				for x in few.tris {
					if meets(x.tri.lo, x.tri.hi, lo, hi) {
						$acc = f($acc, x)
					}
				}
			Tree(d) => {
				var $i = 1.U64
				while $i != 0 {
					b = Mesh.node(d, $i)
					hit = meets(b.lo, b.hi, lo, hi)
					if hit and $i >= d.leaves {
						first = 4 * ($i - d.leaves)
						var $t = first
						while $t < first + 4 {
							match d.tris.get($t) {
								Ok(one) =>
									if meets(one.lo, one.hi, lo, hi) {
										$acc = f($acc, { index: $t.to_u32_wrap(), tri: one })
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
				match Mesh.squares(g, lo, hi) {
					Outside => {}
					Squares(all) => {
						var $k = all.k0
						while $k <= all.k1 {
							var $i = all.i0
							while $i <= all.i1 {
								(low_y, high_y) = Mesh.span(g, $i, $k)
								if low_y <= hi.y and high_y >= lo.y {
									(x, y) = Mesh.square(g, $i, $k)
									if meets(x.tri.lo, x.tri.hi, lo, hi) {
										$acc = f($acc, x)
									}
									if meets(y.tri.lo, y.tri.hi, lo, hi) {
										$acc = f($acc, y)
									}
								}
								$i = $i + 1
							}
							$k = $k + 1
						}
					}
				}
		}
		$acc
	}

	## True when the ground under the surface of the geometry is solid (a grid).
	is_solid : Mesh.Geometry -> Bool
	is_solid = |geometry|
		match geometry {
			Grid(_) => True
			Few(few) => few.solid
			_ => False
		}

	## The bounds of geometry that has a triangle.
	bounds : Mesh.Geometry -> Try((Vec3.Vec3, Vec3.Vec3), [NoTriangle])
	bounds = |geometry|
		match geometry {
			Tree(d) => if (d.tris.is_empty()) Err(NoTriangle) else Ok((d.lo, d.hi))
			Grid(g) => Ok((g.lo, g.hi))
			_ => Err(NoTriangle)
		}

	## The squares of a grid under the x and z of a box (last ones included).
	squares : Mesh.Grid, Vec3.Vec3, Vec3.Vec3 -> [Outside, Squares({ i0 : U64, i1 : U64, k0 : U64, k1 : U64 })]
	squares = |g, lo, hi| {
		last = g.side.to_i32_wrap() - 2
		index = |x| (x / g.step).max(-1.0).min(g.side.to_f32()).floor_to_i32_try() ?? -1
		(i0, i1, k0, k1) = (index(lo.x).max(0), index(hi.x).min(last), index(lo.z).max(0), index(hi.z).min(last))
		if i0 > i1 or k0 > k1 {
			Outside
		} else {
			Squares({ i0: i0.to_u64_wrap(), i1: i1.to_u64_wrap(), k0: k0.to_u64_wrap(), k1: k1.to_u64_wrap() })
		}
	}

	## The two triangles of square (i, k) of a grid.
	square : Mesh.Grid, U64, U64 -> (Mesh.Numbered, Mesh.Numbered)
	square = |g, i, k| {
		corner = |x, z| { x: x.to_f32() * g.step, y: g.heights.get(z * g.side + x) ?? 0.0, z: z.to_f32() * g.step }
		(b, c) = (corner(i + 1, k), corner(i, k + 1))
		first = 2 * (k * (g.side - 1) + i).to_u32_wrap()
		({ index: first, tri: Mesh.tri(corner(i, k), c, b) }, { index: first + 1, tri: Mesh.tri(corner(i + 1, k + 1), b, c) })
	}

	## The lowest and highest corner of square (i, k) of a grid.
	span : Mesh.Grid, U64, U64 -> (F32, F32)
	span = |g, i, k| {
		at = |n| g.heights.get(n) ?? 0.0
		n = k * g.side + i
		(a, b, c, d) = (at(n), at(n + 1), at(n + g.side), at(n + g.side + 1))
		(a.min(b).min(c).min(d), a.max(b).max(c).max(d))
	}

	tri : Vec3.Vec3, Vec3.Vec3, Vec3.Vec3 -> Mesh.Tri
	tri = |a, b, c| { a, b, c, n: Vec3.normalize(Vec3.cross(Vec3.sub(b, a), Vec3.sub(c, a))), lo: low(low(a, b), c), hi: high(high(a, b), c) }

	data : Mesh.Source -> Mesh.Data
	data = |s| {
		count = s.triangles.len() // 3
		var $tris = List.with_capacity(count)
		var $lo = { x: F32.infinity, y: F32.infinity, z: F32.infinity }
		var $hi = { x: -F32.infinity, y: -F32.infinity, z: -F32.infinity }
		var $i = 0.U64
		while $i < count {
			base = 3 * $i
			ix = |k| (s.triangles.get(base + k) ?? 0xFFFFFFFF).to_u64()
			match (s.points.get(ix(0)), s.points.get(ix(1)), s.points.get(ix(2))) {
				(Ok(a), Ok(b), Ok(c)) => {
					one = Mesh.tri(a, b, c)
					$tris = $tris.append(one)
					$lo = low($lo, one.lo)
					$hi = high($hi, one.hi)
				}
				_ => {}
			}
			$i = $i + 1
		}
		(nodes, leaves) = tree($tris)
		big = $lo.x.abs().max($lo.y.abs()).max($lo.z.abs()).max($hi.x.abs()).max($hi.y.abs()).max($hi.z.abs())
		margin = if (big < F32.infinity) 0.01 + 0.0001 * big else 0.01
		{ id: s.id, tris: $tris, lo: $lo, hi: $hi, nodes, leaves, margin }
	}

	## The next node of a walk in index order. `enter`: the box of node i meets the query, so
	## the walk goes into its children. 0: the walk is at its end.
	##
	##     var $i = 1
	##     while $i != 0 {
	##         box = d.nodes.get($i) ?? empty
	##         hit = meets(box)
	##         if hit and $i >= d.leaves { test the triangles of leaf $i - d.leaves }
	##         $i = Mesh.next(d, $i, hit)
	##     }
	next : Mesh.Data, U64, Bool -> U64
	next = |d, i, enter| {
		if enter and i < d.leaves {
			return 2 * i
		}
		var $i = i
		while $i.bitwise_and(1) == 1 {
			$i = $i.shr_zf_wrap(1)
		}
		if $i == 0 0 else $i + 1
	}

	## The box of node i (an empty box out of range).
	node : Mesh.Data, U64 -> Mesh.Aabb
	node = |d, i| d.nodes.get(i) ?? empty

	## The mesh with this id (a binary search).
	find : Mesh.Table, U32 -> Try(Mesh.Data, [Missing])
	find = |t, id| {
		d = t.made.get(place_of(t.made, id)).map_err(|_| Missing)?
		if (d.id == id) Ok(d) else Err(Missing)
	}

	## Words: mesh count; per mesh: id, point count, triangle index count, the points (3 F32
	## each), the indices.
	encode : List(Mesh.Source) -> List(U8)
	encode = |sources| {
		var $b = Wire.put([], sources.len().to_u32_wrap())
		for s in sources {
			$b = Wire.put(Wire.put(Wire.put($b, s.id), s.points.len().to_u32_wrap()), s.triangles.len().to_u32_wrap())
			for p in s.points {
				$b = Wire.put_f32(Wire.put_f32(Wire.put_f32($b, p.x), p.y), p.z)
			}
			for i in s.triangles {
				$b = Wire.put($b, i)
			}
		}
		$b
	}

	decode : List(U8) -> Try(List(Mesh.Source), [BadMesh])
	decode = |b| {
		if b.len() < 4 {
			return Err(BadMesh)
		}
		count = Wire.word_at(b, 0).to_u64()
		var $out = []
		var $at = 4.U64
		var $i = 0.U64
		while $i < count {
			if $at + 12 > b.len() {
				return Err(BadMesh)
			}
			id = Wire.word_at(b, $at)
			points = Wire.word_at(b, $at + 4).to_u64()
			indices = Wire.word_at(b, $at + 8).to_u64()
			body = $at + 12
			if body + points * 12 + indices * 4 > b.len() {
				return Err(BadMesh)
			}
			$out = $out.append({ ..source_at(b, $at + 4), id })
			$at = body + points * 12 + indices * 4
			$i = $i + 1
		}
		Ok($out)
	}
}

# The points and indices of the bytes of `Wire.put_triangles` at `at`.
source_at : List(U8), U64 -> Mesh.Source
source_at = |b, at| {
	points = Wire.word_at(b, at).to_u64()
	indices = Wire.word_at(b, at + 4).to_u64()
	var $points = List.with_capacity(points)
	var $k = 0.U64
	while $k < points {
		p = at + 8 + $k * 12
		$points = $points.append({ x: Wire.f32_at(b, p), y: Wire.f32_at(b, p + 4), z: Wire.f32_at(b, p + 8) })
		$k = $k + 1
	}
	var $triangles = List.with_capacity(indices)
	$k = 0
	while $k < indices {
		$triangles = $triangles.append(Wire.word_at(b, at + 8 + points * 12 + $k * 4))
		$k = $k + 1
	}
	{ id: 0, points: $points, triangles: $triangles }
}

grid_at : U64, F32, List(U8), U64, U64 -> Mesh.Grid
grid_at = |side, step, b, at, len| {
	var $heights = List.with_capacity(len // 4)
	var $lo = F32.infinity
	var $hi = -F32.infinity
	var $k = 0.U64
	while $k < len // 4 {
		y = Wire.f32_at(b, at + 4 * $k)
		$heights = $heights.append(y)
		$lo = $lo.min(y)
		$hi = $hi.max(y)
		$k = $k + 1
	}
	wide = (side - 1).to_f32() * step
	{ side, step, heights: $heights, lo: { x: 0.0, y: $lo, z: 0.0 }, hi: { x: wide, y: $hi, z: wide } }
}

is_leaving : Mesh.Loaded -> Bool
is_leaving = |l| l.gone_at != Mesh.present and l.geometry != Nothing

# The first place in `made` whose id is not below `id`.
place_of : List(Mesh.Data), U32 -> U64
place_of = |made, id| {
	var $lo = 0.U64
	var $hi = made.len()
	while $lo < $hi {
		mid = ($lo + $hi) // 2
		below =
			match made.get(mid) {
				Ok(d) => d.id < id
				Err(_) => False
			}
		if below {
			$lo = mid + 1
		} else {
			$hi = mid
		}
	}
	$lo
}

# `made` with one more mesh, by id. Of two meshes with one id, the first one counts.
put_by_id : List(Mesh.Data), Mesh.Data -> List(Mesh.Data)
put_by_id = |made, d| {
	at = place_of(made, d.id)
	match made.get(at) {
		Ok(other) => if (other.id == d.id) made else made.take_first(at).append(d).concat(made.drop_first(at))
		Err(_) => made.append(d)
	}
}

empty : Mesh.Aabb
empty = { lo: { x: F32.infinity, y: F32.infinity, z: F32.infinity }, hi: { x: -F32.infinity, y: -F32.infinity, z: -F32.infinity } }

# The heap of boxes: a leaf for each 4 triangles, the leaf count up to a power of 2, each
# parent the union of its children. Index 0 is not used.
tree : List(Mesh.Tri) -> (List(Mesh.Aabb), U64)
tree = |tris| {
	used = (tris.len() + 3) // 4
	var $leaves = 1.U64
	while $leaves < used {
		$leaves = 2 * $leaves
	}
	var $nodes = List.with_capacity(2 * $leaves)
	var $i = 0.U64
	while $i < 2 * $leaves {
		$nodes = $nodes.append(empty)
		$i = $i + 1
	}
	var $t = 0.U64
	for tri in tris {
		at = $leaves + $t // 4
		b = $nodes.get(at) ?? empty
		$nodes = Keys.put($nodes, at, { lo: low(b.lo, tri.lo), hi: high(b.hi, tri.hi) })
		$t = $t + 1
	}
	$i = $leaves - 1
	while $i >= 1 {
		l = $nodes.get(2 * $i) ?? empty
		r = $nodes.get(2 * $i + 1) ?? empty
		$nodes = Keys.put($nodes, $i, { lo: low(l.lo, r.lo), hi: high(l.hi, r.hi) })
		$i = $i - 1
	}
	($nodes, $leaves)
}

meets : Vec3.Vec3, Vec3.Vec3, Vec3.Vec3, Vec3.Vec3 -> Bool
meets = |lo_a, hi_a, lo_b, hi_b| lo_a.x <= hi_b.x and hi_a.x >= lo_b.x and lo_a.y <= hi_b.y and hi_a.y >= lo_b.y and lo_a.z <= hi_b.z and hi_a.z >= lo_b.z

low : Vec3.Vec3, Vec3.Vec3 -> Vec3.Vec3
low = |a, b| { x: a.x.min(b.x), y: a.y.min(b.y), z: a.z.min(b.z) }

high : Vec3.Vec3, Vec3.Vec3 -> Vec3.Vec3
high = |a, b| { x: a.x.max(b.x), y: a.y.max(b.y), z: a.z.max(b.z) }

# Tests.

floor : Mesh.Source
floor = {
	id: 7,
	points: [{ x: -10.0, y: 0.0, z: -10.0 }, { x: 10.0, y: 0.0, z: -10.0 }, { x: 10.0, y: 0.0, z: 10.0 }, { x: -10.0, y: 0.0, z: 10.0 }],
	triangles: [0, 2, 1, 0, 3, 2],
}

expect Mesh.decode(Mesh.encode([floor, { ..floor, id: 8 }])) == Ok([floor, { ..floor, id: 8 }])
expect Mesh.decode([1, 0, 0, 0]).is_err() and Mesh.decode([]).is_err()
expect {
	b = Mesh.encode([floor])
	Mesh.decode(b.sublist({ start: 0, len: b.len() - 4 })).is_err()
}

# The normal follows the right hand: these triangles face up.
expect {
	d = Mesh.data(floor)
	d.tris.map(|t| t.n) == [{ x: 0.0, y: 1.0, z: 0.0 }, { x: 0.0, y: 1.0, z: 0.0 }] and d.lo == { x: -10.0, y: 0.0, z: -10.0 } and d.hi == { x: 10.0, y: 0.0, z: 10.0 }
}

# A triangle with an index out of range is left out.
expect Mesh.data({ ..floor, triangles: [0, 1, 9, 0, 3, 2] }).tris.len() == 1

expect Mesh.find(Mesh.table([floor]), 7).is_ok() and Mesh.find(Mesh.table([floor]), 8) == Err(Missing)

# A grid of n by n cells, 2 triangles a cell, a little hilly.
hills : U64 -> Mesh.Source
hills = |n| {
	var $points = []
	var $z = 0.U64
	while $z <= n {
		var $x = 0.U64
		while $x <= n {
			h = 0.25 * ((($x * 7 + $z * 13) % 5).to_f32() - 2.0)
			$points = $points.append({ x: $x.to_f32() - n.to_f32() / 2.0, y: h, z: $z.to_f32() - n.to_f32() / 2.0 })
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
			b = a + 1
			c = a + (n + 1).to_u32_wrap()
			e = c + 1
			$tris = $tris.concat([a, c, b, b, c, e])
			$x = $x + 1
		}
		$z = $z + 1
	}
	{ id: 3, points: $points, triangles: $tris }
}

# The leaves of the triangles that a box meets, by the walk.
walked : Mesh.Data, Mesh.Aabb -> List(U64)
walked = |d, q| {
	var $out = []
	var $i = 1.U64
	while $i != 0 {
		b = Mesh.node(d, $i)
		hit = b.lo.x <= q.hi.x and b.hi.x >= q.lo.x and b.lo.y <= q.hi.y and b.hi.y >= q.lo.y and b.lo.z <= q.hi.z and b.hi.z >= q.lo.z
		if hit and $i >= d.leaves {
			$out = $out.append($i - d.leaves)
		}
		$i = Mesh.next(d, $i, hit)
	}
	$out
}

# The leaves that hold a triangle that meets the box, by a walk over all triangles.
brute : Mesh.Data, Mesh.Aabb -> List(U64)
brute = |d, q| {
	var $out = []
	var $t = 0.U64
	for b in d.tris {
		if b.lo.x <= q.hi.x and b.hi.x >= q.lo.x and b.lo.y <= q.hi.y and b.hi.y >= q.lo.y and b.lo.z <= q.hi.z and b.hi.z >= q.lo.z {
			leaf = $t // 4
			if $out.last() != Ok(leaf) {
				$out = $out.append(leaf)
			}
		}
		$t = $t + 1
	}
	$out
}

rising : List(U64) -> Bool
rising = |xs| {
	var $ok = True
	var $i = 1.U64
	while $i < xs.len() {
		if (xs.get($i - 1) ?? 0) >= (xs.get($i) ?? 0) {
			$ok = False
		}
		$i = $i + 1
	}
	$ok
}

# Every leaf with a triangle that meets the box is in the walk, in index order.
expect {
	d = Mesh.data(hills(9))
	boxes = [
		{ lo: { x: -1.0, y: -1.0, z: -1.0 }, hi: { x: 1.0, y: 1.0, z: 1.0 } },
		{ lo: { x: -4.4, y: -0.1, z: 2.2 }, hi: { x: -3.9, y: 0.1, z: 2.3 } },
		{ lo: { x: -9.0, y: -9.0, z: -9.0 }, hi: { x: 9.0, y: 9.0, z: 9.0 } },
		{ lo: { x: 20.0, y: 0.0, z: 0.0 }, hi: { x: 21.0, y: 1.0, z: 1.0 } },
	]
	boxes.all(|q| {
		w = walked(d, q)
		b = brute(d, q)
		b.all(|leaf| w.contains(leaf)) and rising(w)
	})
}

# 162 triangles: 41 leaves, 64 in the heap; the root holds the bounds of the mesh.
expect {
	d = Mesh.data(hills(9))
	root = Mesh.node(d, 1)
	d.tris.len() == 162 and d.leaves == 64 and d.nodes.len() == 128 and root.lo == d.lo and root.hi == d.hi
}

# One triangle: the root is the leaf.
expect {
	d = Mesh.data({ ..floor, triangles: [0, 2, 1] })
	d.leaves == 1 and walked(d, { lo: d.lo, hi: d.hi }) == [0] and Mesh.next(d, 1, True) == 0
}

# No triangle: the walk finds nothing.
expect {
	d = Mesh.data({ ..floor, triangles: [] })
	walked(d, { lo: { x: -1.0, y: -1.0, z: -1.0 }, hi: { x: 1.0, y: 1.0, z: 1.0 } }) == []
}

# An id between two others is missing. The span of a square has all four corners.
expect {
	one = |id| { id, points: [], triangles: [] }
	t = Mesh.table([one(3), one(1)])
	Mesh.find(t, 2).is_err() and Mesh.find(t, 4).is_err() and Mesh.find(t, 3).is_ok() and Mesh.find(t, 1).is_ok()
}

expect {
	at = |heights| {
		data = heights.fold([], |b, h| Wire.put_f32(b, h))
		handle = Phys.Geometry.make(0, 0)
		match Mesh.get(Mesh.load(Mesh.sized(Mesh.table([]), 1), handle, Heights({ side: 2, step: 1.0 }), data, 0, data.len()), Loaded(handle)) {
			Grid(g) => Mesh.span(g, 0, 0)
			_ => (99.0, 99.0)
		}
	}
	at([0.0, 0.0, 0.0, 5.0]) == (0.0, 5.0) and at([5.0, 5.0, 5.0, 1.0]) == (1.0, 5.0) and at([1.0, 2.0, 3.0, 2.0]) == (1.0, 3.0)
}
