import flocks.Land
import terrain.Terrain

## What the land looks like: the kinds of ground that the flocks walk on, with rough edges. The seed 1 of the tiles is
## the land after a fall of snow.
Fell :: [].{

	terrain : Terrain.Config
	terrain = { edge: 32, slots: 512, materials: paints }

	## The colour of the sky, sRGB with r in the low byte.
	sky : U32
	sky = 0xFFDB_BD9E

	height : U64, I64, I64 -> F32
	height = |_, i, k| Land.height(i.to_f32(), k.to_f32())

	material : U64, I64, I64, F32 -> U8
	material = |seed, i, k, at| {
		(x, z) = (i.to_f32(), k.to_f32())
		rough = noise(i, k, 3)
		wide = noise(i, k, 37)
		(sx, sz) = (Land.height(x + 1, z) - at, Land.height(x, z + 1) - at)
		steep = (sx * sx + sz * sz).sqrt()
		uneven = |v| v + (rough - 0.5) * 3
		(ex, ez) = (uneven(x), uneven(z))
		from_river = (z - Land.river_z(x)).abs()
		wet = if (Land.wetness(x, z) > 0) Land.wetness(x, z) + (rough - 0.5) * 0.25 else 0
		snow = (seed == 1 and ez > Land.snowfall.z0 and ez < Land.snowfall.z1) or at + rough * 3 > 17
		kind =
			if from_river < Land.river_half - 1 {
				if (Land.in_ford(x)) shallow else river
			} else if from_river < Land.river_half + 1.5 {
				sand
			} else if steep > 0.92 + rough * 0.3 {
				if (snow and steep < 1.5) dirty_snow else rock
			} else if snow {
				if (steep > 0.6 or (Land.on_road(x, z) and rough > 0.35)) dirty_snow else snowed
			} else if Land.on_road(ex, ez) {
				road
			} else if wet > 0.5 {
				bog
			} else if wet > 0.02 {
				marsh
			} else if Land.in_grove(ex, ez) {
				marsh
			} else if steep > 0.5 or wide * 0.8 + at * 0.03 > 0.72 {
				dry
			} else {
				grass
			}
		shade = (rough * 0.45 + noise(i, k, 11) * 0.55) * 4
		(kind * 4 + (shade.floor_to_u32_try() ?? 0).min(3)).to_u8_wrap()
	}
}

# The rows of `paints`, 4 shades each.
grass : U32
grass = 0

dry : U32
dry = 1

road : U32
road = 2

marsh : U32
marsh = 3

bog : U32
bog = 4

river : U32
river = 5

shallow : U32
shallow = 6

sand : U32
sand = 7

rock : U32
rock = 8

snowed : U32
snowed = 9

dirty_snow : U32
dirty_snow = 10

paints : List(Terrain.Material)
paints =
	[
		((58, 82, 40), (88, 112, 54), 0.95),
		((96, 100, 54), (124, 122, 70), 0.95),
		((132, 108, 76), (158, 132, 94), 0.95),
		((52, 66, 34), (72, 84, 42), 0.8),
		((38, 46, 34), (56, 62, 40), 0.35),
		((34, 62, 74), (44, 76, 88), 0.12),
		((74, 104, 104), (98, 124, 114), 0.2),
		((136, 126, 98), (156, 146, 116), 0.95),
		((88, 84, 80), (124, 118, 110), 0.85),
		((222, 228, 236), (242, 246, 250), 0.7),
		((168, 168, 168), (198, 198, 198), 0.8),
	].fold(
		[],
		|all, ((r0, g0, b0), (r1, g1, b1), rough)|
			[0, 1, 2, 3].fold(
				all,
				|l, n| {
					# The shades are close to each other, or the ground looks like tiles.
					byte = |a, b| (a * (7 - n) + b * (n + 2)) // 9
					l.append({ colour: byte(r0, r1) + byte(g0, g1).shl_wrap(8) + byte(b0, b1).shl_wrap(16) + 0xFF00_0000, rough })
				},
			),
	)

# A slow wave from 0 to 1 with hills of `size` metres.
noise : I64, I64, I64 -> F32
noise = |x, z, size| {
	(i, k) = (floor_div(x, size), floor_div(z, size))
	soft = |t| t * t * (3 - 2 * t)
	(u, v) = (soft((x - i * size).to_f32() / size.to_f32()), soft((z - k * size).to_f32() / size.to_f32()))
	top = mix(dice(i, k), dice(i + 1, k), u)
	bottom = mix(dice(i, k + 1), dice(i + 1, k + 1), u)
	mix(top, bottom, v)
}

floor_div : I64, I64 -> I64
floor_div = |a, b| if (a < 0) (a - b + 1) // b else a // b

mix : F32, F32, F32 -> F32
mix = |a, b, t| a + (b - a) * t

dice : I64, I64 -> F32
dice = |i, k| {
	a = i.to_u32_wrap().times_wrap(0x9E37_79B1).bitwise_xor(k.to_u32_wrap().times_wrap(0x85EB_CA77))
	b = a.bitwise_xor(a.shr_zf_wrap(15)).times_wrap(0x2C1B_3C6D)
	b.bitwise_xor(b.shr_zf_wrap(13)).times_wrap(0x297A_2D39).shr_zf_wrap(8).to_f32() / 16777216
}
