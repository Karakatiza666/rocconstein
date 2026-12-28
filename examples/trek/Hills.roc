import math.Vec3
import terrain.Terrain

## The land: its heights and materials as pure functions of the seed and of integer sample
## positions, one sample for each metre. The makers of the cells and the game call the same
## functions, so the game knows a height also where no cell is loaded.
Hills :: [].{

	## The edge of a cell of level 0, in metres.
	edge : F32
	edge = 32

	height : U64, I64, I64 -> F32
	height = |seed, x, z| {
		far = noise(seed, x, z, 640)
		wide = noise(seed + 1, x, z, 224)
		hill = noise(seed + 2, x, z, 72)
		bump = noise(seed + 3, x, z, 19)
		# Mountains where the slow wave is high, and gentle land where it is low.
		far * far * 110 + wide * 26 + hill * (4 + far * 9) + bump * 1.1
	}

	## Grass and dry grass in two shades each, rock and snow, by the height and the slope.
	material : U64, I64, I64, F32 -> U8
	material = |seed, x, z, at| {
		uneven = at + noise(seed + 4, x, z, 24) * 14
		steep = (Hills.height(seed, x + 2, z) - at).abs().max((Hills.height(seed, x, z + 2) - at).abs())
		shade = if (noise(seed + 6, x, z, 5) > 0.52) 1 else 0
		if uneven > 92 {
			5
		} else if steep > 1.3 {
			4
		} else if noise(seed + 5, x, z, 40) > 0.58 {
			2 + shade
		} else {
			shade
		}
	}

	## The colour of the sky, sRGB with r in the low byte.
	sky : U32
	sky = 0xFFE0_C29E

	terrain : Terrain.Config
	terrain = {
		edge: Hills.edge,
		slots: 512,
		materials: [
			{ colour: 0xFF36_7650, rough: 0.95 },
			{ colour: 0xFF3E_845C, rough: 0.95 },
			{ colour: 0xFF4A_8E80, rough: 0.95 },
			{ colour: 0xFF50_9A8C, rough: 0.95 },
			{ colour: 0xFF6A_7076, rough: 0.8 },
			{ colour: 0xFFF6_F0EC, rough: 0.6 },
		],
		haze: { near: 150, far: 1450, colour: Hills.sky },
	}

	## The height of the ground at a point, on the triangles that the player stands on.
	ground : U64, F32, F32 -> F32
	ground = |seed, x, z| {
		(i, k) = (x.floor_to_i64_try() ?? 0, z.floor_to_i64_try() ?? 0)
		(u, v) = (x - i.to_f32(), z - k.to_f32())
		(a, b) = (Hills.height(seed, i + 1, k), Hills.height(seed, i, k + 1))
		if u + v <= 1 {
			h = Hills.height(seed, i, k)
			h + (a - h) * u + (b - h) * v
		} else {
			h = Hills.height(seed, i + 1, k + 1)
			h + (b - h) * (1 - u) + (a - h) * (1 - v)
		}
	}

	## How far a camera at `eye` must go up so that no hill lies between it and `at`.
	lift : U64, Vec3.Vec3, Vec3.Vec3 -> F32
	lift = |seed, at, eye|
		[0.25, 0.5, 0.75, 1].fold(
			0,
			|most, part| {
				p = Vec3.add(at, Vec3.scale(Vec3.sub(eye, at), part))
				most.max((Hills.ground(seed, p.x, p.z) + 0.5 - p.y) / part)
			},
		)
}

# Smooth noise from 0 to 1 with one value for each `period` samples.
noise : U64, I64, I64, I64 -> F32
noise = |seed, x, z, period| {
	(i, k) = (floor_div(x, period), floor_div(z, period))
	u = smooth((x - i * period).to_f32() / period.to_f32())
	v = smooth((z - k * period).to_f32() / period.to_f32())
	near = value(seed, i, k) * (1 - u) + value(seed, i + 1, k) * u
	next = value(seed, i, k + 1) * (1 - u) + value(seed, i + 1, k + 1) * u
	near * (1 - v) + next * v
}

floor_div : I64, I64 -> I64
floor_div = |a, b| if (a < 0) (a - b + 1) // b else a // b

smooth : F32 -> F32
smooth = |t| t * t * t * (t * (t * 6 - 15) + 10)

# A number from 0 to 1 for a point of the grid.
value : U64, I64, I64 -> F32
value = |seed, i, k| {
	a = seed.times_wrap(0x9E37_79B9_7F4A_7C15).plus_wrap(i.to_u64_wrap().times_wrap(0xBF58_476D_1CE4_E5B9)).plus_wrap(k.to_u64_wrap().times_wrap(0x94D0_49BB_1331_11EB))
	b = a.bitwise_xor(a.shr_zf_wrap(31)).times_wrap(0xD6E8_FEB8_6659_FD93)
	c = b.bitwise_xor(b.shr_zf_wrap(32))
	(c % 65536).to_f32() / 65535
}
