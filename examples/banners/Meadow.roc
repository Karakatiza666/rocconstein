import terrain.Terrain
import Land

## What the land looks like under the areas of `Heath.rocl`.
Meadow :: [].{

	## The colour of the sky, sRGB with r in the low byte.
	sky : U32
	sky = 0xFFDB_BD9E

	## Grass that gets dry on the hills, in 8 shades. The road, the woods and the other areas are
	## in `Heath.rocl`, which the picture draws over this ground.
	material : F32, F32 -> U8
	material = |x, z| {
		at = Land.height(x, z)
		rough = Land.patches(x, z, 3, 3)
		wide = Land.patches(x, z, 36, 1)
		shade = 0.35 * wide + 0.35 * Land.patches(x, z, 11, 2) + 0.3 * rough
		dry = (at - 4) / 12 + wide * 0.7 + rough * 0.3 - 0.45
		(part_of(dry, 4) * 8 + part_of(shade, 8)).to_u8_wrap()
	}

	## 4 grounds of 8 shades: grass in 4 steps to dry grass.
	paints : List(Terrain.Material)
	paints = {
		grass = ((44, 66, 34), (86, 108, 54))
		dry = ((84, 88, 50), (128, 124, 76))
		[(grass, dry, 0), (grass, dry, 5), (grass, dry, 10), (grass, dry, 15)].fold(
			[],
			|all, ((dark0, light0), (dark1, light1), part)|
				[1, 3, 5, 7, 9, 11, 13, 15].fold(all, |l, n| l.append({ colour: colour_of(mixed(mixed(dark0, dark1, part), mixed(light0, light1, part), n)), rough: 0.95 })),
		)
	}
}

# The part `t` from 0 to 1 as one of `n` steps.
part_of : F32, U32 -> U32
part_of = |t, n| ((t.max(0) * n.to_f32()).floor_to_u32_try() ?? 0).min(n - 1)

Rgb : (U32, U32, U32)

# `n` parts of 15 of the second.
mixed : Rgb, Rgb, U32 -> Rgb
mixed = |(r0, g0, b0), (r1, g1, b1), n| {
	byte = |a, b| (a * (15 - n) + b * n) // 15
	(byte(r0, r1), byte(g0, g1), byte(b0, b1))
}

colour_of : Rgb -> U32
colour_of = |(r, g, b)| r + g.shl_wrap(8) + b.shl_wrap(16) + 0xFF00_0000
