import gpu.Gfx
import math.Math
import math.Vec3
import phys.Phys
import phys.Wire
import phys_cpu.Mesh
import stage.Stage
import stream.Cells
import stream.Grid
import stream.Lane
# For the tests.
import stream.Zone
import math.Camera
import "terrain.wgsl" as tile_source : Str

## Height field terrain in the cells of `stream`. A tile is 33 by 33 samples of one cell, so
## level `l` has a sample every `edge * 2^l / 32`. Samples are named by integers, in steps of
## level 0 from the origin, and tiles that share a sample have the same height there.
##
## A `Terrain` draws the tiles that `Cells.fold_shown` lists. Make its cache with
## `data_bytes: Terrain.data_bytes` and `solid_bytes: 0`, with the same `edge`, and with
## `capacity` up to `slots`. The `data` section of a cell has the 1,089 heights of the tile (x
## first and then z) and its lowest and highest height.
Terrain :: {
	conf : Terrain.Config,
	handles : Terrain.Handles,
	# The keys of the shown cells, plus 1, in a hash table. 0 is empty.
	found : List(U64),
	tiles : List(Terrain.Tile),
}.{

	## `edge`: of a cell of level 0. `slots`: the tiles that the vertex buffer holds, 19,536
	## bytes each. `materials`: 1 to 64 entries, which the maker names by number. `haze`: the
	## ground takes `colour` (sRGB, r in the low byte) with the distance from the eye, from `near`
	## on and whole at `far`. With the colour of `Stage.Config.clear`, and with `far` below the last
	## radius of the cells, the world has no edge that a player sees.
	Config : { edge : F32, slots : U32, materials : List(Terrain.Material), haze ?: Terrain.Haze }

	Haze : { near : F32, far : F32, colour : U32 }

	## `colour` is sRGB with r in the low byte. `rough` is 0 for a mirror and 1 for matte.
	Material : { colour : U32, rough : F32 }

	## The context of a maker: the samples of one tile and of the rows around it.
	Scratch : List(F32)

	## Engine: the GPU objects. 0 is an object that is not there.
	Handles : { casters : U64, lit : U64, vertices : U64, indices : U64, materials : U64, mesh : U64, records : U64 }

	## Engine: a shown tile.
	Tile : { cell : Grid.Cell, slot : U32 }

	## The bytes of the `data` section of a tile.
	data_bytes : U32
	data_bytes = 4364

	## The bytes of the `mesh` section of a tile: 1,221 vertices of 16 bytes.
	mesh_bytes : U32
	mesh_bytes = 19536

	## A scratch value for `Lane.new`.
	scratch : Terrain.Scratch
	scratch = []

	## A maker of tiles. `height` gives the height of the sample (x, z), and `material` the
	## number of its material, from the seed, the sample and its height. Both must be pure, and
	## use `math` for functions such as `sin`, so that all peers get the same bytes. A sample is
	## `edge / 32` from the next one, at every level.
	tile : { edge : F32, height : (U64, I64, I64 -> F32), material : (U64, I64, I64, F32 -> U8) } -> Lane.Maker(Terrain.Scratch)
	tile = |{ edge, height, material }|
		|samples, job, out| make_tile(edge / 32, height, material, samples, job, out)

	## The pipelines and buffers of the tiles. Give what the adapter makes of them to `install`.
	## Terrain is lit, so `config` is `Direct` or `Hdr`. For `Flat` the kit is empty.
	kit : Stage.Config, Terrain.Config -> Gfx.Kit
	kit = |config, conf| {
		if config.picture == Flat {
			return Gfx.no_kit
		}
		casters = shape_of(Stage.fit_of(config, Casters, Replace), "")
		lit = shape_of(Stage.fit_of(config, Opaque, Replace), "terrain_fragment")
		{
			..Gfx.no_kit,
			shapes: [casters, lit],
			buffers: [
				{ size: conf.slots.to_u64() * Terrain.mesh_bytes.to_u64(), usage: [Storage, CopyDst], data: [] },
				{ size: index_count.to_u64() * 2, usage: [Index], data: index_bytes(Terrain.indices) },
				{ size: material_block, usage: [Uniform], data: material_bytes(conf) },
			],
			# The groups of both pipelines have equal slots, so one bind group serves both.
			groups: [{ shape: 1, group: 1, entries: [Buf(2)] }, { shape: 1, group: 3, entries: [Buf(0)] }],
		}
	}

	## Call it at run time, because it reserves its memory.
	new : Terrain.Config -> Terrain
	new = |conf| {
		if !(conf.edge > 0) or conf.materials.is_empty() or conf.materials.len() > 64 {
			crash "Terrain.new: `edge` must be above 0, with 1 to 64 materials"
		}
		slots = conf.slots.to_u64()
		{ conf, handles: no_handles, found: List.repeat(0, table_size(slots, 16)), tiles: List.with_capacity(slots) }
	}

	## The GPU objects are made: what the adapter made of `kit`, and the parts of the stage.
	## Call it before the first `ask` of the cache, or the tiles that arrive have no place to go.
	install : Terrain, Gfx.Made, Stage.Parts -> Terrain
	install = |{ conf, handles: _, found, tiles }, made, parts| {
		at = |list, i| list.get(i) ?? 0
		handles = {
			casters: at(made.pipelines, 0),
			lit: at(made.pipelines, 1),
			vertices: at(made.buffers, 0),
			indices: at(made.buffers, 1),
			materials: at(made.groups, 0),
			mesh: at(made.groups, 1),
			records: parts.records,
		}
		{ conf, handles, found, tiles }
	}

	## The vertices of an answer, from the mail of the frame to their place in the buffer. Call it
	## in the fold of `Cells.take`, on any turn.
	upload : Terrain, Stage, Cells.Piece, m -> Stage where [m.append_to : m, U64, U32, List(U8) -> List(U8)]
	upload = |terrain, stage, piece, mail|
		if terrain.handles.vertices == 0 or piece.slot >= terrain.conf.slots or piece.mesh.len != Terrain.mesh_bytes {
			stage
		} else {
			stage.write(place(terrain.handles, piece.slot), |b| b.mail(mail, piece.mesh.at, piece.mesh.len))
		}

	## `upload` for an answer that was given to `Cells.deliver`. `slot` is that of `Cells.next`.
	upload_answer : Terrain, Stage, U32, List(U8) -> Stage
	upload_answer = |terrain, stage, slot, answer|
		match Lane.sections(answer.len(), 0, answer, Lane.word_at) {
			Ok({ mesh, cell: _, data: _, solid: _ }) if terrain.handles.vertices != 0 and slot < terrain.conf.slots and mesh.len == Terrain.mesh_bytes =>
				stage.write(place(terrain.handles, slot), |b| b.list(answer.sublist({ start: mesh.at, len: mesh.len.to_u64() })))
			_ => stage
		}

	## Draw the shown tiles: one draw for the picture and one for each shadow cascade. Call it after
	## `begin`, on each turn with a picture.
	draw : Terrain, Stage, Cells -> (Terrain, Stage)
	draw = |{ conf, handles, found, tiles }, stage, cells| {
		if handles.lit == 0 {
			return ({ conf, handles, found, tiles }, stage)
		}
		shown = cells.fold_shown(
			{ found: clear_from(found, 0), tiles: tiles.clear() },
			|acc, cell, slot|
				if slot < conf.slots {
					{ found: remember(acc.found, Grid.key(cell) + 1), tiles: acc.tiles.append({ cell, slot }) }
				} else {
					acc
				},
		)
		view = stage.eye_of()
		(s1, seen) = stage.room(16, |b| put_tiles(b, shown.tiles, shown.found, view, cells, conf.edge, Seen, 0))
		(s2, unseen) = s1.room(16, |b| put_tiles(b, shown.tiles, shown.found, view, cells, conf.edge, CastersOnly, 0))
		# Both rooms have whole records, so the second one follows the first.
		cast_first = ((if (seen.bytes == 0) unseen.offset else seen.offset) // 16).to_u32_wrap()
		cast_count = ((seen.bytes + unseen.bytes) // 16).to_u32_wrap()
		s3 = if (seen.bytes == 0) s2 else draw_tiles(s2, Opaque, handles.lit, handles, index_count, (seen.offset // 16).to_u32_wrap(), (seen.bytes // 16).to_u32_wrap())
		s4 = if (cast_count == 0 or view.shadow_far <= 0) s3 else draw_tiles(s3, Casters, handles.casters, handles, grid_indices, cast_first, cast_count)
		({ conf, handles, found: shown.found, tiles: shown.tiles }, s4)
	}

	## The collider of a tile of level 0, from the `data` section of its cell (`Cells.data`).
	## The body stands at the corner of the cell, at height 0.
	collider : Terrain, List(U8) -> Phys.Collider
	collider = |terrain, data| Terrain.collider_of(terrain.conf.edge, data)

	## `collider` with no `Terrain`, for a simulation that draws nothing. `edge`: of a cell of level 0.
	collider_of : F32, List(U8) -> Phys.Collider
	collider_of = |edge, data| Heights({ side: 33, step: edge / 32, data: data.take_first(33 * 33 * 4) })

	## The height of the ground at (x, z), on the triangles of the collider. `edge`: of a cell of
	## level 0. `Pending`: the cell is not here yet. `Empty`: it has no ground.
	height_at : Cells, F32, F32, F32 -> Try(F32, [Pending, Empty])
	height_at = |cells, edge, x, z| {
		cell = Grid.cell_at(edge, 0, { x, y: 0, z })
		spacing = edge / 32
		u = (x - cell.x.to_f32() * edge) / spacing
		v = (z - cell.z.to_f32() * edge) / spacing
		i = (u.floor_to_i32_try() ?? 0).max(0).min(31)
		k = (v.floor_to_i32_try() ?? 0).max(0).min(31)
		(fu, fv) = (u - i.to_f32(), v - k.to_f32())
		sample = |di, dk| cells.word(cell, (k.to_u32_wrap() + dk) * 33 + i.to_u32_wrap() + di).map_ok(F32.from_bits)
		if fu + fv <= 1 {
			h = sample(0, 0)?
			Ok(h + (sample(1, 0)? - h) * fu + (sample(0, 1)? - h) * fv)
		} else {
			h = sample(1, 1)?
			Ok(h + (sample(0, 1)? - h) * (1 - fu) + (sample(1, 0)? - h) * (1 - fv))
		}
	}

	## Engine: the indices of one tile, as numbers of vertices. 2,048 triangles of the grid, in
	## the order of the collider, then 256 of the skirt.
	indices : List(U16)
	indices = skirt_indices(grid_indices_from(List.with_capacity(index_count.to_u64()), 0), 0)
}

# ---------------------------------------------------------------- the maker

# Samples of a tile and of 2 rows on each side, for the slopes at its border.
apron : U64
apron = 37

make_tile : F32, (U64, I64, I64 -> F32), (U64, I64, I64, F32 -> U8), List(F32), Lane.Job, Lane.Out -> (List(F32), Lane.Out)
make_tile = |spacing, height, material, scratch0, { cell, seed }, { data, mesh, solid }| {
	stride = Grid.pow2(cell.level).to_i64()
	# The sample of the corner of the tile.
	x = cell.x.to_i64() * 32 * stride
	z = cell.z.to_i64() * 32 * stride
	samples = take_samples(scratch0.clear(), height, seed, x - 2 * stride, z - 2 * stride, stride, 0)
	step = spacing * stride.to_f32()
	grid = put_grid(mesh, samples, material, seed, x, z, stride, step, 0)
	all = put_skirt(grid, 0)
	first = sample_at(samples, 0, 0)
	(samples, { data: put_heights(data, samples, 0, first, first), mesh: all, solid })
}

# `list` is the samples so far: rows of `apron` samples, from 2 rows before the tile.
take_samples : List(F32), (U64, I64, I64 -> F32), U64, I64, I64, I64, U64 -> List(F32)
take_samples = |list, height, seed, x, z, stride, n|
	if n == apron * apron {
		list
	} else {
		h = height(seed, x + (n % apron).to_i64_wrap() * stride, z + (n // apron).to_i64_wrap() * stride)
		take_samples(list.append(h), height, seed, x, z, stride, n + 1)
	}

# The height at vertex (i, k) of the tile, from -2 to 34.
sample_at : List(F32), I64, I64 -> F32
sample_at = |samples, i, k| samples.get((k + 2).to_u64_wrap() * apron + (i + 2).to_u64_wrap()) ?? 0

# The slope along one axis as `e = g / (1 + |g|)` in 16 bits, which keeps every slope and is
# finest for flat ground. The shader reads it back with `unpack2x16snorm`.
pack_slope : F32 -> U32
pack_slope = |g| {
	e = g / (1 + g.abs())
	n = (e * 32767 + 0.5).floor_to_i32_try() ?? 0
	n.max(-32767).min(32767).to_u32_wrap().bitwise_and(0xFFFF)
}

# The slope at vertex (i, k) from the samples `reach` vertices away. A tile and its coarser
# neighbour compute it from the same numbers, so their bytes are equal.
slope_word : List(F32), I64, I64, I64, F32 -> U32
slope_word = |samples, i, k, reach, step| {
	span = (2 * reach).to_f32() * step
	along_x = (sample_at(samples, i + reach, k) - sample_at(samples, i - reach, k)) / span
	along_z = (sample_at(samples, i, k + reach) - sample_at(samples, i, k - reach)) / span
	pack_slope(along_x).bitwise_or(pack_slope(along_z).shl_wrap(16))
}

two_words : List(U8), U32, U32 -> List(U8)
two_words = |l, a, b| a.to_u64().bitwise_or(b.to_u64().shl_wrap(32)).append_le_bytes_to(l, 8) ?? crash "terrain: 8 bytes of two words"

put_vertex : List(U8), List(F32), U64, U64, U32, U32, F32 -> List(U8)
put_vertex = |mesh, samples, i, k, skirt, material, step| {
	at_i = i.to_i64_wrap()
	at_k = k.to_i64_wrap()
	word = i.to_u32_wrap()
		.bitwise_or(k.to_u32_wrap().shl_wrap(6))
		.bitwise_or(skirt.shl_wrap(12))
		.bitwise_or(material.shl_wrap(16))
	two_words(
		two_words(mesh, word, sample_at(samples, at_i, at_k).to_bits()),
		slope_word(samples, at_i, at_k, 1, step),
		slope_word(samples, at_i, at_k, 2, step),
	)
}

# Vertex n is (n % 33, n // 33).
put_grid : List(U8), List(F32), (U64, I64, I64, F32 -> U8), U64, I64, I64, I64, F32, U64 -> List(U8)
put_grid = |mesh, samples, material, seed, x, z, stride, step, n|
	if n == 33 * 33 {
		mesh
	} else {
		i = n % 33
		k = n // 33
		h = sample_at(samples, i.to_i64_wrap(), k.to_i64_wrap())
		look = material(seed, x + i.to_i64_wrap() * stride, z + k.to_i64_wrap() * stride, h)
		put_grid(put_vertex(mesh, samples, i, k, 0, look.to_u32(), step), samples, material, seed, x, z, stride, step, n + 1)
	}

# The number of the grid vertex above skirt vertex `n`: 33 for each edge, in the order north,
# east, south and west, along +x or +z.
rim : U64 -> U64
rim = |n| {
	j = n % 33
	match n // 33 {
		0 => j
		1 => j * 33 + 32
		2 => 32 * 33 + j
		_ => j * 33
	}
}

# A skirt vertex is its grid vertex with the skirt flag, which the shader moves down.
put_skirt : List(U8), U64 -> List(U8)
put_skirt = |mesh, n|
	if n == 132 {
		mesh
	} else {
		at = rim(n) * 16
		# All four words are bound first: a read in the arguments of an append copies the list.
		word = Lane.word_at(mesh, at).bitwise_or(0x1000)
		height = Lane.word_at(mesh, at + 4)
		fine = Lane.word_at(mesh, at + 8)
		coarse = Lane.word_at(mesh, at + 12)
		put_skirt(two_words(two_words(mesh, word, height), fine, coarse), n + 1)
	}

# The heights of the tile, then the lowest and the highest of them.
put_heights : List(U8), List(F32), U64, F32, F32 -> List(U8)
put_heights = |data, samples, n, low, high|
	if n == 33 * 33 {
		two_words(data, low.to_bits(), high.to_bits())
	} else {
		h = sample_at(samples, (n % 33).to_i64_wrap(), (n // 33).to_i64_wrap())
		put_heights(h.to_bits().to_u64().append_le_bytes_to(data, 4) ?? crash "terrain: 4 bytes of a height", samples, n + 1, low.min(h), high.max(h))
	}

# ---------------------------------------------------------------- the pipelines

index_count : U32
index_count = 6912

# The indices of the grid, without the skirt.
grid_indices : U32
grid_indices = 6144

material_block : U64
material_block = 16 + 64 * 16

grid_indices_from : List(U16), U64 -> List(U16)
grid_indices_from = |list, n|
	if n == 32 * 32 {
		list
	} else {
		a = (n // 32 * 33 + n % 32).to_u16_wrap()
		(b, c, d) = (a + 1, a + 33, a + 34)
		grid_indices_from(list.append(a).append(c).append(b).append(d).append(b).append(c), n + 1)
	}

# Segment n of the rim is between the skirt vertices `at` and `at + 1` of one edge.
skirt_indices : List(U16), U64 -> List(U16)
skirt_indices = |list, n|
	if n == 4 * 32 {
		list
	} else {
		at = n // 32 * 33 + n % 32
		(a, b) = (rim(at).to_u16_wrap(), rim(at + 1).to_u16_wrap())
		(low_a, low_b) = ((33 * 33 + at).to_u16_wrap(), (33 * 33 + at + 1).to_u16_wrap())
		skirt_indices(list.append(a).append(b).append(low_a).append(b).append(low_b).append(low_a), n + 1)
	}

index_bytes : List(U16) -> List(U8)
index_bytes = |list| list.fold(List.with_capacity(list.len() * 2), |b, n| b.append(n.to_u8_wrap()).append(n.shr_zf_wrap(8).to_u8_wrap()))

material_bytes : Terrain.Config -> List(U8)
material_bytes = |conf| {
	haze = conf.?haze ?? { near: 0, far: 0, colour: 0 }
	head = two_words(two_words(List.with_capacity(material_block), (conf.edge / 32).to_bits(), haze.near.to_bits()), haze.far.to_bits(), haze.colour)
	head_and_materials = conf.materials.fold(head, |b, m| two_words(two_words(b, m.colour, m.rough.to_bits()), 0, 0))
	zeros_to(head_and_materials, material_block)
}

zeros_to : List(U8), U64 -> List(U8)
zeros_to = |l, len| if (l.len() >= len) l else zeros_to(l.append(0), len)

shape_of : Stage.Fit, Str -> Gfx.Shape
shape_of = |fit, fragment| {
	contract: 1,
	source: Str.concat(fit.prelude, tile_source),
	vertex: "terrain_vertex",
	fragment,
	buffers: [],
	groups: [
		fit.group0,
		[{ binding: 0, stages: BothStages, kind: Uniform({ size: material_block.to_u32_wrap(), dynamic: Bool.False }) }],
		fit.records,
		[{ binding: 0, stages: VertexStage, kind: Storage({ stride: 16 }) }],
	],
	topology: Triangles,
	# A skirt is seen from either side.
	cull: None,
	depth: fit.depth,
	color_targets: fit.color_targets,
	samples: fit.samples,
	bias: fit.bias,
}

# ---------------------------------------------------------------- the frame

no_handles : Terrain.Handles
no_handles = { casters: 0, lit: 0, vertices: 0, indices: 0, materials: 0, mesh: 0, records: 0 }

place : Terrain.Handles, U32 -> { buffer : U64, offset : U64 }
place = |handles, slot| { buffer: handles.vertices, offset: slot.to_u64() * Terrain.mesh_bytes.to_u64() }

table_size : U64, U64 -> U64
table_size = |slots, size| if (size >= 2 * slots) size else table_size(slots, size * 2)

clear_from : List(U64), U64 -> List(U64)
clear_from = |table, i| if (i == table.len()) table else clear_from(table.set(i, 0) ?? [], i + 1)

home : List(U64), U64 -> U64
home = |table, key| key.times_wrap(0x9E37_79B9_7F4A_7C15).shr_zf_wrap(32).bitwise_and(table.len() - 1)

# Put a key that is not in the table. The caller binds `home` first, or the call copies it.
insert : List(U64), U64, U64 -> List(U64)
insert = |table, key, at|
	if (table.get(at) ?? 0) == 0 {
		table.set(at, key) ?? []
	} else {
		insert(table, key, (at + 1).bitwise_and(table.len() - 1))
	}

remember : List(U64), U64 -> List(U64)
remember = |table, key| {
	at = home(table, key)
	insert(table, key, at)
}

listed : List(U64), U64, U64 -> Bool
listed = |table, key, at| {
	entry = table.get(at) ?? 0
	if entry == 0 {
		False
	} else if entry == key {
		True
	} else {
		listed(table, key, (at + 1).bitwise_and(table.len() - 1))
	}
}

# How many levels coarser the shown tile over the neighbour (dx, dz) of `cell` is, 0 when it is
# not coarser or there is none. A finer neighbour fits itself to this tile.
coarser_at : List(U64), Grid.Cell, I32, I32, U32 -> U32
coarser_at = |table, cell, dx, dz, levels| {
	beside = { ..cell, x: cell.x + dx, z: cell.z + dz }
	coarser_from(table, beside, 0, levels)
}

coarser_from : List(U64), Grid.Cell, U32, U32 -> U32
coarser_from = |table, cell, up, levels|
	if up > levels or cell.level > 15 {
		0
	} else {
		key = Grid.key(cell) + 1
		if listed(table, key, home(table, key)) up else coarser_from(table, Grid.parent(cell), up + 1, levels)
	}

# Whether no shown tile of the level of `cell` is beside it.
alone : List(U64), Grid.Cell, I32, I32 -> U32
alone = |table, cell, dx, dz| {
	key = Grid.key({ ..cell, x: cell.x + dx, z: cell.z + dz }) + 1
	if (listed(table, key, home(table, key))) 0 else 1
}

# The `w` word of a tile record. 3 bits for each edge (west, east, north, south) and then each
# corner (north west, north east, south west, south east): how many levels coarser the tiles
# there are, where a corner takes the coarsest of the three that touch it, and 5 levels make a
# whole edge one line. Then a bit for each edge that hangs a skirt (north, east, south, west).
borders : List(U64), Grid.Cell -> U32
borders = |table, cell| {
	at = |dx, dz| coarser_at(table, cell, dx, dz, 5)
	(west, east, north, south) = (at(-1, 0), at(1, 0), at(0, -1), at(0, 1))
	skirts = alone(table, cell, 0, -1)
		.bitwise_or(alone(table, cell, 1, 0).shl_wrap(1))
		.bitwise_or(alone(table, cell, 0, 1).shl_wrap(2))
		.bitwise_or(alone(table, cell, -1, 0).shl_wrap(3))
	north_west = west.max(north).max(at(-1, -1))
	north_east = east.max(north).max(at(1, -1))
	south_west = west.max(south).max(at(-1, 1))
	south_east = east.max(south).max(at(1, 1))
	west
		.bitwise_or(east.shl_wrap(3))
		.bitwise_or(north.shl_wrap(6))
		.bitwise_or(south.shl_wrap(9))
		.bitwise_or(north_west.shl_wrap(12))
		.bitwise_or(north_east.shl_wrap(15))
		.bitwise_or(south_west.shl_wrap(18))
		.bitwise_or(south_east.shl_wrap(21))
		.bitwise_or(skirts.shl_wrap(24))
}

# Whether a tile is in the picture (`Seen`), or is out of it and near enough to cast a shadow
# into it (`CastersOnly`).
wanted : Stage.View, Cells, Terrain.Tile, F32, [Seen, CastersOnly] -> Bool
wanted = |view, cells, { cell, slot: _ }, edge, which| {
	size = edge * Grid.pow2(cell.level).to_f32()
	low = F32.from_bits(cells.word(cell, 1089) ?? 0)
	high = F32.from_bits(cells.word(cell, 1090) ?? 0)
	half = size * 0.5
	# Half the height of the box, with the skirt.
	tall = (high - low) * 0.5 + size / 32
	centre = { x: cell.x.to_f32() * size + half, y: (low + high) * 0.5 - size / 64, z: cell.z.to_f32() * size + half }
	radius = Math.sqrt(2 * half * half + tall * tall)
	seen = Stage.sees(view, centre, radius)
	match which {
		Seen => seen
		CastersOnly => !seen and view.shadow_far > 0 and Vec3.length(Vec3.sub(centre, view.eye)) - radius < 2 * view.shadow_far
	}
}

# A record of 16 bytes for each wanted tile: the sample of its corner, its slot and level, and
# the word of `borders`.
put_tiles : Stage.Bytes, List(Terrain.Tile), List(U64), Stage.View, Cells, F32, [Seen, CastersOnly], U64 -> Stage.Bytes
put_tiles = |b, tiles, table, view, cells, edge, which, n|
	match tiles.get(n) {
		Ok(tile) => {
			next = if wanted(view, cells, tile, edge, which) {
				{ cell, slot } = tile
				samples = 32 * Grid.pow2(cell.level)
				b
					.two((cell.x * samples).to_u32_wrap(), (cell.z * samples).to_u32_wrap())
					.two(slot.bitwise_or(cell.level.shl_wrap(16)), borders(table, cell))
			} else {
				b
			}
			put_tiles(next, tiles, table, view, cells, edge, which, n + 1)
		}
		Err(_) => b
	}

draw_tiles : Stage, Stage.Phase, U64, Terrain.Handles, U32, U32, U32 -> Stage
draw_tiles = |stage, phase, pipeline, handles, count, first, instances|
	stage.draw(
		phase,
		|d| d
			.pipeline(pipeline)
			.group(1, handles.materials)
			.group(2, handles.records)
			.group(3, handles.mesh)
			.indices({ buffer: handles.indices, offset: 0 }, Index16)
			.draw_indexed({ indices: count, instances, first_index: 0, base_vertex: 0, first_instance: first }),
	)

# ------------------------------------------------------------ tests

# Hills with a height at each sample that is not a plane in any square.
hills : U64, I64, I64 -> F32
hills = |seed, x, z| {
	wave = Math.sin(x.to_f32() * 0.21) * Math.cos(z.to_f32() * 0.17) * 6
	ripple = ((x * 7 + z * 13 + seed.to_i64_wrap()) % 11).to_f32() * 0.15
	wave + ripple
}

bands : U64, I64, I64, F32 -> U8
bands = |_, x, _, height| if (height > 2) 2 else (x.bitwise_and(1)).to_u8_wrap()

greens : Terrain.Config
greens = { edge: 32, slots: 8, materials: [{ colour: 0xFF30A040, rough: 1 }, { colour: 0xFF308040, rough: 0.9 }, { colour: 0xFFB0B0B0, rough: 0.5 }] }

maker : Lane.Maker(Terrain.Scratch)
maker = Terrain.tile({ edge: 32, height: hills, material: bands })

answer_of : Grid.Cell -> List(U8)
answer_of = |cell| Lane.new(Terrain.scratch, maker).step(Lane.write_job([], { cell, seed: 3 })).1

part : List(U8), Lane.Span -> List(U8)
part = |bytes, span| bytes.sublist({ start: span.at, len: span.len.to_u64() })

tile_of : Grid.Cell -> { data : List(U8), mesh : List(U8) }
tile_of = |cell| {
	bytes = answer_of(cell)
	match Lane.sections(bytes.len(), 0, bytes, Lane.word_at) {
		Ok(s) => { data: part(bytes, s.data), mesh: part(bytes, s.mesh) }
		Err(_) => crash "terrain: a bad answer"
	}
}

# What the vertex shader makes of one vertex: the twin of `terrain_vertex` in terrain.wgsl.
Placed : { x : F32, y : F32, z : F32, slope : { x : F32, z : F32 } }

unpack : U32 -> F32
unpack = |bits| {
	e = bits.to_u16_wrap().to_i16_wrap().to_f32() / 32767
	e / (1 - e.abs().min(0.9999))
}

own : List(U8), U64, U64, Bool -> { y : F32, slope : { x : F32, z : F32 } }
own = |mesh, i, k, coarse| {
	at = (k * 33 + i) * 16
	word = Lane.word_at(mesh, at + (if (coarse) 12 else 8))
	{ y: F32.from_bits(Lane.word_at(mesh, at + 4)), slope: { x: unpack(word), z: unpack(word.shr_zf_wrap(16)) } }
}

placed : List(U8), Grid.Cell, U32, U64 -> Placed
placed = |mesh, cell, edges, index| {
	word = Lane.word_at(mesh, index * 16)
	i = word.bitwise_and(63).to_u64()
	k = word.shr_zf_wrap(6).bitwise_and(63).to_u64()
	(west, east, north, south) = (i == 0, i == 32, k == 0, k == 32)
	level_of = |shift| edges.shr_zf_wrap(shift).bitwise_and(7)
	got = if (west or east) and (north or south) {
		which = (if (east) 1.U8 else 0) + (if (south) 2 else 0)
		own(mesh, i, k, level_of(12 + 3 * which) != 0)
	} else {
		coarser = if (west) level_of(0) else if (east) level_of(3) else if (north) level_of(6) else if (south) level_of(9) else 0
		if coarser == 0 {
			own(mesh, i, k, Bool.False)
		} else {
			across = west or east
			along = if (across) k else i
			step = 1.U64.shl_wrap(coarser.to_u8_wrap())
			low = along - along % step
			high = (low + step).min(32)
			f = (along - low).to_f32() / step.to_f32()
			a = own(mesh, if (across) i else low, if (across) low else k, Bool.True)
			b = own(mesh, if (across) i else high, if (across) high else k, Bool.True)
			mix = |p, q| p * (1 - f) + q * f
			{ y: mix(a.y, b.y), slope: { x: mix(a.slope.x, b.slope.x), z: mix(a.slope.z, b.slope.z) } }
		}
	}
	stride = Grid.pow2(cell.level)
	drop = if word.shr_zf_wrap(12).bitwise_and(1) == 1 {
		# Skirt vertices are in the order north, east, south, west, 33 for each.
		edge = ((index - 1089) // 33).to_u8_wrap()
		edges.shr_zf_wrap(24 + edge).bitwise_and(1).to_f32() * stride.to_f32()
	} else {
		0
	}
	{
		x: (cell.x * 32 * stride + i.to_i32_wrap() * stride).to_f32(),
		y: got.y - drop,
		z: (cell.z * 32 * stride + k.to_i32_wrap() * stride).to_f32(),
		slope: got.slope,
	}
}

# The height of the triangle (a, b, c) at (x, z), when (x, z) is in it.
height_in : (F32, F32), Vec3.Vec3, Vec3.Vec3, Vec3.Vec3 -> Try(F32, [Outside])
height_in = |(x, z), a, b, c| {
	area = (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)
	s = ((x - a.x) * (c.z - a.z) - (c.x - a.x) * (z - a.z)) / area
	t = ((b.x - a.x) * (z - a.z) - (x - a.x) * (b.z - a.z)) / area
	if s >= -0.001 and t >= -0.001 and s + t <= 1.001 {
		Ok(a.y + (b.y - a.y) * s + (c.y - a.y) * t)
	} else {
		Err(Outside)
	}
}

# The height that the triangles of the index list draw at (x, z), in the space of the world.
drawn_height : List(U8), Grid.Cell, (F32, F32), U64 -> Try(F32, [Outside])
drawn_height = |mesh, cell, point, n|
	if n >= grid_indices.to_u64() {
		Err(Outside)
	} else {
		corner = |j| {
			p = placed(mesh, cell, 0, (Terrain.indices.get(n + j) ?? 0).to_u64())
			{ x: p.x, y: p.y, z: p.z }
		}
		match height_in(point, corner(0), corner(1), corner(2)) {
			Ok(y) => Ok(y)
			Err(_) => drawn_height(mesh, cell, point, n + 3)
		}
	}

# The height of the collider of `phys` at (x, z) from the corner of the tile.
collider_height : Mesh.Table, Phys.Geometry, (F32, F32), F32 -> Try(F32, [Outside])
collider_height = |table, handle, (x, z), spacing|
	match Mesh.get(table, Loaded(handle)) {
		Grid(grid) => {
			i = (x / spacing).floor_to_i32_try().map_ok(|n| n.to_u64_wrap()) ?? 0
			k = (z / spacing).floor_to_i32_try().map_ok(|n| n.to_u64_wrap()) ?? 0
			(first, second) = Mesh.square(grid, i, k)
			match height_in((x, z), first.tri.a, first.tri.b, first.tri.c) {
				Ok(y) => Ok(y)
				Err(_) => height_in((x, z), second.tri.a, second.tri.b, second.tri.c)
			}
		}
		_ => Err(Outside)
	}

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.001

# Points inside squares, away from the lines, on both sides of the diagonal, from the corner of
# a tile. The corner and the inner squares are there.
inside : List((F32, F32))
inside = [
	(0.2, 0.3), (0.8, 0.9), (0.9, 0.2), (31.3, 31.9), (31.6, 0.1), (0.3, 31.6),
	(5.25, 7.5), (5.75, 7.75), (17.5, 2.6), (17.4, 2.4), (12.01, 20.98), (12.99, 20.02),
]

# The drawn height is the height of the collider and of `height_at`, at points inside squares.
expect {
	cell = { x: -2, y: 0, z: 3, level: 0 }
	{ data, mesh } = tile_of(cell)
	terrain = Terrain.new(greens)
	grid = match terrain.collider(data) {
		Heights(h) => h
		Triangles(_) => crash "terrain: not a grid"
	}
	handle = Phys.Geometry.make(0, 0)
	table = Mesh.load(Mesh.sized(Mesh.table([]), 1), handle, Heights({ side: grid.side, step: grid.step }), grid.data, 0, grid.data.len())
	cells = loaded([cell])
	(cx, cz) = (-64, 96)
	inside.all(
		|(u, v)| {
			shown = drawn_height(mesh, cell, (cx + u, cz + v), 0) ?? 1000
			solid = collider_height(table, handle, (u, v), grid.step) ?? 2000
			read = Terrain.height_at(cells, 32, cx + u, cz + v) ?? 3000
			near(shown, solid) and near(shown, read)
		},
	)
}

# The test above can tell the other diagonal apart.
expect {
	at = |i, k| hills(3, -64 + i, 96 + k)
	other = (at(0, 0) + at(1, 1)) * 0.5
	ours = (at(1, 0) + at(0, 1)) * 0.5
	(other - ours).abs() > 0.01
}

# A cell that is not here has no height.
expect Terrain.height_at(loaded([]), 32, 1, 1) == Err(Pending)

# A cache of level 0 to 2 around the origin, with the given cells in it.
cache : U32 -> Cells
cache = |capacity|
	match Cells.new({ dims: Flat, edge: 32, radii: [40, 80], keep: 1, capacity, in_flight: 8, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes: [], only: All }) {
		Ok(c) => c
		Err(Refused(why)) => crash "refused: ${Str.join_with(why, ", ")}"
	}

# A zone with no cells, so the camera alone says what is wanted.
idle : Zone
idle = Zone.new({ edge: 32, radius: 1, keep: 1, delay: 1, per_step: 8, window: 4 })

load_all : Cells -> Cells
load_all = |cells|
	match cells.next() {
		(after, Want(want)) => load_all(after.deliver(want.stamp, answer_of(want.cell)))
		(after, Nothing) => after
	}

# The cache with the camera over the first of the cells, with all that its radii want.
loaded : List(Grid.Cell) -> Cells
loaded = |wanted_cells|
	match wanted_cells.first() {
		Ok(c) => load_all(cache(64).look({ x: c.x.to_f32() * 32 + 16, y: 0, z: c.z.to_f32() * 32 + 16 }, idle, 0))
		Err(_) => cache(64)
	}

# The tables of shown tiles, for `borders`.
table_of : List(Grid.Cell) -> List(U64)
table_of = |cells| cells.fold(List.repeat(0, 64), |t, c| remember(t, Grid.key(c) + 1))

skirts_of : U32 -> U32
skirts_of = |w| w.shr_zf_wrap(24)

edge_levels : U32 -> List(U32)
edge_levels = |w| [0, 3, 6, 9, 12, 15, 18, 21].map(|shift| w.shr_zf_wrap(shift).bitwise_and(7))

# A tile with a coarser tile to its west and one two levels coarser to its south, and a tile
# with a coarser one that only touches its south east corner.
expect {
	cell = { x: 4, y: 0, z: 3, level: 0 }
	table = table_of([cell, { x: 1, y: 0, z: 1, level: 1 }, { x: 1, y: 0, z: 1, level: 2 }, { x: 5, y: 0, z: 3, level: 0 }])
	corner_cell = { x: 3, y: 0, z: 3, level: 0 }
	edge_levels(borders(table, cell)) == [1, 0, 0, 2, 1, 0, 2, 2] and edge_levels(borders(table_of([corner_cell, { x: 1, y: 0, z: 1, level: 2 }]), corner_cell)) == [0, 0, 0, 0, 0, 0, 0, 2]
}

# A finer neighbour, and one of the same level, give no change.
expect {
	cell = { x: 2, y: 0, z: 1, level: 1 }
	w = borders(table_of([cell, { x: 3, y: 0, z: 2, level: 0 }, { x: 3, y: 0, z: 1, level: 1 }]), cell)
	# No skirt to the east, where the neighbour has the same level.
	edge_levels(w) == [0, 0, 0, 0, 0, 0, 0, 0] and skirts_of(w) == 13
}

# The border vertices of the fine tile, as (position along the border, height, slope).
border_of : List(U8), Grid.Cell, U32, (Placed -> F32), (Placed -> Bool) -> List(Placed)
border_of = |mesh, cell, edges, along, on_border|
	List.repeat(0, 33 * 33).map_with_index(|_, n| placed(mesh, cell, edges, n)).keep_if(on_border).sort_with(|a, b| if (along(a) < along(b)) Before else if (along(a) > along(b)) After else Same)

# The value on the polyline through the border vertices of the coarse tile.
on_line : List(Placed), (Placed -> F32), F32, (Placed -> F32), U64 -> Try(F32, [Outside])
on_line = |line, along, at, value, n|
	match (line.get(n), line.get(n + 1)) {
		(Ok(a), Ok(b)) =>
			if at >= along(a) and at <= along(b) {
				f = (at - along(a)) / (along(b) - along(a))
				Ok(value(a) * (1 - f) + value(b) * f)
			} else {
				on_line(line, along, at, value, n + 1)
			}
		_ => Err(Outside)
	}

# Every border vertex of `fine` is on the border of `coarse`, with the same slope. `side`:
# where `coarse` is, seen from `fine`.
joins : Grid.Cell, Grid.Cell, [West, East, North, South], Bool -> Bool
joins = |fine, coarse, side, same_slope| {
	edges = borders(table_of([fine, coarse]), fine)
	fine_size = (32 * Grid.pow2(fine.level)).to_f32()
	left = (fine.x * 32 * Grid.pow2(fine.level)).to_f32()
	top = (fine.z * 32 * Grid.pow2(fine.level)).to_f32()
	(line_at, across, along) = match side {
		West => (left, |p| p.x, |p| p.z)
		East => (left + fine_size, |p| p.x, |p| p.z)
		North => (top, |p| p.z, |p| p.x)
		South => (top + fine_size, |p| p.z, |p| p.x)
	}
	on_border = |p| across(p) == line_at
	mine = border_of(tile_of(fine).mesh, fine, edges, along, on_border)
	theirs = border_of(tile_of(coarse).mesh, coarse, 0, along, on_border)
	mine.len() == 33 and theirs.len() == 33 and mine.all(
		|p| {
			value = |read| near(on_line(theirs, along, along(p), read, 0) ?? 1000, read(p))
			value(|q| q.y) and (!same_slope or (value(|q| q.slope.x) and value(|q| q.slope.z)))
		},
	)
}

fine_tile : Grid.Cell
fine_tile = { x: 2, y: 0, z: -4, level: 0 }

# Neighbours one level apart have no gap and the same slopes, on each side.
expect joins(fine_tile, { x: 0, y: 0, z: -2, level: 1 }, West, Bool.True)

expect joins({ ..fine_tile, x: 3 }, { x: 2, y: 0, z: -2, level: 1 }, East, Bool.True)

expect joins(fine_tile, { x: 1, y: 0, z: -3, level: 1 }, North, Bool.True)

expect joins({ ..fine_tile, z: -3 }, { x: 1, y: 0, z: -1, level: 1 }, South, Bool.True)

# Two and three levels apart there is no gap either.
expect joins({ x: 4, y: 0, z: 1, level: 0 }, { x: 0, y: 0, z: 0, level: 2 }, West, Bool.False)

expect joins({ x: 8, y: 0, z: 5, level: 0 }, { x: 0, y: 0, z: 0, level: 3 }, West, Bool.False)

# Without the change at the border there is a gap, so the tests above can fail.
expect {
	fine = tile_of(fine_tile).mesh
	a = placed(fine, fine_tile, 0, 33 * 1)
	b = placed(fine, fine_tile, 1, 33 * 1)
	(a.y - b.y).abs() > 0.01
}

# The skirt is the rim of the grid. It hangs one square down from the edges whose bit is set,
# and from no other.
expect {
	cell = { x: 0, y: 0, z: 0, level: 2 }
	mesh = tile_of(cell).mesh
	# North and east only.
	edges = 0.U32.bitwise_or(3.U32.shl_wrap(24))
	mesh.len() == 19536 and List.repeat(0, 132).map_with_index(|_, n| n).all(
		|n| {
			top = placed(mesh, cell, edges, rim(n))
			low = placed(mesh, cell, edges, 1089 + n)
			down = if (n // 33 == 0 or n // 33 == 1) 4 else 0
			# Edge n // 33 is at the north, east, south or west side of the tile of 128.
			on_side = match n // 33 {
				0 => low.z == 0
				1 => low.x == 128
				2 => low.z == 128
				_ => low.x == 0
			}
			on_side and low.x == top.x and low.z == top.z and near(low.y, top.y - down)
		},
	)
}

expect Terrain.indices.len() == 6912 and Terrain.indices.all(|i| i < 1221)

# The uniform block starts with the spacing of the samples and the haze, and the materials follow.
# With no haze its end is 0, which turns it off in terrain.wgsl.
expect {
	word = |l, i| Lane.word_at(l, 4 * i)
	conf : Terrain.Config
	conf = { edge: 64, slots: 1, materials: [{ colour: 0x0102_0304, rough: 0.5 }] }
	plain = material_bytes(conf)
	hazy = material_bytes({ ..conf, haze: { near: 100, far: 900, colour: 0xFFE0_C29E } })
	words = |l| [0, 1, 2, 3, 4, 5].map(|i| word(l, i))
	bits : F32 -> U32
	bits = |v| v.to_bits()
	words(plain) == [bits(2), 0, 0, 0, 0x0102_0304, bits(0.5)]
		and words(hazy) == [bits(2), bits(100), bits(900), 0xFFE0_C29E, 0x0102_0304, bits(0.5)] and hazy.len() == material_block
}

# The data of a tile is its heights and their range.
expect {
	data = tile_of({ x: 1, y: 0, z: 1, level: 0 }).data
	heights = List.repeat(0, 1089).map_with_index(|_, n| F32.from_bits(Lane.word_at(data, n * 4)))
	data.len() == 4364 and heights.all(|h| h >= F32.from_bits(Lane.word_at(data, 4356)) and h <= F32.from_bits(Lane.word_at(data, 4360))) and Lane.word_at(data, 0) == hills(3, 32, 32).to_bits()
}

# ---- upload and draw

lit_config : Stage.Config
lit_config = Stage.light_solid

fake_made : Gfx.Made
fake_made = { pipelines: [101, 102], buffers: [201, 202, 203], textures: [], samplers: [], groups: [301, 302] }

fake_parts : Stage.Parts
fake_parts = { ..Stage.no_parts, records: 9, frame: 6, view_group: 7, lit_group: 8 }

# The records of a command list, each with its header.
commands : List(U8), U64, List(List(U32)) -> List(List(U32))
commands = |list, at, found|
	if at >= list.len() {
		found
	} else {
		head = Lane.word_at(list, at)
		(op, words) = if (head < 65536) (head, Lane.word_at(list, at + 4)) else (head.bitwise_and(0xFFFF), head.shr_zf_wrap(16))
		record = List.repeat(0, words.to_u64()).map_with_index(|_, n| if (n == 0) op else Lane.word_at(list, at + 4 * n))
		commands(list, at + 4 * words.to_u64(), found.append(record))
	}

# A camera above the origin that looks along +x.
ahead : Stage.Eye
ahead = Deep(Camera.look_at({ x: 16, y: 40, z: 16 }, { x: 100, y: 0, z: 16 }))

drawn : Stage.Eye -> List(List(U32))
drawn = |eye| {
	cells = loaded([{ x: 0, y: 0, z: 0, level: 0 }])
	conf = { ..greens, slots: 64 }
	terrain = Terrain.new(conf).install(fake_made, fake_parts)
	stage = Stage.new(lit_config).install(fake_parts).turn().begin(eye, { width: 640, height: 480, scale: 1 })
		.light(Sun({ toward: { x: 0, y: 1, z: 0 }, colour: { x: 1, y: 1, z: 1 }, casts: Bool.True }))
	(_, after) = terrain.draw(stage, cells)
	commands(after.finish().commands(), 4, [])
}

# One indexed draw for each of the 2 cascades and one for the picture, with the tiles as instances.
# Tiles out of the picture cast shadows and are not in the picture.
expect {
	list = drawn(ahead)
	cells = loaded([{ x: 0, y: 0, z: 0, level: 0 }])
	shown = cells.fold_shown(0.U32, |n, _, _| n + 1)
	match list.keep_if(|r| r.first() == Ok(0x108)) {
		[[_, cast_indices, cast_count, _, _, cast_first], _, [_, seen_indices, seen_count, _, _, seen_first]] =>
			cast_indices == 6144 and seen_indices == 6912 and cast_count == shown and seen_count > 0 and seen_count < shown and seen_first == cast_first
		_ => False
	}
}

# Nothing is drawn before `install`, and the kit of `Flat` is empty.
expect {
	stage = Stage.new(lit_config).install(fake_parts).turn().begin(ahead, { width: 640, height: 480, scale: 1 })
	(_, after) = Terrain.new(greens).draw(stage, loaded([{ x: 0, y: 0, z: 0, level: 0 }]))
	after.stats().items == 0 and Terrain.kit(Stage.flat, greens).shapes.is_empty()
}

expect {
	kit = Terrain.kit(lit_config, greens)
	sizes = kit.buffers.map(|b| if (b.data.is_empty()) b.size else b.data.len())
	sizes == [8 * 19536, 13824, 1040] and kit.shapes.map(|s| s.fragment) == ["", "terrain_fragment"] and kit.groups.len() == 2
}

TestMail := { bytes : List(U8) }.{
	append_to : TestMail, U64, U32, List(U8) -> List(U8)
	append_to = |mail, at, count, list| list.concat(mail.bytes.sublist({ start: at, len: count.to_u64() }))
}

# The mesh goes from the mail, or from an answer, to the place of its slot, as one write.
expect {
	cell = { x: 0, y: 0, z: 0, level: 0 }
	answer = answer_of(cell)
	mesh = tile_of(cell).mesh
	terrain = Terrain.new(greens).install(fake_made, fake_parts)
	stage = Stage.new(lit_config).install(fake_parts).turn()
	piece = { cell, slot: 2, mesh: { at: 4404, len: 19536 }, solid: { at: 0, len: 0 } }
	mail = TestMail.{ bytes: answer }
	written = |s| commands(s.finish().commands(), 4, []).keep_if(|r| r.first() == Ok(0x201)).map(|r| (r.get(2) ?? 0, r.get(3) ?? 0, r.get(5) ?? 0, r.len()))
	wanted_write = [(201.U32, 2 * 19536.U32, 19536.U32, 6 + 4884.U64)]
	sent = terrain.upload(stage, piece, mail).finish().commands()
	written(terrain.upload(stage, piece, mail)) == wanted_write
		and written(terrain.upload_answer(stage, 2, answer)) == wanted_write
		and sent.sublist({ start: sent.len() - 19536, len: 19536 }) == mesh
		and written(terrain.upload(stage, { ..piece, slot: 8 }, mail)) == []
		and written(Terrain.new(greens).upload(stage, piece, mail)) == []
}
