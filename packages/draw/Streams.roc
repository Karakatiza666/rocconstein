import Models
import assets.Library
import assets.Look
import gpu.Gfx
import math.Vec3
import stage.Stage

## Draws from buffers that a compute kernel writes. No position comes back to the CPU.
##
## | Function | The kernel writes | Group 2 of the draw |
## | --- | --- | --- |
## | `stream` | records of any layout, one instance each | `Storage` with stride 4 |
## | `listed` | 48-byte records, a list of the visible ones, and the arguments of the draw | `Storage` with stride 16 |
## | `mesh` | the vertices of one mesh, such as a cloth | `Storage` with stride 4, and group 3 for the normals |
##
## Each draw is in the main picture, and also in the shadows with `casts`. A pass in `Flat`
## draws nothing. The README has a recipe for a package with kernels.
Streams :: [].{

	Handles : { stream : Models.Pair, mesh : Models.Pair }

	## Handles before the load. Nothing is drawn with them.
	no_handles : Streams.Handles
	no_handles = { stream: no_pair, mesh: no_pair }

	## Where a record of `stride` bytes has its position and its rotation (a quaternion x, y, z,
	## w), in bytes. A position is three floats, or two in the plane z = 0 (`Xy`) or on the
	## ground y = 0 (`Xz`). All numbers are multiples of 4 and less than 1,020.
	## `Below({ offset, limit })` draws only the records whose `U32` at `offset` is less than
	## `limit`.
	Layout : {
		stride : U32,
		position : [Xyz(U32), Xy(U32), Xz(U32)],
		rotation : [NoRotation, Quat(U32)],
		only : [All, Below({ offset : U32, limit : U32 })],
	}

	## `count` records from byte `offset` of the buffer of `group` (`stream_group`). `look` gives
	## the model, the colour and the sizes of all of them. `origin` is the place in the world of
	## their point (0, 0, 0). Without `origin`, the records have positions in the world.
	Records : {
		group : U64,
		offset : U64,
		count : U32,
		layout : Streams.Layout,
		look : Look,
		casts : Bool,
		origin ?: Vec3.Vec3,
	}

	## The pipelines of `stream` and `mesh`. `listed` uses those of `Models`.
	kit : Stage.Config -> Gfx.Kit
	kit = |config|
		if config.picture == Flat {
			Gfx.no_kit
		} else {
			flow = {
				stride: 0,
				step: PerInstance,
				attributes: [
					{ location: 5, format: F32x3, offset: 0 },
					{ location: 6, format: U32, offset: 12 },
					{ location: 7, format: U32, offset: 16 },
					{ location: 8, format: U32, offset: 20 },
					{ location: 9, format: U32, offset: 24 },
					{ location: 10, format: U32, offset: 28 },
					{ location: 11, format: F32x3, offset: 32 },
				],
			}
			words = [{ binding: 0, stages: VertexStage, kind: Storage({ stride: 4 }) }]
			pair = |vertex, cull, buffers, own| {
				shape = |phase, fragment| {
					base = Models.shape(config, phase, Replace, { vertex, fragment, cull, buffers })
					{ ..base, groups: base.groups.take_first(2).concat(own) }
				}
				[shape(Opaque, "fragment"), shape(Casters, "")]
			}
			{
				..Gfx.no_kit,
				shapes: pair("vertex_flow", Back, [Models.mesh_buffer(20), flow], [words]).concat(pair("vertex_cloth", None, [flow], [words, words])),
			}
		}

	handles : Gfx.Made -> Streams.Handles
	handles = |made| {
		at = |i| made.pipelines.get(i) ?? 0
		{ stream: { main: at(0), cast: at(1) }, mesh: { main: at(2), cast: at(3) } }
	}

	## The groups that `stream` and `mesh` need for a buffer with the usage `Storage`, as one
	## kit: group 2 of `stream`, or the groups 2 and 3 of `mesh`.
	stream_group : Stage.Config, U64 -> Gfx.Kit
	stream_group = |config, buffer| groups_of(config, 0, [(2, buffer)])

	mesh_groups : Stage.Config, { positions : U64, normals : U64 } -> Gfx.Kit
	mesh_groups = |config, b| groups_of(config, 2, [(2, b.positions), (3, b.normals)])

	## Group 2 of `listed` for a buffer of 48-byte records with the usage `Storage`.
	listed_group : Stage.Config, U64 -> Gfx.Kit
	listed_group = |config, buffer|
		if config.picture == Flat {
			Gfx.no_kit
		} else {
			shape = Models.shape(config, Opaque, Replace, { vertex: "vertex", fragment: "fragment", cull: Back, buffers: [Models.mesh_buffer(20), { stride: 4, step: PerInstance, attributes: [{ location: 4, format: U32, offset: 0 }] }] })
			{ ..Gfx.no_kit, shapes: [shape], groups: [{ shape: 0, group: 2, entries: [OldBuf(buffer)] }] }
		}

	## Draw the records of a buffer, at the finest level of their model, as an opaque one, and
	## without a skeleton.
	stream : Stage, Streams.Handles, Models.Handles, Library, Streams.Records -> Stage
	stream = |stage, set, models, library, s| {
		asked = library.row_of(s.look.model)
		rows = Library.models_of(library)
		skinned = match rows.get(asked.to_u64()) {
			Ok(r) => r.skinned
			Err(_) => Bool.False
		}
		number = if (skinned) 0 else asked
		match rows.get(number.to_u64()) {
			Ok(row) if row.live and s.count > 0 and !models.kinds.is_empty() and set.stream.main != 0 => {
				parts = Models.parts_of(row, number, s.look)
				(flat, ground) = (0x2_0000, 0x4_0000)
				(position, extra) = match s.layout.position {
					Xyz(at) => (at, parts.extra)
					Xy(at) => (at, parts.extra + flat)
					Xz(at) => (at, parts.extra + ground)
				}
				rotation = match s.layout.rotation {
					Quat(at) => at // 4
					NoRotation => absent
				}
				(member, limit) = match s.layout.only {
					Below(b) => (b.offset // 4, b.limit)
					All => (absent, 0)
				}
				fields = pack(s.layout.stride // 4, position // 4, rotation, member)
				(s1, room) = put_flow(stage, { scale: parts.scale, extra, colour: s.look.colour, first: words_of(s.offset), fields, other: limit, origin: s.?origin ?? Vec3.zero })
				sheet = if (row.sheet == 0xFFFF_FFFF) models.plain else models.sheets.get(row.sheet.to_u64()) ?? models.plain
				both(
					s1,
					room,
					s.casts,
					set.stream,
					|d|
						d
							.group(1, sheet)
							.group(2, s.group)
							.vertices(0, { buffer: models.vertices, offset: 0 })
							.vertices(1, { buffer: room.buffer, offset: room.offset })
							.indices({ buffer: models.indices, offset: 0 }, Index32)
							.draw_indexed({ indices: row.l0.count, instances: s.count, first_index: row.l0.first, base_vertex: row.base, first_instance: 0 }),
				)
			}
			_ => stage
		}
	}

	## Draw the instances that a list names, with the arguments that a kernel wrote.
	##
	## - `group` has the records (`Models.record`).
	## - `slots` is a list of `U32` with the usage `Vertex`: 1 + 3 * the number of a record.
	## - `args` is the place of the 5 words of an indexed draw, with the usage `Indirect`. The
	##   first instance must be 0. `Streams.mesh_of` gives the other numbers.
	##
	## All records of a list have the same model. A list that was culled for the picture lacks the
	## shadows of things outside of the picture.
	listed :
		Stage, Models.Handles, Library, { model : U32, group : U64, slots : { buffer : U64, offset : U64 }, args : { buffer : U64, offset : U64 }, casts : Bool } -> Stage
	listed = |stage, models, library, s|
		match Library.models_of(library).get(library.row_of(s.model).to_u64()) {
			Ok(row) if row.live and !models.kinds.is_empty() => {
				pairs = if (row.skinned) models.skinned_kinds else models.kinds
				# A blended model needs an order by distance, which a list does not have.
				kind = if (row.kind == 1) 1.U64 else 0
				both_of(
					stage,
					s.casts,
					pairs.get(kind) ?? no_pair,
					|d|
						d
							.group(1, if (row.sheet == 0xFFFF_FFFF) models.plain else models.sheets.get(row.sheet.to_u64()) ?? models.plain)
							.group(2, s.group)
							.group(3, models.posed)
							.vertices(0, { buffer: if (row.skinned) models.skinned else models.vertices, offset: 0 })
							.vertices(1, s.slots)
							.indices({ buffer: models.indices, offset: 0 }, Index32)
							.draw_indexed_indirect({ args: s.args.buffer, offset: s.args.offset }),
				)
			}
			_ => stage
		}

	## The arguments of an indexed draw for level `level` of a model, for the kernel that writes
	## `args`. A level that the model lacks is its coarsest one.
	mesh_of : Library, U32, U32 -> { index_count : U32, first_index : U32, base_vertex : I32 }
	mesh_of = |library, model, level|
		match Library.models_of(library).get(library.row_of(model).to_u64()) {
			Ok(row) => {
				range = match level.min(row.lods.max(1) - 1) {
					0 => row.l0
					1 => row.l1
					2 => row.l2
					_ => row.l3
				}
				{ index_count: range.count, first_index: range.first, base_vertex: row.base }
			}
			Err(_) => { index_count: 0, first_index: 0, base_vertex: 0 }
		}

	## Draw one mesh whose vertices a kernel writes, seen from both sides. Positions and normals
	## are three floats each, at byte `at` of records of `stride` bytes from byte `offset` of
	## their buffer. `groups` are those of `mesh_groups`. The front of a triangle turns
	## counterclockwise, seen from the side that its normals point to.
	mesh :
		Stage,
		Streams.Handles,
		Models.Handles,
		{
			groups : { positions : U64, normals : U64 },
			positions : { offset : U64, stride : U32, at : U32 },
			normals : { offset : U64, stride : U32, at : U32 },
			indices : { buffer : U64, format : [Index16, Index32], count : U32 },
			colour : U32,
			casts : Bool,
		} -> Stage
	mesh = |stage, set, models, s|
		if s.indices.count == 0 or models.kinds.is_empty() or set.mesh.main == 0 {
			stage
		} else {
			fields = pack(s.positions.stride // 4, s.positions.at // 4, s.normals.stride // 4, s.normals.at // 4)
			(s1, room) = put_flow(stage, { scale: { x: 1, y: 1, z: 1 }, extra: Models.no_material, colour: s.colour, first: words_of(s.positions.offset), fields, other: words_of(s.normals.offset), origin: Vec3.zero })
			both(
				s1,
				room,
				s.casts,
				set.mesh,
				|d|
					d
						.group(1, models.plain)
						.group(2, s.groups.positions)
						.group(3, s.groups.normals)
						.vertices(0, { buffer: room.buffer, offset: room.offset })
						.indices({ buffer: s.indices.buffer, offset: 0 }, s.indices.format)
						.draw_indexed({ indices: s.indices.count, instances: 1, first_index: 0, base_vertex: 0, first_instance: 0 }),
			)
		}
}

groups_of : Stage.Config, U64, List((U32, U64)) -> Gfx.Kit
groups_of = |config, shape, buffers| {
	made = Streams.kit(config)
	match made.shapes.get(shape) {
		Ok(s) => { ..Gfx.no_kit, shapes: [s], groups: buffers.map(|(group, buffer)| { shape: 0, group, entries: [OldBuf(buffer)] }) }
		Err(_) => Gfx.no_kit
	}
}

# The byte of a field that a layout does not have.
absent : U32
absent = 255

pack : U32, U32, U32, U32 -> U32
pack = |a, b, c, d| a + b.shl_wrap(8) + c.shl_wrap(16) + d.shl_wrap(24)

words_of : U64 -> U32
words_of = |bytes| (bytes // 4).to_u32_wrap()

# The 44 bytes of `Flow` in model.wgsl.
put_flow : Stage, { scale : { x : F32, y : F32, z : F32 }, extra : U32, colour : U32, first : U32, fields : U32, other : U32, origin : Vec3.Vec3 } -> (Stage, Stage.Room)
put_flow = |stage, f| stage.room(4, |b| b.f32(f.scale.x).f32(f.scale.y).f32(f.scale.z).u32(f.extra).two(f.colour, f.first).two(f.fields, f.other).f32(f.origin.x).f32(f.origin.y).f32(f.origin.z))

both : Stage, Stage.Room, Bool, Models.Pair, (Stage.Draws -> Stage.Draws) -> Stage
both = |stage, room, casts, pair, f| if (room.bytes == 0) stage else both_of(stage, casts, pair, f)

no_pair : Models.Pair
no_pair = { main: 0, cast: 0 }

both_of : Stage, Bool, Models.Pair, (Stage.Draws -> Stage.Draws) -> Stage
both_of = |stage, casts, pair, f| {
	s1 = stage.draw(Opaque, |d| f(d.pipeline(pair.main)))
	if (casts) s1.draw(Casters, |d| f(d.pipeline(pair.cast))) else s1
}

# ---- Tests

# The built-in models, where model 1 has a second level and textures of sheet 0, model 3 is a
# cutout and model 4 has a skeleton.
test_library : Library
test_library = {
	built = Models.built_in({})
	models = built.models.map_with_index(
		|row, i| match i {
			1 => { ..row, sheet: 0, material0: 7, base: 100, extent: 3, l2: { first: 0, count: 0 }, l3: { first: 0, count: 0 } }
			3 => { ..row, kind: 1 }
			4 => { ..row, skinned: Bool.True }
			_ => row
		},
	)
	Library.new(Library.defaults).builtin({ ..built, models })
}

test_models : Models.Handles
test_models = {
	vertices: 20,
	skinned: 21,
	indices: 22,
	materials: 23,
	joints: 27,
	keys: 28,
	poses: 29,
	pose: 70,
	posed: 52,
	sampler: 24,
	blank: 25,
	records: 26,
	kinds: [{ main: 30, cast: 31 }, { main: 32, cast: 33 }, { main: 34, cast: 31 }],
	skinned_kinds: [{ main: 40, cast: 41 }, { main: 42, cast: 43 }, { main: 44, cast: 41 }],
	plain: 50,
	sheets: [51],
}

test_set : Streams.Handles
test_set = { stream: { main: 60, cast: 61 }, mesh: { main: 62, cast: 63 } }

test_config : Stage.Config
test_config = { ..Stage.light_solid, frame_bytes: 8192, shadows: Cascades({ count: 1, size: 16, far: 40 }) }

frame : (Stage -> Stage) -> List(U32)
frame = |f| {
	bytes = f(
		Stage.new(test_config)
			.install(Stage.no_parts)
			.turn()
			.begin(Deep({ eye: { x: 0, y: 0, z: -10 }, target: { x: 0, y: 0, z: 0 }, up: { x: 0, y: 1, z: 0 }, fovy: 1, near: 0.1, far: 1000 }), { width: 100, height: 100, scale: 1 })
			.light(Sun({ toward: { x: 0, y: 1, z: 0 }, colour: { x: 1, y: 1, z: 1 }, casts: Bool.True })),
	).finish().commands()
	List.repeat(0.U32, bytes.len() // 4).map_with_index(|_, i| U32.from_le_bytes(bytes, 4 * i) ?? 0)
}

# Where `part` lies in `list`, as often as it does.
places : List(U32), List(U32) -> U64
places = |list, part| {
	var $n = 0.U64
	var $i = 0.U64
	while $i + part.len() <= list.len() {
		if list.sublist({ start: $i, len: part.len() }) == part {
			$n = $n + 1
		}
		$i = $i + 1
	}
	$n
}

# The words of the first room.
flow_of : List(U32) -> List(U32)
flow_of = |list| list.sublist({ start: 7 + 512 // 4, len: 11 })

balls : Streams.Records
balls = { group: 70, offset: 400, count: 9, layout: { stride: 76, position: Xyz(4), rotation: Quat(16), only: Below({ offset: 40, limit: 5 }) }, look: Look.ball(2, 0xAABB_CCDD), casts: Bool.True }

# The layout goes into the picture as words, next to the look with the extent of the model.
expect {
	list = frame(|s| Streams.stream(s, test_set, test_models, test_library, balls))
	six = (6.F32).to_bits()
	flow_of(list) == [six, six, six, 7, 0xAABB_CCDD, 100, 19 + 1 * 256 + 4 * 65536 + 10 * 16777216, 5, 0, 0, 0]
}

# Without a rotation and a member test, in the plane, and as a capsule.
expect {
	layout = { stride: 24, position: Xy(0), rotation: NoRotation, only: All }
	list = frame(|s| Streams.stream(s, test_set, test_models, test_library, { ..balls, offset: 0, layout, look: Look.capsule(1, 2, 0) }))
	flow_of(list) == [(1.F32).to_bits(), (2.F32).to_bits(), (1.F32).to_bits(), 0x3_FFFF, 0, 0, 6 + 255 * 65536 + 255 * 16777216, 0, 0, 0, 0]
}

# On the ground, at an origin.
expect {
	layout = { stride: 24, position: Xz(8), rotation: NoRotation, only: All }
	list = frame(|s| Streams.stream(s, test_set, test_models, test_library, { group: 70, offset: 0, count: 9, layout, look: Look.box(1, 1, 1, 0), casts: Bool.True, origin: { x: 5, y: 6, z: -7 } }))
	flow = flow_of(list)
	flow.get(3) == Ok(0x4_FFFF) and flow.get(6) == Ok(6 + 2 * 256 + 255 * 65536 + 255 * 16777216) and flow.drop_first(8) == [(5.F32).to_bits(), (6.F32).to_bits(), (-7.F32).to_bits()]
}

# One draw in the picture and one in the shadows, with the sheet, the group of the stream, the
# vertices and the base of the model.
expect {
	list = frame(|s| Streams.stream(s, test_set, test_models, test_library, balls))
	row = Library.models_of(test_library).get(1) ?? {
		crash "the ball"
	}
	common = [0x0004_0104, 1, 51, 0, 0x0004_0104, 2, 70, 0, 0x0005_0105, 0, 20, 0, 0, 0x0005_0105, 1, 0, 512, 0, 0x0005_0106, 22, 32, 0, 0, 0x0006_0108, row.l0.count, 9, row.l0.first, 100, 0]
	places(list, [0x0002_0103, 60].concat(common)) == 1 and places(list, [0x0002_0103, 61].concat(common)) == 1
}

expect {
	list = frame(|s| Streams.stream(s, test_set, test_models, test_library, { ..balls, casts: Bool.False }))
	places(list, [0x0002_0103, 60]) == 1 and places(list, [0x0002_0103, 61]) == 0
}

# A stream has no joints, so a model with a skeleton is a box.
expect {
	list = frame(|s| Streams.stream(s, test_set, test_models, test_library, { ..balls, look: { ..Look.box(1, 1, 1, 0), model: 4 } }))
	places(list, [0x0006_0108, 36, 9, 0, 0, 0]) == 2
}

# Nothing to draw: no records, no indices, or no pipelines in `Flat`.
expect {
	cloth = { groups: { positions: 71, normals: 72 }, positions: { offset: 0, stride: 16, at: 0 }, normals: { offset: 0, stride: 16, at: 0 }, indices: { buffer: 73, format: Index16, count: 0 }, colour: 0, casts: Bool.True }
	flat = { ..test_models, kinds: [] }
	listed = { model: 0, group: 74, slots: { buffer: 75, offset: 0 }, args: { buffer: 76, offset: 0 }, casts: Bool.True }
	empty = frame(|s| s)
	frame(|s| Streams.stream(s, test_set, test_models, test_library, { ..balls, count: 0 })) == empty
		and frame(|s| Streams.stream(s, test_set, flat, test_library, balls)) == empty
		and frame(|s| Streams.stream(s, Streams.no_handles, test_models, test_library, balls)) == empty
		and frame(|s| Streams.mesh(s, Streams.no_handles, test_models, { ..cloth, indices: { ..cloth.indices, count: 3 } })) == empty
		and frame(|s| Streams.mesh(s, test_set, test_models, cloth)) == empty
		and frame(|s| Streams.mesh(s, test_set, flat, { ..cloth, indices: { ..cloth.indices, count: 3 } })) == empty
		and frame(|s| Streams.listed(s, flat, test_library, listed)) == empty
}

# A cloth: the offsets and strides of both buffers, and the groups 1 to 3.
expect {
	cloth = { groups: { positions: 71, normals: 72 }, positions: { offset: 64, stride: 16, at: 4 }, normals: { offset: 32, stride: 12, at: 8 }, indices: { buffer: 73, format: Index16, count: 6 }, colour: 0x0102_0304, casts: Bool.True }
	list = frame(|s| Streams.mesh(s, test_set, test_models, cloth))
	one = (1.F32).to_bits()
	common = [0x0004_0104, 1, 50, 0, 0x0004_0104, 2, 71, 0, 0x0004_0104, 3, 72, 0, 0x0005_0105, 0, 0, 512, 0, 0x0005_0106, 73, 16, 0, 0, 0x0006_0108, 6, 1, 0, 0, 0]
	flow_of(list) == [one, one, one, 0xFFFF, 0x0102_0304, 16, 4 + 1 * 256 + 3 * 65536 + 2 * 16777216, 8, 0, 0, 0]
		and places(list, [0x0002_0103, 62].concat(common)) == 1
		and places(list, [0x0002_0103, 63].concat(common)) == 1
}

# A list draws with the pipelines, the sheet and the vertices of its model.
expect {
	common = [0x0004_0104, 2, 74, 0, 0x0004_0104, 3, 52, 0, 0x0005_0105, 0, 20, 0, 0, 0x0005_0105, 1, 75, 256, 0, 0x0005_0106, 22, 32, 0, 0, 0x0004_010C, 76, 20, 0]
	drawn = |model, casts| frame(|s| Streams.listed(s, test_models, test_library, { model, group: 74, slots: { buffer: 75, offset: 256 }, args: { buffer: 76, offset: 20 }, casts }))
	(ball, cutout) = (drawn(1, Bool.True), drawn(3, Bool.False))
	places(ball, [0x0002_0103, 30, 0x0004_0104, 1, 51, 0].concat(common)) == 1
		and places(ball, [0x0002_0103, 31, 0x0004_0104, 1, 51, 0].concat(common)) == 1
		and places(cutout, [0x0002_0103, 32, 0x0004_0104, 1, 50, 0].concat(common)) == 1
		and places(cutout, [0x0002_0103, 33]) == 0
		and places(drawn(4, Bool.False), [0x0005_0105, 0, 21, 0, 0]) == 1
		and places(drawn(4, Bool.False), [0x0002_0103, 40]) == 1
}

# The levels of a model for a kernel. A model that is not loaded is the box.
expect {
	rows = Library.models_of(test_library)
	ball = rows.get(1) ?? {
		crash "the ball"
	}
	mesh = |range, base_vertex| { index_count: range.count, first_index: range.first, base_vertex }
	Streams.mesh_of(test_library, 1, 0) == mesh(ball.l0, 100)
		and Streams.mesh_of(test_library, 1, 1) == mesh(ball.l1, 100)
		and Streams.mesh_of(test_library, 1, 3) == mesh(ball.l1, 100)
		and Streams.mesh_of(test_library, 5 * 65536, 0) == { index_count: 36, first_index: 0, base_vertex: 0 }
}

# The group kits have the slots of the pipelines that use them.
expect {
	kit = Streams.kit(test_config)
	set = Streams.handles({ pipelines: [1, 2, 3, 4], buffers: [], textures: [], samplers: [], groups: [] })
	slots = |k, group| k.shapes.first().ok_or(
		kit.shapes.first() ?? {
			crash "a shape"
		},
	).groups.get(group)
	used = |pipeline, group| (
		kit.shapes.get(pipeline) ?? {
			crash "a shape"
		}
	).groups.get(group)
	cloth = Streams.mesh_groups(test_config, { positions: 8, normals: 9 })
	flow = Streams.stream_group(test_config, 7)
	kit.shapes.map(|s| (s.vertex, s.fragment, s.groups.len())) == [("vertex_flow", "fragment", 3), ("vertex_flow", "", 3), ("vertex_cloth", "fragment", 4), ("vertex_cloth", "", 4)]
		and kit.shapes.map(|s| s.cull) == [Back, Back, None, None]
		and set == { stream: { main: 1, cast: 2 }, mesh: { main: 3, cast: 4 } }
		and flow.groups == [{ shape: 0, group: 2, entries: [OldBuf(7)] }]
		and slots(flow, 2) == used(1, 2)
		and cloth.groups == [{ shape: 0, group: 2, entries: [OldBuf(8)] }, { shape: 0, group: 3, entries: [OldBuf(9)] }]
		and slots(cloth, 3) == used(3, 3)
		and Streams.listed_group(test_config, 6).groups == [{ shape: 0, group: 2, entries: [OldBuf(6)] }]
		and slots(Streams.listed_group(test_config, 6), 2) == Ok(Stage.fit_of(test_config, Opaque, Replace).records)
}

expect {
	flat = { ..test_config, picture: Flat }
	[Streams.kit(flat), Streams.stream_group(flat, 1), Streams.mesh_groups(flat, { positions: 1, normals: 2 }), Streams.listed_group(flat, 1)].all(|k| k.shapes.is_empty() and k.groups.is_empty())
}
