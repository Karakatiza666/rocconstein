## Static triangle meshes for `Mesh(id)` shapes. The points are in the local space of the
## body. A world gets its meshes when it is made (`CpuWorld.new`); a Worker service gets them
## as bytes (`encode`, `decode`) in its start message.
import math.Vec3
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

	Table : List(Mesh.Data)

	## The table of the sources. A triangle with an index out of range is left out.
	table : List(Mesh.Source) -> Mesh.Table
	table = |sources| sources.map(|s| Mesh.data(s))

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
					lo = low(low(a, b), c)
					hi = high(high(a, b), c)
					n = Vec3.normalize(Vec3.cross(Vec3.sub(b, a), Vec3.sub(c, a)))
					$tris = $tris.append({ a, b, c, n, lo, hi })
					$lo = low($lo, lo)
					$hi = high($hi, hi)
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

	## The mesh with this id.
	find : Mesh.Table, U32 -> Try(Mesh.Data, [Missing])
	find = |t, id| {
		var $i = 0.U64
		while $i < t.len() {
			match t.get($i) {
				Ok(d) =>
					if d.id == id {
						return Ok(d)
					}
				Err(_) => {}
			}
			$i = $i + 1
		}
		Err(Missing)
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
			var $ps = List.with_capacity(points)
			var $k = 0.U64
			while $k < points {
				at = body + $k * 12
				$ps = $ps.append({ x: Wire.f32_at(b, at), y: Wire.f32_at(b, at + 4), z: Wire.f32_at(b, at + 8) })
				$k = $k + 1
			}
			var $ts = List.with_capacity(indices)
			$k = 0
			while $k < indices {
				$ts = $ts.append(Wire.word_at(b, body + points * 12 + $k * 4))
				$k = $k + 1
			}
			$out = $out.append({ id, points: $ps, triangles: $ts })
			$at = body + points * 12 + indices * 4
			$i = $i + 1
		}
		Ok($out)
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
		$nodes = $nodes.set(at, { lo: low(b.lo, tri.lo), hi: high(b.hi, tri.hi) }) ?? []
		$t = $t + 1
	}
	$i = $leaves - 1
	while $i >= 1 {
		l = $nodes.get(2 * $i) ?? empty
		r = $nodes.get(2 * $i + 1) ?? empty
		$nodes = $nodes.set($i, { lo: low(l.lo, r.lo), hi: high(l.hi, r.hi) }) ?? []
		$i = $i - 1
	}
	($nodes, $leaves)
}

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
