import Put
import math.Math
import math.Vec3

## The lit block of the frame buffer and the matrices of the shadow cascades. The structure
## `Lit` of light.wgsl has the same layout.
Lit := [].{

	Sun : { toward : Vec3.Vec3, colour : Vec3.Vec3, casts : Bool }
	Sky : { up : Vec3.Vec3, down : Vec3.Vec3 }

	## The cascades of a frame. `count` 0 is a frame with no shadows.
	Cascades : { count : U32, size : U32, far : F32 }

	## The part of the camera that the cascades enclose.
	Cone : { forward : Vec3.Vec3, tan_x : F32, tan_y : F32 }

	## The bytes of the block: 96 for the sun, the sky, the splits and the lamp counts, 4
	## matrices, 144 tile masks and 32 lamps of 48 bytes.
	size : U64
	size = 96 + 4 * 64 + 144 * 4 + 32 * 48

	block : List(U8), Lit.Sun, Lit.Sky, Lit.Cascades, Lit.Cone -> List(U8)
	block = |b, sun, sky, c, cone| {
		lights = b
			|> Put.vec3(Vec3.normalize(sun.toward), c.count.to_f32())
			|> Put.vec3(sun.colour, c.size.to_f32())
			|> Put.vec3(sky.up, 0)
			|> Put.vec3(sky.down, 0)
			|> Put.vec4(split(0, c), split(1, c), split(2, c), split(3, c))
		# The count of lamps, which is 0: lamps have a place in the block and no content.
			|> Put.u32(0)
			|> Put.f32(cone.tan_x)
			|> Put.f32(cone.tan_y)
			|> Put.f32(0)
		matrices(lights, 0, sun, c, cone) |> Put.zeros(144 * 4 + 32 * 48)
	}

	## The matrix of cascade `i`, from a position relative to the eye to the clip space of its
	## viewport: an orthographic view along the sun, around the part of the camera cone up to
	## the split. Depth 0 is the side of the sun.
	matrix : List(U8), U32, Lit.Sun, Lit.Cascades, Lit.Cone -> List(U8)
	matrix = |b, i, sun, c, cone| {
		reach = split(i, c)
		# The sphere around half of `reach` that holds the corners of the cone.
		radius = reach * Math.sqrt(0.25 + cone.tan_x * cone.tan_x + cone.tan_y * cone.tan_y)
		middle = Vec3.scale(cone.forward, reach * 0.5)
		z = Vec3.normalize(sun.toward)
		side = if (z.y.abs() < 0.99) { x: 0, y: 1, z: 0 } else { x: 1, y: 0, z: 0 }
		x = Vec3.normalize(Vec3.cross(side, z))
		y = Vec3.cross(z, x)
		s = 1 / radius.max(0.001)
		# Casters up to 2 radii toward the sun are in range.
		q = -0.25 * s
		b
			|> Put.vec4(x.x * s, y.x * s, z.x * q, 0)
			|> Put.vec4(x.y * s, y.y * s, z.y * q, 0)
			|> Put.vec4(x.z * s, y.z * s, z.z * q, 0)
			|> Put.vec4(-Vec3.dot(x, middle) * s, -Vec3.dot(y, middle) * s, 0.5 - Vec3.dot(z, middle) * q, 1)
	}
}

matrices : List(U8), U32, Lit.Sun, Lit.Cascades, Lit.Cone -> List(U8)
matrices = |b, i, sun, c, cone|
	if i >= 4 {
		b
	} else if i < c.count {
		matrices(Lit.matrix(b, i, sun, c, cone), i + 1, sun, c, cone)
	} else {
		matrices(Put.zeros(b, 64), i + 1, sun, c, cone)
	}

# The distance along the view at which cascade `i` ends.
split : U32, Lit.Cascades -> F32
split = |i, c|
	if i + 1 >= c.count {
		c.far
	} else if c.count == 2 {
		c.far * 0.25
	} else if i == 0 {
		c.far * 0.08
	} else if c.count == 4 and i == 1 {
		c.far * 0.2
	} else {
		c.far * (if (c.count == 4) 0.5 else 0.3)
	}

noon : Lit.Sun
noon = { toward: { x: 0, y: 2, z: 0 }, colour: Vec3.one, casts: Bool.True }

three : Lit.Cascades
three = { count: 3, size: 1024, far: 100 }

ahead : Lit.Cone
ahead = { forward: { x: 0, y: 0, z: 1 }, tan_x: 1, tan_y: 0.5 }

float_at : List(U8), U64 -> F32
float_at = |b, word| F32.from_bits(U32.from_le_bytes(b, 4 * word) ?? 0)

# Position `p`, relative to the eye, through the matrix at the start of `m`.
through : List(U8), Vec3.Vec3 -> Vec3.Vec3
through = |m, p| {
	row = |r| float_at(m, r) * p.x + float_at(m, 4 + r) * p.y + float_at(m, 8 + r) * p.z + float_at(m, 12 + r)
	{ x: row(0), y: row(1), z: row(2) }
}

expect Lit.block([], noon, { up: Vec3.zero, down: Vec3.zero }, three, ahead).len() == Lit.size

expect Lit.size == 2464

# The splits grow and the last one is `far`, for each count of cascades.
expect [1.U32, 2, 3, 4].fold(
	Bool.True,
	|ok, count| {
		c = { ..three, count }
		ends = [0.U32, 1, 2, 3].map(|i| split(i, c))
		rising = [1.U32, 2, 3].fold(Bool.True, |up, i| up and (i >= count or split(i, c) > split(i - 1, c)))
		ok and rising and (ends.get(count.to_u64() - 1) ?? 0) == 100
	},
)

# The eye and the far corners of the cone are inside each cascade.
expect [0.U32, 1, 2].fold(
	Bool.True,
	|ok, i| {
		m = Lit.matrix([], i, { ..noon, toward: { x: 1, y: 2, z: 0.5 } }, three, ahead)
		d = split(i, three)
		inside = |p| {
			at = through(m, p)
			at.x.abs() <= 1.001 and at.y.abs() <= 1.001 and at.z >= 0 and at.z <= 1
		}
		ok and inside(Vec3.zero) and inside({ x: d, y: d * 0.5, z: d }) and inside({ x: -d, y: -d * 0.5, z: d })
	},
)

# A point nearer to the sun has the smaller depth, also for a sun straight above.
expect {
	m = Lit.matrix([], 0, noon, three, ahead)
	step = through(m, { x: 1, y: 0, z: 1 })
	through(m, { x: 0, y: 1, z: 1 }).z < through(m, { x: 0, y: 0, z: 1 }).z and step != through(m, { x: 0, y: 0, z: 1 })
}
