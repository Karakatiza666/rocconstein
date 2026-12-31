import gpu.Gfx
import math.Random
import stage.Stage
import stream.Cells
import Terrain
import "tile.wgsl" as tile_source : Str
import "water.wgsl" as water_source : Str

## Lakes, rivers and the sea on the ground of `Terrain`. A body of water has a level and an area,
## and water is where the ground in the area is below the level. The same list serves the picture
## and the rules: `draw` shows it, and `level_at` and `depth_at` answer a ship or a step.
Water :: [].{

	## `level` is the height of the surface. The areas of two bodies must not overlap.
	Body : { level : F32, area : Water.Area, look : Water.Look }

	## A rectangle on the map, in metres.
	Area : { x0 : F32, z0 : F32, x1 : F32, z1 : F32 }

	## | Field | Meaning |
	## | --- | --- |
	## | `shallow`, `deep` | the colour of the water, sRGB with r in the low byte |
	## | `clear` | the depth in metres that hides two thirds of the ground |
	## | `foam` | the depth in metres where the foam of the shore ends, 0 for none |
	## | `wave` | how steep the ripples are, 0 for a mirror |
	## | `size` | the size of the ripples in metres |
	## | `rough` | 0 for a sharp highlight of the sun, 1 for none |
	## | `flow` | how fast the ripples go, in metres a second |
	Look : { shallow : U32, deep : U32, clear : F32, foam : F32, wave : F32, size : F32, rough : F32, flow : { x : F32, z : F32 } }

	lake : Water.Look
	lake = { shallow: 0xFF949C5F, deep: 0xFF4A3812, clear: 1.3, foam: 0.3, wave: 0.7, size: 1.6, rough: 0.16, flow: { x: 0, z: 0 } }

	sea : Water.Look
	sea = { shallow: 0xFF94A050, deep: 0xFF50300C, clear: 2.5, foam: 0.7, wave: 1, size: 3, rough: 0.18, flow: { x: 0.3, z: 0.2 } }

	river : { x : F32, z : F32 } -> Water.Look
	river = |flow| { shallow: 0xFF6E8C6A, deep: 0xFF38402A, clear: 0.9, foam: 0.25, wave: 0.8, size: 1, rough: 0.2, flow }

	## The whole map, for a sea.
	everywhere : Water.Area
	everywhere = { x0: -1000000, z0: -1000000, x1: 1000000, z1: 1000000 }

	## The box of an area of a map, with `margin` metres around it: `Water.around(map.place(number)?, 2)`.
	around : { min : { x : F32, z : F32 }, max : { x : F32, z : F32 }, .. }, F32 -> Water.Area
	around = |{ min, max, .. }, margin| { x0: min.x - margin, z0: min.z - margin, x1: max.x + margin, z1: max.z + margin }

	## The level of the water over (x, z). `Dry`: no body has this point in its area. The ground there can
	## still be above the level.
	level_at : List(Water.Body), F32, F32 -> Try(F32, [Dry])
	level_at = |bodies, x, z|
		match bodies.find_first(|b| x >= b.area.x0 and x <= b.area.x1 and z >= b.area.z0 and z <= b.area.z1) {
			Ok(body) => Ok(body.level)
			Err(_) => Err(Dry)
		}

	## How deep the water is over ground of the height `ground`, 0 on dry land.
	depth_at : List(Water.Body), F32, F32, F32 -> F32
	depth_at = |bodies, x, z, ground| Water.level_at(bodies, x, z).map_ok(|level| (level - ground).max(0)) ?? 0

	## The pipeline. For `Flat` the kit is empty, as that of `Terrain`.
	kit : Stage.Config -> Gfx.Kit
	kit = |config| {
		if config.picture == Flat {
			return Gfx.no_kit
		}
		# The water always reflects the sky by direction. `shine` adds no binding.
		fit = Stage.fit_of({ ..config, shine: Stage.sky_shine }, Blend(0), Alpha)
		{
			..Gfx.no_kit,
			shapes: [
				{
					contract: 1,
					source: fit.prelude.concat(Gfx.wgsl(tile_source)).concat(Gfx.wgsl(water_source)),
					vertex: "water_vertex",
					fragment: "water_fragment",
					buffers: [],
					groups: [
						fit.group0,
						[{ binding: 0, stages: FragmentStage, kind: Texture2d }, { binding: 1, stages: FragmentStage, kind: Sampler }],
						fit.records,
						Terrain.vertex_slots,
					],
					topology: Triangles,
					cull: None,
					depth: fit.depth,
					color_targets: fit.color_targets,
					samples: fit.samples,
					bias: fit.bias,
				},
			],
			textures: [{ size: Fixed({ width: map_side, height: map_side }), layers: 0, mips: 8, samples: 1, format: Rgba8, usage: [Sampled, CopyDst], data: Water.ripple_map({}) }],
			samplers: [{ filter: Linear, wrap: Repeat, compare: NoCompare, anisotropy: 1 }],
			groups: [{ shape: 0, group: 1, entries: [Tex(0), Samp(0)] }],
		}
	}

	## Engine: the texture of the ripples with its smaller levels, 87 KB. It is made at the load, so the
	## wasm has no bytes of it.
	ripple_map : {} -> List(U8)
	ripple_map = |_| {
		first = slopes(noise_heights(List.with_capacity(16384), 0), List.with_capacity(65536), 0)
		with_levels(first, first, map_side.to_u64())
	}

	## The terrain with what the adapter made of `kit`. Call it after `Terrain.install`.
	install : Terrain, Gfx.Made -> Terrain
	install = |terrain, made| terrain.with_water({ pipeline: made.pipelines.first() ?? 0, group: made.groups.first() ?? 0 })

	## Draw the bodies. Call it after `Terrain.draw`, on the same turn. `now_ns` moves the ripples: give
	## it the time of the game, so that a pause stops them.
	draw : Terrain, Stage, Cells, List(Water.Body), U64 -> Stage
	draw = |terrain, stage, cells, bodies, now_ns| bodies.fold(stage, |on, body| draw_body(on, terrain, cells, body, now_ns))
}

draw_body : Stage, Terrain, Cells, Water.Body, U64 -> Stage
draw_body = |stage, terrain, cells, { level, area, look }, now_ns| {
	size = look.size.max(0.05)
	# In widths of the map. Each layer also goes its own way, so still water moves.
	(flow_x, flow_z) = (look.flow.x / size, look.flow.z / size)
	(wide_x, wide_z) = (drift(flow_x / 8 + 0.06, now_ns), drift(flow_z / 8 + 0.04, now_ns))
	(fine_x, fine_z) = (drift(flow_z / 5.3 - 0.05, now_ns), drift(0 - flow_x / 5.3 - 0.07, now_ns))
	(written, room) = stage.room(
		16,
		|b| b
			.f32(level).f32(terrain.sample_step()).f32(0).f32(0)
			.two(look.shallow, look.deep).f32(look.clear.max(0.001)).f32(look.foam.max(0.001))
			.f32(look.wave).f32(size).f32(look.rough).f32(0)
			.f32(area.x0).f32(area.z0).f32(area.x1).f32(area.z1)
			.f32(wide_x).f32(wide_z).f32(fine_x).f32(fine_z),
	)
	if (room.bytes == 0) written else terrain.over(written, cells, { level, area, record: (room.offset // 16).to_u32_wrap() })
}

# How far a layer has moved at `speed` widths a second. In F64, and without the whole widths, which
# change nothing, so the motion stays smooth in a long game.
drift : F32, U64 -> F32
drift = |speed, now_ns| {
	gone = speed.to_f64() * (now_ns.to_f64() / 1000000000)
	(gone - gone.to_i64_wrap().to_f64()).to_f32_wrap()
}

map_side : U32
map_side = 128

# The heights of the map, x first: noise of 8, 16 and 32 cells on a side, which fits its other side.
noise_heights : List(F32), U64 -> List(F32)
noise_heights = |list, n|
	if n == map_side.to_u64() * map_side.to_u64() {
		list
	} else {
		(x, z) = ((n % 128).to_f32() + 0.5, (n // 128).to_f32() + 0.5)
		h = (noise(x / 16, z / 16, 8) + noise(x / 8, z / 8, 16) / 2 + noise(x / 4, z / 4, 32) / 4) / 1.75
		noise_heights(list.append(h), n + 1)
	}

noise : F32, F32, U32 -> F32
noise = |x, z, count| {
	(i, k) = (x.to_u32_wrap(), z.to_u32_wrap())
	soft = |t| t * t * t * (t * (t * 6 - 15) + 10)
	(u, v) = (soft(x - i.to_f32()), soft(z - k.to_f32()))
	corner = |a, b| Random.at({ seed: count, key: (b % count) * count + a % count, salt: 0 }).unit()
	top = corner(i, k) * (1 - u) + corner(i + 1, k) * u
	low = corner(i, k + 1) * (1 - u) + corner(i + 1, k + 1) * u
	top * (1 - v) + low * v
}

# The first level: the slope over a cell of 16 texels in x and z, an eighth of it around 0.5, and the height.
slopes : List(F32), List(U8), U64 -> List(U8)
slopes = |heights, out, n|
	if n == heights.len() {
		out
	} else {
		(x, z) = (n % 128, n // 128)
		at = |a, b| heights.get(b % 128 * 128 + a % 128) ?? 0
		byte = |f| (f * 255 + 0.5).max(0).min(255).to_u8_wrap()
		slope_x = at(x + 1, z) - at(x + 127, z)
		slope_z = at(x, z + 1) - at(x, z + 127)
		(r, g, b) = (byte(0.5 + slope_x), byte(0.5 + slope_z), byte(at(x, z)))
		slopes(heights, out.append(r).append(g).append(b).append(255), n + 1)
	}

# `all` has the levels down to `level`, of `side` texels. Append the smaller ones.
with_levels : List(U8), List(U8), U64 -> List(U8)
with_levels = |all, level, side|
	if side == 1 {
		all
	} else {
		next = halved(level, List.with_capacity(level.len() // 4), side, 0)
		with_levels(all.concat(next), next, side // 2)
	}

# Each texel is the mean of 4 of `from`.
halved : List(U8), List(U8), U64, U64 -> List(U8)
halved = |from, out, side, n| {
	half = side // 2
	if n == half * half * 4 {
		out
	} else {
		(x, z, channel) = (n // 4 % half * 2, n // 4 // half * 2, n % 4)
		at = |a, b| (from.get((b * side + a) * 4 + channel) ?? 0).to_u32()
		halved(from, out.append(((at(x, z) + at(x + 1, z) + at(x, z + 1) + at(x + 1, z + 1) + 2) // 4).to_u8_wrap()), side, n + 1)
	}
}

# ------------------------------------------------------------ tests

pond : Water.Body
pond = { level: 3, area: Water.around({ min: { x: 10, z: 20 }, max: { x: 30, z: 40 } }, 2), look: Water.lake }

# The level is that of the body whose area has the point.
expect {
	bodies = [pond, { level: 0, area: { x0: 100, z0: 0, x1: 900, z1: 900 }, look: Water.sea }]
	[Water.level_at(bodies, 8, 18), Water.level_at(bodies, 7.9, 18), Water.level_at(bodies, 500, 20)] == [Ok(3), Err(Dry), Ok(0)]
}

# Ground above the level is dry, and so is a point outside of all areas.
expect [Water.depth_at([pond], 20, 30, 1), Water.depth_at([pond], 20, 30, 4), Water.depth_at([pond], 50, 30, 1)] == [2, 0, 0]

# The ripples do not jump, and after ten hours a millisecond is still a small step.
expect {
	at = |ms| drift(0.5, ms * 1000000)
	step = at(36000001) - at(36000000)
	at(0) == 0 and at(4000) == 0 and at(500) == 0.25 and step > 0.0003 and step < 0.0007
}

# The map has all its levels. Its slopes go up as much as down, and the last texel is their mean.
expect {
	bytes = Water.ripple_map({})
	last = bytes.take_last(4)
	near_half = |i| (last.get(i) ?? 0).to_i64() > 124 and (last.get(i) ?? 0).to_i64() < 131
	bytes.len() == 87380 and near_half(0) and near_half(1) and last.get(3) == Ok(255)
}

# The map repeats: the height beside the last texel is that of the first.
expect (noise(7.999, 3.3, 8) - noise(0, 3.3, 8)).abs() < 0.001 and (noise(7.5, 3.3, 8) - noise(0, 3.3, 8)).abs() > 0.001

# `Flat` has no light, so there is no water in it.
expect Water.kit(Stage.flat).shapes.is_empty() and Water.kit(Stage.light_solid).shapes.len() == 1
