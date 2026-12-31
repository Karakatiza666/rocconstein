import assets.Vertex
import math.Math
import math.Vec3

## The meshes of the built-in models, in the vertex format of asset packs. For the package only.
##
## | Mesh | Size 1 is |
## | --- | --- |
## | 0 box | from -1 to 1 |
## | 1 ball | radius 1 |
## | 2 capsule | along y, radius 1, half balls around y = -1 and y = 1 |
## | 3 plane | from -1 to 1 in x and z, the face up |
## | 4 cylinder | along y, radius 1, from -1 to 1 |
##
## The round meshes have a second, coarser level. Triangles turn counterclockwise, seen from
## outside.
Meshes :: [].{

	Made : { vertices : List(U8), indices : List(U8), levels : List(Meshes.Level) }

	## A range of `indices`. The indices count from the first vertex of all meshes.
	Level : { mesh : U32, first : U32, count : U32 }

	## The levels are in the order of the meshes, the finer level of a mesh first.
	all : {} -> Meshes.Made
	all = |{}| {
		none = { vertices: List.with_capacity(Vertex.bytes * 2000), indices: List.with_capacity(4 * 7000), levels: List.with_capacity(8) }
		none
			|> add(0, |m| cube_faces.fold(m, |l, (c, u, w)| quad(l, c, u, w)))
			|> round(1)
			|> round(2)
			|> add(3, |m| quad(m, Vec3.zero, { x: 0, y: 0, z: 1 }, { x: 1, y: 0, z: 0 }))
			|> round(4)
	}

	## The largest distance between a round mesh of radius 1 and its coarse level.
	coarse_error : F32
	coarse_error = 0.053

	## Append one vertex: the position as a part of `extent`, material 0, the normal (length 1),
	## texture coordinates 0 and the colour white, opaque, all of which takes the colour of the instance.
	vertex : List(U8), F32, Vec3.Vec3, Vec3.Vec3 -> List(U8)
	vertex = |list, extent, at, n| {
		(ex, ey) = fold_normal(n)
		number = |e| ((e + 1) * Vertex.normal_one.to_f32() + 0.5).to_u32_wrap()
		list |> Vertex.put({ x: snorm(at.x / extent), y: snorm(at.y / extent), z: snorm(at.z / extent), nx: number(ex), ny: number(ey), u: 0, v: 0, colour: 0x00FF_FFFF + 16777216 * Vertex.alpha(Opaque), material: 0, team: 255, other: 255 })
	}
}

# The vertices and indices of the meshes so far.
Making : { vertices : List(U8), indices : List(U8), extent : F32 }

add : Meshes.Made, U32, (Making -> Making) -> Meshes.Made
add = |s, mesh, f| {
	first = (s.indices.len() // 4).to_u32_wrap()
	made = f({ vertices: s.vertices, indices: s.indices, extent: if (mesh == 2) 2 else 1 })
	count = (made.indices.len() // 4).to_u32_wrap() - first
	{ vertices: made.vertices, indices: made.indices, levels: s.levels.append({ mesh, first, count }) }
}

round : Meshes.Made, U32 -> Meshes.Made
round = |s, mesh|
	s
		|> add(mesh, |m| lathe(m, profile(mesh, 16), 24))
		|> add(mesh, |m| lathe(m, profile(mesh, 8), 12))

next_vertex : Making -> U32
next_vertex = |m| (m.vertices.len() // Vertex.bytes).to_u32_wrap()

# The faces of the cube: the middle (also the normal) and two axes `u` and `w` with u x w = n.
cube_faces : List((Vec3.Vec3, Vec3.Vec3, Vec3.Vec3))
cube_faces = [
	({ x: 1, y: 0, z: 0 }, { x: 0, y: 1, z: 0 }, { x: 0, y: 0, z: 1 }),
	({ x: -1, y: 0, z: 0 }, { x: 0, y: 0, z: 1 }, { x: 0, y: 1, z: 0 }),
	({ x: 0, y: 1, z: 0 }, { x: 0, y: 0, z: 1 }, { x: 1, y: 0, z: 0 }),
	({ x: 0, y: -1, z: 0 }, { x: 1, y: 0, z: 0 }, { x: 0, y: 0, z: 1 }),
	({ x: 0, y: 0, z: 1 }, { x: 1, y: 0, z: 0 }, { x: 0, y: 1, z: 0 }),
	({ x: 0, y: 0, z: -1 }, { x: 0, y: 1, z: 0 }, { x: 1, y: 0, z: 0 }),
]

quad : Making, Vec3.Vec3, Vec3.Vec3, Vec3.Vec3 -> Making
quad = |m, c, u, w| {
	n = Vec3.cross(u, w)
	at = |s, t| Vec3.add(c, Vec3.add(Vec3.scale(u, s), Vec3.scale(w, t)))
	first = next_vertex(m)
	vertices = [at(-1, -1), at(1, -1), at(1, 1), at(-1, 1)].fold(m.vertices, |l, p| Meshes.vertex(l, m.extent, p, n))
	indices = [0, 1, 2, 0, 2, 3].fold(m.indices, |l, i| word(l, first + i))
	{ ..m, vertices, indices }
}

# A point of the outline of a round mesh: the radius and the height, and the normal in the
# plane of the outline (`nr` outward, `ny` up).
Ring : { r : F32, y : F32, nr : F32, ny : F32 }

# The outline from the top down. `stacks` is the number of steps from pole to pole of a ball.
profile : U32, U32 -> List(Ring)
profile = |mesh, stacks|
	match mesh {
		1 => arcs(0, stacks, stacks, 0)
		2 => arcs(0, stacks // 2, stacks, 1).concat(arcs(stacks // 2, stacks, stacks, -1))
		_ => [
			{ r: 0, y: 1, nr: 0, ny: 1 },
			{ r: 1, y: 1, nr: 0, ny: 1 },
			{ r: 1, y: 1, nr: 1, ny: 0 },
			{ r: 1, y: -1, nr: 1, ny: 0 },
			{ r: 1, y: -1, nr: 0, ny: -1 },
			{ r: 0, y: -1, nr: 0, ny: -1 },
		]
	}

# The rings `i` to `last` of a ball of radius 1 around the height `middle`.
arcs : U32, U32, U32, F32 -> List(Ring)
arcs = |i, last, stacks, middle|
	if i > last {
		[]
	} else {
		angle = 3.14159265 * i.to_f32() / stacks.to_f32()
		s = if (i == 0 or i == stacks) 0 else Math.sin(angle)
		c = Math.cos(angle)
		[{ r: s, y: c + middle, nr: s, ny: c }].concat(arcs(i + 1, last, stacks, middle))
	}

# A ring of `slices + 1` vertices for each point of the outline, the last at the place of the
# first, and the triangles between the rings.
lathe : Making, List(Ring), U32 -> Making
lathe = |m, rings, slices| {
	first = next_vertex(m)
	numbers = List.repeat(0.U32, slices.to_u64() + 1).map_with_index(|_, i| i.to_u32_wrap())
	vertices = rings.fold(
		m.vertices,
		|l, ring| numbers.fold(
			l,
			|l2, j| {
				angle = 6.2831853 * (j % slices).to_f32() / slices.to_f32()
				(s, c) = (Math.sin(angle), Math.cos(angle))
				Meshes.vertex(l2, m.extent, { x: ring.r * s, y: ring.y, z: ring.r * c }, { x: ring.nr * s, y: ring.ny, z: ring.nr * c })
			},
		),
	)
	indices = rings.map_with_index(|ring, i| (ring, i)).fold(
		m.indices,
		|l, (above, i)| match rings.get(i + 1) {
			Err(_) => l
			Ok(below) => numbers.drop_last(1).fold(
				l,
				|l2, j| {
					a = first + i.to_u32_wrap() * (slices + 1) + j
					b = a + slices + 1
					# A ring at a pole is one point, and two rings at one place are a sharp edge.
					if above.r == below.r and above.y == below.y {
						l2
					} else if above.r == 0 {
						l2 |> word(a) |> word(b) |> word(b + 1)
					} else if below.r == 0 {
						l2 |> word(a) |> word(b) |> word(a + 1)
					} else {
						l2 |> word(a) |> word(b) |> word(b + 1) |> word(a) |> word(b + 1) |> word(a + 1)
					}
				},
			)
		},
	)
	{ ..m, vertices, indices }
}

# A unit vector as a point of an octahedron unfolded to a square (Cigolle and others, "A Survey
# of Efficient Representations for Independent Unit Vectors", 2014).
fold_normal : Vec3.Vec3 -> (F32, F32)
fold_normal = |n| {
	k = 1 / (n.x.abs() + n.y.abs() + n.z.abs())
	(x, y) = (n.x * k, n.y * k)
	sign = |v| if (v >= 0) 1.F32 else -1
	if (n.z >= 0) (x, y) else ((1 - y.abs()) * sign(x), (1 - x.abs()) * sign(y))
}

# The bits of a number from -1 to 1 as a signed 16-bit part of 32767.
snorm : F32 -> U32
snorm = |x| {
	size = (x.abs().min(1) * 32767 + 0.5).to_u32_wrap()
	if (x < 0) (0.U32).minus_wrap(size).bitwise_and(0xFFFF) else size
}

half : List(U8), U32 -> List(U8)
half = |l, x| l.append(x.to_u8_wrap()).append(x.shr_zf_wrap(8).to_u8_wrap())

word : List(U8), U32 -> List(U8)
word = |l, x| l |> half(x) |> half(x.shr_zf_wrap(16))

# ---- Tests

# The position of vertex `i` as a part of the extent, and its normal.
corner_of : Meshes.Made, U32 -> (Vec3.Vec3, Vec3.Vec3)
corner_of = |made, i| {
	p = Vertex.read(made.vertices, Vertex.bytes * i.to_u64())
	part = |x| if (x >= 32768) (x.to_f32() - 65536) / 32767 else x.to_f32() / 32767
	one = Vertex.normal_one.to_f32()
	(ex, ey) = (p.nx.to_f32() / one - 1, p.ny.to_f32() / one - 1)
	z = 1 - ex.abs() - ey.abs()
	t = (0 - z).max(0)
	open = |e| if (e >= 0) e - t else e + t
	({ x: part(p.x), y: part(p.y), z: part(p.z) }, Vec3.normalize({ x: open(ex), y: open(ey), z }))
}

index_at : Meshes.Made, U32 -> U32
index_at = |made, i| U32.from_le_bytes(made.indices, 4 * i.to_u64()) ?? 0xFFFF_FFFF

all_below : U32, (U32 -> Bool) -> Bool
all_below = |n, f| if (n == 0) Bool.True else f(n - 1) and all_below(n - 1, f)

# Each triangle names vertices that exist, has an area, and turns to the side of its normals.
expect {
	made = Meshes.all({})
	vertices = (made.vertices.len() // Vertex.bytes).to_u32_wrap()
	all_below(
		(made.indices.len() // 12).to_u32_wrap(),
		|t| {
			(i, j, k) = (index_at(made, 3 * t), index_at(made, 3 * t + 1), index_at(made, 3 * t + 2))
			((a, na), (b, nb), (c, nc)) = (corner_of(made, i), corner_of(made, j), corner_of(made, k))
			turn = Vec3.cross(Vec3.sub(b, a), Vec3.sub(c, a))
			normal = Vec3.add(na, Vec3.add(nb, nc))
			i < vertices and j < vertices and k < vertices and Vec3.dot(turn, normal) > 0.8 * Vec3.length(turn) * Vec3.length(normal) and Vec3.length(turn) > 0
		},
	)
}

# The levels lie behind each other and use all indices. The round meshes have two.
expect {
	made = Meshes.all({})
	end = made.levels.fold(0, |at, l| if (l.first == at) at + l.count else 0xFFFF_FFFF)
	made.levels.map(|l| l.mesh) == [0, 1, 1, 2, 2, 3, 4, 4] and end.to_u64() * 4 == made.indices.len()
}

# The points of the ball have the distance 1 from the middle, and those of the capsule reach 2,
# which is the extent of the capsule.
expect {
	made = Meshes.all({})
	points = |mesh| made.levels.keep_if(|l| l.mesh == mesh).join_map(|l| List.repeat(0.U32, l.count.to_u64()).map_with_index(|_, i| corner_of(made, index_at(made, l.first + i.to_u32_wrap())).0))
	top = points(2).fold(0.F32, |y, p| y.max(p.y))
	points(1).all(|p| (Vec3.length(p) - 1).abs() < 0.001) and top == 1 and points(2).all(|p| p.y.abs() >= 0.499)
}

# Negative parts round away from 0 like positive ones.
expect snorm(1) == 32767 and snorm(-1) == 0x8001 and snorm(0) == 0 and snorm(2) == 32767 and snorm(-0.5) == 0xC000

expect fold_normal({ x: 0, y: 0, z: -1 }) == (1, 1) and fold_normal({ x: 0, y: 0, z: 1 }) == (0, 0) and fold_normal({ x: 0, y: -1, z: 0 }) == (0, -1)

# No vertex lets light through: 255 in the alpha of its colour would be hero skin.
expect {
	made = Meshes.all({})
	made.vertices.len() > 0 and List.repeat({}, made.vertices.len() // Vertex.bytes).map_with_index(|_, i| Vertex.read(made.vertices, Vertex.bytes * i)).all(|v| v.colour == 0x00FF_FFFF and v.team == 255 and v.material == 0)
}
