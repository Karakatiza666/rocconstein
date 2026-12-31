import Buckets
import Meshes
import anim.Anim
import anim.Pose
import anim.PoseGpu
import assets.Handle
import assets.Library
import assets.Look
import assets.Pack
import assets.Vertex
import gpu.Gfx
import gpu.Rg
import math.Math
import math.Vec3
import rb.Store
import stage.Stage
import "model.wgsl" as model_file : Str

model_source : Str
model_source = Gfx.wgsl(model_file)

## All model instances of a frame, from any number of stores: one draw for each level of detail
## of each model, in the main picture and in each shadow cascade.
##
## ```roc
## s1 = stage.turn().begin(Deep(camera), size).light(Sun(sun))
## (models, s2) = m.models.begin(library, s1.eye_of()).batch(w.props, alpha).batch(w.crates, alpha).draw(s1, handles)
## ```
##
## An instance outside of the picture that casts no visible shadow costs a sphere test only. The
## list of an earlier frame keeps its memory, so a frame allocates nothing after the largest one.
##
## `Flat` has no depth, so there `kit` makes no pipelines and `draw` draws nothing.
Models :: {
	# Only between `begin` and `draw`. A library that is kept longer is copied by its next change.
	table : [NoLibrary, Rows(Library)],
	view : Stage.View,
	# 48 bytes for each instance.
	records : List(U8),
	# For each instance the bucket in the main picture and in the shadows, or `no_bucket`. A
	# bucket is a level of detail: 4 * row + level.
	main : List(U32),
	cast : List(U32),
	glass : List(Models.Glass),
	sort : Buckets,
	poses : Models.Poses,
	# The last model of the frame whose pack is not loaded, or 0.
	missed : U32,
}.{

	# The skeletons that move in this frame, and the number of an actor for each block of
	# matrices. `unposed` counts the actors that found no room. `post` is the dispatch. `named`
	# has 2 * i for each record i that names a matrix, and 1 more for an attached model.
	Poses : { actors : List(Pose.Actor), owners : List(U32), unposed : U32, post : List(U8), named : List(U32) }

	## An actor of this frame, to attach models to it.
	Actor : {
		at : Store.Pose3,
		scale : Vec3.Vec3,
		extent : F32,
		seen : Bool,
		casts : Bool,
		distance2 : F32,

		## The matrix of its first joint, 0 in the rest pose.
		matrix0 : U32,
		joints : U32,
	}

	## The pipelines of a material kind: for the main picture and for the shadows.
	Pair : { main : U64, cast : U64 }

	## The GPU objects, by their handles. `Library` allocates the ranges of the buffers
	## `vertices` (`Pack.Pool` `Vertices`), `skinned`, `indices`, `materials`, `joints` and
	## `keys`, and its loader writes into them.
	Handles : {
		vertices : U64,
		skinned : U64,
		indices : U64,
		materials : U64,
		joints : U64,
		keys : U64,

		## The matrices of the joints of a frame, the pipeline of `pose_kernel`, which writes
		## them, and group 3 of all pipelines, which reads them.
		poses : U64,
		pose : U64,
		posed : U64,
		sampler : U64,

		## An array texture with one white texel, for the maps that a sheet does not have.
		blank : U64,

		## Group 2 with the frame buffer (`Stage.Parts.records`).
		records : U64,

		## The pipelines by `Library.Model.kind`: opaque, cutout, blend.
		kinds : List(Models.Pair),

		## The same for models with a skeleton.
		skinned_kinds : List(Models.Pair),

		## Group 1 of models without textures, and group 1 of each sheet slot of the library.
		plain : U64,
		sheets : List(U64),
	}

	## One instance of a blended model. They are drawn one by one, the far ones first.
	Glass : { slot : U32, bucket : U32, distance : F32 }

	## The value of `Library.Model.material0` for a model without materials: white and rough.
	no_material : U32
	no_material = 0xFFFF

	## Room for `instances` in a frame. More of them make the lists grow. Call it at run time.
	new : U64 -> Models
	new = |instances| {
		table: NoLibrary,
		view: Stage.eye_of(Stage.new({ ..Stage.flat, frame_bytes: 0 })),
		records: List.with_capacity(record_bytes * instances),
		main: List.with_capacity(instances),
		cast: List.with_capacity(instances),
		glass: List.with_capacity(64),
		sort: Buckets.new(instances),
		poses: { actors: List.with_capacity(64), owners: List.with_capacity(512), unposed: 0, post: List.with_capacity(128), named: List.with_capacity(64) },
		missed: 0,
	}

	## The rows of the built-in models for `Library.builtin`. Their meshes come from `fill`.
	built_in : {} -> { models : List(Library.Model), vertices : U32, indices : U32 }
	built_in = |{}| {
		made = Meshes.all({})
		range = |level| { first: level.first, count: level.count }
		models = [0, 1, 2, 3, 4].map(
			|mesh| {
				levels = made.levels.keep_if(|l| l.mesh == mesh)
				fine = levels.get(0) ?? { mesh, first: 0, count: 0 }
				coarse = levels.get(1) ?? fine
				# The corner of the box, the end of the capsule, the rim of the cylinder.
				radius = match mesh {
					0 => 1.7320509
					1 => 1
					2 => 2
					_ => 1.4142137
				}
				{
					radius,
					extent: if (mesh == capsule_row) 2 else 1,
					lods: levels.len().to_u32_wrap(),
					e1: Meshes.coarse_error,
					e2: 0,
					e3: 0,
					kind: 0,
					sheet: no_sheet,
					base: 0,
					skinned: Bool.False,
					live: Bool.True,
					casts: Bool.True,
					material0: Models.no_material,
					joint0: 0,
					joints: 0,
					l0: range(fine),
					l1: range(coarse),
					l2: range(coarse),
					l3: range(coarse),
				}
			},
		)
		{ models, vertices: (made.vertices.len() // Vertex.bytes).to_u32_wrap(), indices: (made.indices.len() // 4).to_u32_wrap() }
	}

	## Write the built-in meshes to the start of the buffers. Call it in one turn after the
	## objects are made, between `turn` and `finish`. A turn without a picture works too.
	fill : Stage, Models.Handles -> Stage
	fill = |stage, set| {
		made = Meshes.all({})
		stage
			.write({ buffer: set.vertices, offset: 0 }, |b| b.list(made.vertices))
			.write({ buffer: set.indices, offset: 0 }, |b| b.list(made.indices))
			.write({ buffer: set.poses, offset: 0 }, |b| put_identities(b, still_matrices))
	}

	## The kernel that computes the joints of the actors. The app makes its compute pipeline.
	pose_kernel : Rg.GpuKernel
	pose_kernel = PoseGpu.pose.gpu

	## The GPU objects, with the buffer sizes of the library. Give what the adapter makes of them
	## to `handles`.
	kit : Stage.Config, Library.Config -> Gfx.Kit
	kit = |stage, sizes| {
		buffer = |elements, stride, usage| { size: elements.max(1).to_u64() * stride, usage: [usage, CopyDst], data: [] }
		base = {
			..Gfx.no_kit,
			buffers: [buffer(sizes.vertices, 20, Vertex), buffer(sizes.skinned, 28, Vertex), buffer(sizes.indices, 4, Index), buffer(sizes.materials, material_bytes.to_u64(), Storage), buffer(sizes.joints, 64, Storage), buffer(sizes.keys, 16, Storage), buffer(if (sizes.joints == 0) still_matrices else still_matrices + most_items, 48, Storage)],
			textures: [{ size: Fixed({ width: 1, height: 1 }), layers: 1, mips: 1, samples: 1, format: Rgba8, usage: [Sampled, CopyDst], data: [255, 255, 255, 255] }],
			samplers: [{ filter: Linear, wrap: Repeat, compare: NoCompare, anisotropy: 4 }],
		}
		if stage.picture == Flat {
			base
		} else {
			{
				..base,
				shapes: shapes_of(stage, 20).concat(shapes_of(stage, 28)),
				groups: [{ shape: 0, group: 1, entries: [Buf(3), Samp(0), Tex(0), Tex(0), Tex(0)] }, { shape: 0, group: 3, entries: [Buf(6)] }],
			}
		}
	}

	## `pose` is the handle of the compute pipeline of `pose_kernel`.
	handles : Stage.Parts, Gfx.Made, U64 -> Models.Handles
	handles = |parts, made, pose| {
		at = |list, i| list.get(i) ?? 0
		pairs = |first|
			if made.pipelines.is_empty() {
				[]
			} else {
				pair = |main, cast| { main: at(made.pipelines, first + main), cast: at(made.pipelines, first + cast) }
				[pair(0, 3), pair(1, 4), pair(2, 3)]
			}
		{
			vertices: at(made.buffers, 0),
			skinned: at(made.buffers, 1),
			indices: at(made.buffers, 2),
			materials: at(made.buffers, 3),
			joints: at(made.buffers, 4),
			keys: at(made.buffers, 5),
			poses: at(made.buffers, 6),
			pose,
			posed: at(made.groups, 1),
			sampler: at(made.samplers, 0),
			blank: at(made.textures, 0),
			records: parts.records,
			kinds: pairs(0),
			skinned_kinds: pairs(5),
			plain: at(made.groups, 0),
			sheets: [],
		}
	}

	## The groups of the sheets of one job of the library, one for each sheet in the order of the
	## list. `texture` is the handle of the array texture that the loader made. A sheet in an
	## sRGB format has base colours. The sheet after it is its normal map and the next one its
	## map of occlusion, roughness and metal, if they have a linear format.
	##
	## `blur` 1 keeps the samplers off the levels below `first` of the sheets, which have no texels
	## yet. With all levels loaded, groups with a smaller `blur` in each frame show them with no jump,
	## and 0 is the group without a limit.
	sheet_kit : Stage.Config, Models.Handles, List({ sheet : Library.NewSheet, texture : U64 }), F32 -> Gfx.Kit
	sheet_kit = |stage, set, sheets, blur|
		if stage.picture == Flat or sheets.is_empty() {
			Gfx.no_kit
		} else {
			is_map = |i| match sheets.get(i) {
				Ok(s) => !is_srgb(s.sheet.format)
				Err(_) => Bool.False
			}
			first_of = |i| match sheets.get(i) {
				Ok(s) => s.sheet.first
				Err(_) => 0
			}
			map_at = |i| match sheets.get(i) {
				Ok(s) if is_map(i) => OldTex(s.texture)
				_ => OldTex(set.blank)
			}
			# The sampler is for all maps of a group, so it takes the coarsest limit of them.
			limit = |i| {
				normal = if (is_map(i + 1)) first_of(i + 1) else 0
				orm = if (is_map(i + 1) and is_map(i + 2)) first_of(i + 2) else 0
				first_of(i).max(normal).max(orm)
			}
			limits = sheets.map_with_index(|_, i| limit(i)).fold([], |list, n| if (n == 0 or blur <= 0 or list.contains(n)) list else list.append(n))
			group = |s, i| {
				normal = map_at(i + 1)
				orm = if (is_map(i + 1)) map_at(i + 2) else normal
				sampler = match limits.find_first_index(|n| n == limit(i)) {
					Ok(at) => Samp(at)
					Err(_) => OldSamp(set.sampler)
				}
				{ shape: 0, group: 1, entries: [OldBuf(set.materials), sampler, OldTex(s.texture), normal, orm] }
			}
			samplers = limits.map(|n| { filter: Linear, wrap: Repeat, compare: NoCompare, anisotropy: 4, lod_min: n.to_f32() * blur })
			{ ..Gfx.no_kit, shapes: shapes_of(stage, 20).take_first(1), samplers, groups: sheets.map_with_index(group) }
		}

	## The handles with the groups that the adapter made of `sheet_kit` for the same list.
	with_sheets : Models.Handles, List({ sheet : Library.NewSheet, texture : U64 }), Gfx.Made -> Models.Handles
	with_sheets = |set, sheets, made| {
		most = sheets.fold(0.U64, |n, s| n.max(s.sheet.slot.to_u64() + 1))
		room = set.sheets.concat(List.repeat(0, most.minus_saturated(set.sheets.len())))
		groups = sheets.map_with_index(|s, i| (s.sheet.slot.to_u64(), made.groups.get(i) ?? 0))
		{ ..set, sheets: groups.fold(room, |list, (slot, group)| list.set(slot, group) ?? list) }
	}

	## The group of the sheet in `slot`, 0 for none.
	sheet_group : Models.Handles, U32 -> U64
	sheet_group = |set, slot| set.sheets.get(slot.to_u64()) ?? 0

	## Start the instances of a frame, for the camera of `Stage.eye_of`.
	begin : Models, Library, Stage.View -> Models
	begin = |m, library, view| {
		{ table: _, view: _, records, main, cast, glass, sort, poses, missed: _ } = m
		{
			table: Rows(library),
			view,
			records: records.clear(),
			main: main.clear(),
			cast: cast.clear(),
			glass: glass.clear(),
			sort,
			poses: { actors: poses.actors.clear(), owners: poses.owners.clear(), unposed: 0, post: poses.post, named: poses.named.clear() },
			missed: 0,
		}
	}

	## Add the entities of a store, between their last two steps. A model whose pack is not
	## loaded is a box with the sizes of the look.
	batch : Models, Store(e), F32 -> Models where [e.pose3 : e -> Store.Pose3, e.look : e -> Look]
	batch = |m, store, alpha| {
		# A match on `m.table` keeps `m` while the lists grow. In a program with two calls,
		# nightly-2026-12-16 then copies the lists.
		{ table, view, records, main, cast, glass, sort, poses, missed } = m
		match table {
			NoLibrary => { table, view, records, main, cast, glass, sort, poses, missed }
			Rows(library) => {
				got = store.fold_drawn3(alpha, { records, main, cast, glass, missed }, |acc, _, item, at| put(acc, library, view, item.look(), at))
				{ table, view, records: got.records, main: got.main, cast: got.cast, glass: got.glass, sort, poses, missed: got.missed }
			}
		}
	}

	## Add one instance that is in no store.
	one : Models, Look, Store.Pose3 -> Models
	one = |m, look, at| {
		{ table, view, records, main, cast, glass, sort, poses, missed } = m
		match table {
			NoLibrary => { table, view, records, main, cast, glass, sort, poses, missed }
			Rows(library) => {
				got = put({ records, main, cast, glass, missed }, library, view, look, at)
				{ table, view, records: got.records, main: got.main, cast: got.cast, glass: got.glass, sort, poses, missed: got.missed }
			}
		}
	}

	## Add the animated entities of a store. The kernel computes their joints on the GPU. Each
	## model needs a clip with as many joints as its skeleton, and stands in its rest pose while
	## the pack of the clip is not loaded. An entity whose model has no skeleton is drawn as in
	## `batch`.
	actors : Models, Store(e), F32 -> Models where [e.pose3 : e -> Store.Pose3, e.look : e -> Look, e.anim : e -> Anim]
	actors = |m, store, alpha| store.fold_drawn3(alpha, m, |now, _, item, at| now.actor(item.look(), item.anim().shown(alpha), at).0)

	## `actors`, with a function that attaches models to each entity. Its last argument is the
	## entity for `attach`. A function that captures values allocates.
	actors_with : Models, Store(e), F32, (Models, e, Models.Actor -> Models) -> Models where [e.pose3 : e -> Store.Pose3, e.look : e -> Look, e.anim : e -> Anim]
	actors_with = |m, store, alpha, dress|
		store.fold_drawn3(
			alpha,
			m,
			|now, _, item, at| {
				(next, made) = now.actor(item.look(), item.anim().shown(alpha), at)
				dress(next, item, made)
			},
		)

	## Add one animated instance that is in no store.
	actor : Models, Look, Anim.Shown, Store.Pose3 -> (Models, Models.Actor)
	actor = |m, look, shown, at| {
		{ table, view, records, main, cast, glass, sort, poses, missed } = m
		match table {
			NoLibrary => ({ table, view, records, main, cast, glass, sort, poses, missed }, no_actor(at))
			Rows(library) => {
				number = library.row_of(look.model)
				match Library.models_of(library).get(number.to_u64()) {
					Ok(row) if row.live => {
						sight = sight_of(row, number, view, look, at)
						if sight.main == no_bucket and sight.cast == no_bucket {
							({ table, view, records, main, cast, glass, sort, poses, missed }, no_actor(at))
						} else {
							(posed, matrix0) = pose_in(poses, library, row, shown)
							scale = scale_of(row, number, look)
							named = if (matrix0 == 0) posed else name_record(posed, 2 * main.len().to_u32_wrap())
							got = add(noted({ records, main, cast, glass, missed }, number, look), sight, look.colour, at, scale, extra_of(row, number) + matrix0.shl_wrap(16))
							one_actor = { at, scale, extent: row.extent, seen: sight.main != no_bucket, casts: sight.cast != no_bucket, distance2: sight.distance2, matrix0, joints: row.joints }
							({ table, view, records: got.records, main: got.main, cast: got.cast, glass: got.glass, sort, poses: named, missed: got.missed }, one_actor)
						}
					}
					_ => ({ table, view, records, main, cast, glass, sort, poses, missed }, no_actor(at))
				}
			}
		}
	}

	## Draw a model at a socket of an actor, such as a sword in a hand. It has the sizes of its
	## look, in units of the model of the actor. The actor gives its own scale to it, and decides
	## whether it is in the picture. A model with a skeleton of its own cannot be attached.
	attach : Models, Models.Actor, Handle.Socket, Look -> Models
	attach = |m, to, socket, look| {
		{ table, view, records, main, cast, glass, sort, poses, missed } = m
		match table {
			Rows(library) if to.seen or to.casts => {
				number = library.row_of(look.model)
				(got, posed) = match (Library.models_of(library).get(number.to_u64()), library.socket(socket)) {
					(Ok(row), Ok(place)) if row.live and !row.skinned => {
						size = look.sx.max(look.sy).max(look.sz) * to.scale.x.max(to.scale.y).max(to.scale.z) / to.extent
						bucket = 4 * number + level_of(row, size * view.pixels, row.radius * size, to.distance2, view.deep)
						sight = { main: if (to.seen) bucket else no_bucket, cast: if (to.casts and row.casts) bucket else no_bucket, is_glass: row.kind == blend_kind, distance2: to.distance2 }
						# The first block of matrices has identities, for an actor in its rest pose.
						matrix = if (to.matrix0 == 0 or place.joint >= to.joints) 2 else to.matrix0 + place.joint
						named = if (matrix < still_matrices) poses else name_record(poses, 2 * main.len().to_u32_wrap() + 1)
						(put_place(add(noted({ records, main, cast, glass, missed }, number, look), sight, look.colour, to.at, to.scale, row.material0.bitwise_and(0xFFFF) + matrix.shl_wrap(16)), place, attached_scale(row, number, look), 1 / to.extent), named)
					}
					_ => ({ records, main, cast, glass, missed }, poses)
				}
				{ table, view, records: got.records, main: got.main, cast: got.cast, glass: got.glass, sort, poses: posed, missed: got.missed }
			}
			_ => { table, view, records, main, cast, glass, sort, poses, missed }
		}
	}

	## The actors that stand in their rest pose because the buffer of the joints is full. After a
	## `draw` it counts those of all draws of the turn so far. All draws of a turn share the room
	## for 65,520 joints, and the joints of an actor fill whole blocks of 8.
	unposed : Models -> U32
	unposed = |m| m.poses.unposed

	## Write the instances to the frame buffer and draw them. Further instances need a `begin`.
	draw : Models, Stage, Models.Handles -> (Models, Stage)
	draw = |m, stage, set| {
		{ table, view, records: numbered, main, cast, glass, sort, poses: own, missed } = m
		match table {
			Rows(library) if !set.kinds.is_empty() and !main.is_empty() => {
				taken = stage.posed()
				{ records, poses, blocks } = share(numbered, own, taken)
				# One room, so the matrices and the records that name them come together.
				(s1, room) = if poses.actors.is_empty() {
					stage.room(16, |b| b.list(records))
				} else {
					stage.room(256, |b| put_frame(b, records, poses.actors, poses.owners))
				}
				if room.bytes == 0 {
					({ table: NoLibrary, view, records, main, cast, glass, sort, poses, missed }, s1)
				} else {
					(s2, posed) = post_poses(s1, room, records.len(), poses, { blocks, after: taken.matrices }, set)
					first = (room.offset // 16).to_u32_wrap() + 1
					rows = Library.models_of(library)
					a = draw_sorted(sort, main, rows, first, s2, Bool.False, set)
					b = draw_sorted(a.sort, cast, rows, first, a.stage, Bool.True, set)
					s3 = draw_glass(b.stage, glass, rows, first, set)
					({ table: NoLibrary, view, records, main, cast, glass, sort: b.sort, poses: posed, missed }, s3)
				}
			}
			_ => ({ table: NoLibrary, view, records: numbered, main, cast, glass, sort, poses: { ..own, unposed: own.unposed + stage.posed().unposed }, missed }, stage)
		}
	}

	## End a frame that does not `draw`. Without it the models keep the library of the frame, and
	## the next change of the library copies its lists.
	skip : Models -> Models
	skip = |m| { ..m, table: NoLibrary }

	## The instances of the frame that are in the picture or cast a shadow. An attached one
	## counts twice.
	count : Models -> U64
	count = |m| m.main.len()

	## The id of a model of the frame that is drawn as a box because its pack is not loaded, or 0.
	## `Library.unwanted` says whether the game asks for the pack.
	absent : Models -> U32
	absent = |m| m.missed

	## Append the 48-byte record of an instance, for a buffer that a kernel reads and
	## `Streams.listed` draws. A record of a model whose pack is not loaded is a box, so write it
	## again after the load.
	record : List(U8), Library, Look, Store.Pose3 -> List(U8)
	record = |list, library, look, at| {
		number = library.row_of(look.model)
		match Library.models_of(library).get(number.to_u64()) {
			Ok(row) => put_record(list, look.colour, at, scale_of(row, number, look), extra_of(row, number))
			Err(_) => list
		}
	}

	## The scale and the last word of a record of `look`. For the package only.
	parts_of : Library.Model, U32, Look -> { scale : Vec3.Vec3, extra : U32 }
	parts_of = |row, number, look| { scale: scale_of(row, number, look), extra: extra_of(row, number) }

	## The layout of the vertices of a mesh in `Library`, whose stride is 20 or 28 bytes. For
	## the package only.
	mesh_buffer : U32 -> Gfx.VertexBuffer
	mesh_buffer = |stride| {
		plain = [
			{ location: 0, format: I16x4Norm, offset: 0 },
			# The last two bytes are those of the normal.
			{ location: 1, format: U8x4, offset: 4 },
			{ location: 2, format: U16x2Norm, offset: 8 },
			{ location: 3, format: U8x4, offset: 12 },
			{ location: 12, format: U32, offset: 16 },
		]
		bones = [{ location: 5, format: U8x4, offset: 20 }, { location: 6, format: U8x4Norm, offset: 24 }]
		{ stride, step: PerVertex, attributes: if (stride == 28) plain.concat(bones) else plain }
	}

	## A pipeline of model.wgsl. For the package only.
	shape : Stage.Config, Stage.Phase, Gfx.Blend, { vertex : Str, fragment : Str, cull : [None, Back, Front], buffers : List(Gfx.VertexBuffer) } -> Gfx.Shape
	shape = |config, phase, blend, s| {
		fit = Stage.fit_of(config, phase, blend)
		{
			contract: 1,
			source: Str.concat(fit.prelude, Stage.model_text(config, model_source)),
			vertex: s.vertex,
			fragment: s.fragment,
			buffers: s.buffers,
			groups: [fit.group0, sheet_slots, fit.records, pose_slots],
			topology: Triangles,
			cull: s.cull,
			depth: fit.depth,
			color_targets: fit.color_targets,
			samples: fit.samples,
			bias: fit.bias,
		}
	}
}

record_bytes : U64
record_bytes = 48

# The size of `Material` in model.wgsl.
material_bytes : U32
material_bytes = 64

no_bucket : U32
no_bucket = Buckets.no_bucket

no_sheet : U32
no_sheet = 0xFFFF_FFFF

# The row of the capsule, whose sizes are a radius and a half length and not scales.
capsule_row : U32
capsule_row = 2

blend_kind : U32
blend_kind = 2

sheet_slots : List(Gfx.Slot)
sheet_slots = [
	{ binding: 0, stages: FragmentStage, kind: Storage({ stride: material_bytes }) },
	{ binding: 1, stages: FragmentStage, kind: Sampler },
	{ binding: 2, stages: FragmentStage, kind: Texture2dArray },
	{ binding: 3, stages: FragmentStage, kind: Texture2dArray },
	{ binding: 4, stages: FragmentStage, kind: Texture2dArray },
]

pose_slots : List(Gfx.Slot)
pose_slots = [{ binding: 0, stages: VertexStage, kind: Storage({ stride: 48 }) }]

# The matrices at the start of their buffer that the kernel does not write. They are identities.
# An offset of 16 * 48 bytes is a multiple of 256, as a binding needs. The high half of the last
# word of a record has a number from 2 to 65,535 for a matrix.
still_matrices : U32
still_matrices = 16

most_items : U32
most_items = 65520

put_identities : Stage.Bytes, U32 -> Stage.Bytes
put_identities = |b, n|
	if n == 0 {
		b
	} else {
		row = |c, x, y, z| c.f32(x).f32(y).f32(z).f32(0)
		put_identities(b |> row(1, 0, 0) |> row(0, 1, 0) |> row(0, 0, 1), n - 1)
	}

# The pipelines for vertices of `stride` bytes: opaque, cutout, blend, and the shadows of solid
# and of cutout materials. `Models.handles` names them by their places.
shapes_of : Stage.Config, U32 -> List(Gfx.Shape)
shapes_of = |config, stride| {
	buffers = [Models.mesh_buffer(stride), { stride: 4, step: PerInstance, attributes: [{ location: 4, format: U32, offset: 0 }] }]
	shape = |phase, blend, fragment, cull| Models.shape(config, phase, blend, { vertex: if (stride == 28) "vertex_skinned" else "vertex", fragment, cull, buffers })
	[
		shape(Opaque, Replace, "fragment", Back),
		shape(Opaque, Replace, "fragment_cutout", None),
		shape(Blend(0), Premultiplied, "fragment_blend", Back),
		shape(Casters, Replace, "", Back),
		shape(Casters, Replace, "cast_cutout", None),
	]
}

is_srgb = |format|
	match format {
		Rgba8Srgb | Bc7Srgb | Astc4x4Srgb => Bool.True
		_ => Bool.False
	}

Acc : { records : List(U8), main : List(U32), cast : List(U32), glass : List(Models.Glass), missed : U32 }

# Where an instance is drawn: its buckets, or `no_bucket`.
Sight : { main : U32, cast : U32, is_glass : Bool, distance2 : F32 }

sight_of : Library.Model, U32, Stage.View, Look, Store.Pose3 -> Sight
sight_of = |row, number, view, look, at| {
	size = look.sx.max(look.sy).max(look.sz)
	radius = row.radius * size
	here = { x: at.x, y: at.y, z: at.z }
	away = Vec3.sub(here, view.eye)
	distance2 = Vec3.dot(away, away)
	seen = Stage.sees(view, here, radius)
	reach = view.shadow_far + radius
	from_middle = Vec3.sub(here, view.shadow_at)
	casts = row.casts and view.shadow_far > 0 and Vec3.dot(from_middle, from_middle) < reach * reach
	bucket = if (seen or casts) 4 * number + level_of(row, size * view.pixels, radius, distance2, view.deep) else no_bucket
	{ main: if (seen) bucket else no_bucket, cast: if (casts) bucket else no_bucket, is_glass: row.kind == blend_kind, distance2 }
}

# Add an instance, if the picture or a shadow needs it.
put : Acc, Library, Stage.View, Look, Store.Pose3 -> Acc
put = |acc, library, view, look, at| {
	number = library.row_of(look.model)
	match Library.models_of(library).get(number.to_u64()) {
		Ok(row) if row.live => {
			sight = sight_of(row, number, view, look, at)
			if sight.main == no_bucket and sight.cast == no_bucket {
				acc
			} else {
				add(noted(acc, number, look), sight, look.colour, at, scale_of(row, number, look), extra_of(row, number))
			}
		}
		_ => acc
	}
}

# A box in the place of a model has the row 0. The built-in box has the id 0.
noted : Acc, U32, Look -> Acc
noted = |acc, number, look| if (number == 0 and look.model != 0) { ..acc, missed: look.model } else acc

add : Acc, Sight, U32, Store.Pose3, Vec3.Vec3, U32 -> Acc
add = |acc, sight, colour, at, scale, extra| {
	{ records, main, cast, glass, missed } = acc
	# A use of `main` after its append would copy the list.
	slot = 3 * main.len().to_u32_wrap()
	is_pane = sight.is_glass and sight.main != no_bucket
	{
		records: put_record(records, colour, at, scale, extra),
		main: main.append(if (sight.is_glass or sight.main == no_bucket) no_bucket else Buckets.steps * sight.main + Buckets.step_of(sight.distance2)),
		cast: cast.append(sight.cast),
		glass: if (is_pane) glass.append({ slot, bucket: sight.main, distance: Math.sqrt(sight.distance2) }) else glass,
		missed,
	}
}

# The second record of an attached instance: the three rows of the matrix from its mesh to the
# rest pose of the actor, where positions are parts of the extent of the actor. No list names it.
put_place : Acc, Pack.Socket, Vec3.Vec3, F32 -> Acc
put_place = |acc, p, scale, shrink| {
	{ records, main, cast, glass, missed } = acc
	row = |list, x, y, z, at| list |> floats(x * scale.x * shrink, y * scale.y * shrink) |> floats(z * scale.z * shrink, at * shrink)
	{
		records: records
			|> row(1 - 2 * (p.qy * p.qy + p.qz * p.qz), 2 * (p.qx * p.qy - p.qw * p.qz), 2 * (p.qx * p.qz + p.qw * p.qy), p.x)
			|> row(2 * (p.qx * p.qy + p.qw * p.qz), 1 - 2 * (p.qx * p.qx + p.qz * p.qz), 2 * (p.qy * p.qz - p.qw * p.qx), p.y)
			|> row(2 * (p.qx * p.qz - p.qw * p.qy), 2 * (p.qy * p.qz + p.qw * p.qx), 1 - 2 * (p.qx * p.qx + p.qy * p.qy), p.z),
		main: main.append(no_bucket),
		cast: cast.append(no_bucket),
		glass,
		missed,
	}
}

# A capsule on a joint is its mesh with a scale for each axis, so its ends are not round when
# its length changes. The mesh has the radius 1, the half length 2 with its ends, and extent 2.
attached_scale : Library.Model, U32, Look -> Vec3.Vec3
attached_scale = |row, number, look|
	if (number == capsule_row) { x: 2 * look.sx, y: look.sy + look.sx, z: 2 * look.sx } else scale_of(row, number, look)

no_actor : Store.Pose3 -> Models.Actor
no_actor = |at| { at, scale: { x: 1, y: 1, z: 1 }, extent: 1, seen: Bool.False, casts: Bool.False, distance2: 0, matrix0: 0, joints: 0 }

# Take matrices for the joints of an actor. Gives the number of the first one, or 0 when the
# actor stands in its rest pose.
pose_in : Models.Poses, Library, Library.Model, Anim.Shown -> (Models.Poses, U32)
pose_in = |{ actors, owners, unposed, post, named }, library, row, shown| {
	own = sample_of(library, row.joints, shown.base)
	from = sample_of(library, row.joints, shown.from)
	# While the pack of the new clip loads, the old one goes on.
	base = if (own.weight > 0) own else from
	if !row.skinned or base.weight <= 0 {
		({ actors, owners, unposed, post, named }, 0)
	} else {
		first = Pose.block * owners.len().to_u32_wrap()
		blocks = (row.joints + Pose.block - 1) // Pose.block
		if first + blocks * Pose.block > most_items {
			({ actors, owners, unposed: unposed + 1, post, named }, 0)
		} else {
			over = sample_of(library, row.joints, shown.over)
			number = actors.len().to_u32_wrap()
			one = {
				base_a: base.a,
				base_b: base.b,
				base_t: base.t,
				base_extent: base.extent,
				from_a: from.a,
				from_b: from.b,
				from_t: from.t,
				from_extent: from.extent,
				from_weight: from.weight,
				over_a: over.a,
				over_b: over.b,
				over_t: over.t,
				over_extent: over.extent,
				over_weight: over.weight,
				mask: shown.mask,
				first,
				first_joint: row.joint0,
				joints: row.joints,
				shrink: if (row.extent > 0) 1 / row.extent else 0,
			}
			({ actors: actors.append(one), owners: repeat_onto(owners, number, blocks), unposed, post, named }, still_matrices + first)
		}
	}
}

repeat_onto : List(U32), U32, U32 -> List(U32)
repeat_onto = |list, x, n| if (n == 0) list else repeat_onto(list.append(x), x, n - 1)

# The two poses around the time of a sample. The weight is 0 when the clip is not loaded or
# belongs to another skeleton.
sample_of : Library, U32, Anim.Sample -> { a : U32, b : U32, t : F32, extent : F32, weight : F32 }
sample_of = |library, joints, s|
	if s.weight <= 0 {
		no_sample
	} else {
		match library.clip({ id: s.clip, seconds: 0, loops: Bool.False }) {
			Ok(clip) if clip.joints == joints => {
				last = clip.samples.max(1) - 1
				place = (s.time * clip.keys_per_second).max(0).min(last.to_f32())
				pose = place.to_u32_wrap()
				{ a: clip.first_key + pose * joints, b: clip.first_key + (pose + 1).min(last) * joints, t: place - pose.to_f32(), extent: clip.extent, weight: s.weight }
			}
			_ => no_sample
		}
	}

no_sample : { a : U32, b : U32, t : F32, extent : F32, weight : F32 }
no_sample = { a: 0, b: 0, t: 0, extent: 0, weight: 0 }

# The records, then the actors and the owners of the blocks, each at a multiple of 256.
put_frame : Stage.Bytes, List(U8), List(Pose.Actor), List(U32) -> Stage.Bytes
put_frame = |b, records, actors, owners| {
	b1 = zeros(b.list(records), to_256(records.len()) - records.len())
	size = PoseGpu.actor_bytes * actors.len()
	Buckets.put_first(zeros(put_actors(b1, actors, 0), to_256(size) - size), owners, owners.len())
}

put_actors : Stage.Bytes, List(Pose.Actor), U64 -> Stage.Bytes
put_actors = |b, actors, i|
	match actors.get(i) {
		Ok(actor) => put_actors(PoseGpu.actor_pen(b, actor), actors, i + 1)
		Err(_) => b
	}

zeros : Stage.Bytes, U64 -> Stage.Bytes
zeros = |b, n| if (n == 0) b else zeros(b.u32(0), n - 4)

to_256 : U64 -> U64
to_256 = |n| (n + 255) // 256 * 256

name_record : Models.Poses, U32 -> Models.Poses
name_record = |{ actors, owners, unposed, post, named }, name| { actors, owners, unposed, post, named: named.append(name) }

# Put the matrices of a draw behind those that the other draws of the turn took. The last actors
# go to their rest pose when the rest of the buffer is too small. `blocks` is the number of the
# blocks that stay.
share : List(U8), Models.Poses, Stage.Posed -> { records : List(U8), poses : Models.Poses, blocks : U64 }
share = |records, { actors, owners, unposed, post, named }, taken| {
	room = ((most_items - taken.matrices) // Pose.block).to_u64()
	# The owner of the first block that does not fit has no room for all its joints.
	kept = match owners.get(room) {
		Ok(actor) => actor.to_u64()
		Err(_) => actors.len()
	}
	blocks = match actors.get(kept) {
		Ok(actor) => (actor.first // Pose.block).to_u64()
		Err(_) => owners.len()
	}
	all_unposed = taken.unposed + unposed + (actors.len() - kept).to_u32_wrap()
	moved = if (taken.matrices == 0) records else move_matrices(records, named, taken.matrices, Pose.block * blocks.to_u32_wrap(), 0)
	{ records: moved, poses: { actors, owners, unposed: all_unposed, post, named }, blocks }
}

# Add `by` to the number of the matrix in the records of `named`. A number from
# `still_matrices + end` on becomes that of the rest pose.
move_matrices : List(U8), List(U32), U32, U32, U64 -> List(U8)
move_matrices = |records, named, by, end, i|
	match named.get(i) {
		Err(_) => records
		Ok(name) => {
			at = record_bytes * (name // 2).to_u64() + 46
			own = (records.get(at) ?? 0).to_u32() + 256 * (records.get(at + 1) ?? 0).to_u32()
			number = if (own < still_matrices + end) own + by else if (name % 2 == 1) 2 else 0
			low = records.set(at, number.to_u8_wrap()) ?? crash bad_record
			next = low.set(at + 1, (number // 256).to_u8_wrap()) ?? crash bad_record
			move_matrices(next, named, by, end, i + 1)
		}
	}

bad_record : Str
bad_record = "draw: no such record"

# Dispatch the kernel over the first `blocks` of `room`, before all passes. `after` is the number
# of the matrices that the other draws of the turn took.
post_poses : Stage, Stage.Room, U64, Models.Poses, { blocks : U64, after : U32 }, Models.Handles -> (Stage, Models.Poses)
post_poses = |stage, room, records_len, { actors, owners, unposed, post, named }, { blocks, after }, set| {
	if blocks == 0 {
		(stage.with_posed({ matrices: after, unposed }), { actors, owners, unposed, post, named })
	} else {
		items = Pose.block.to_u64() * blocks
		actors_at = room.offset + to_256(records_len)
		actors_len = PoseGpu.actor_bytes * actors.len()
		# `DispatchGroups` of `core.Encoder` with 5 entries, behind the contract word that
		# `Stage.records` leaves out.
		list = post.clear()
			|> words(1, 0x001F_0205)
			|> words(set.pose.to_u32_wrap(), ((items + 63) // 64).to_u32_wrap())
			|> words(1, 1)
			|> word(5)
			|> binding(room.buffer, actors_at, actors_len)
			|> binding(set.joints, 0, 0)
			|> binding(set.keys, 0, 0)
			|> binding(room.buffer, actors_at + to_256(actors_len), 4 * blocks)
			|> binding(set.poses, 48 * (still_matrices + after).to_u64(), 48 * items)
		# A binding starts at a multiple of 256 bytes, which is a multiple of 2 blocks.
		end = after + (items.to_u32_wrap() + 15) // 16 * 16
		(stage.records(list).with_posed({ matrices: end, unposed }), { actors, owners, unposed, post: list, named })
	}
}

# A buffer, an offset and a size, of a group entry. The size 0 is the rest of the buffer.
binding : List(U8), U64, U64, U64 -> List(U8)
binding = |list, buffer, offset, size|
	list |> word(buffer.to_u32_wrap()) |> words(offset.to_u32_wrap(), 0) |> words(size.to_u32_wrap(), 0)

word : List(U8), U32 -> List(U8)
word = |list, x| x.to_u64().append_le_bytes_to(list, 4) ?? crash "draw: 4 bytes of a word"

# The coarsest level whose error is smaller than a pixel at the nearest point of the sphere.
# `scale` is the pixels of a unit of the model, at distance 1 in a perspective view.
level_of : Library.Model, F32, F32, F32, Bool -> U32
level_of = |row, scale, radius, distance2, deep| {
	fits = |error|
		if deep {
			needed = error * scale + radius
			needed * needed <= distance2
		} else {
			error * scale <= 1
		}
	if (row.lods > 3 and fits(row.e3)) 3 else if (row.lods > 2 and fits(row.e2)) 2 else if (row.lods > 1 and fits(row.e1)) 1 else 0
}

scale_of : Library.Model, U32, Look -> Vec3.Vec3
scale_of = |row, number, look|
	if number == capsule_row {
		{ x: look.sx, y: look.sy, z: look.sz }
	} else {
		{ x: look.sx * row.extent, y: look.sy * row.extent, z: look.sz * row.extent }
	}

# The first material in the low half. The high half is 1 for a capsule. An actor adds the number
# of its first matrix.
extra_of : Library.Model, U32 -> U32
extra_of = |row, number| row.material0.bitwise_and(0xFFFF) + (if (number == capsule_row) 0x1_0000 else 0)

put_record : List(U8), U32, Store.Pose3, Vec3.Vec3, U32 -> List(U8)
put_record = |list, colour, at, scale, extra|
	list
		|> floats(at.x, at.y)
		|> words(at.z.to_bits(), colour)
		|> floats(at.qx, at.qy)
		|> floats(at.qz, at.qw)
		|> floats(scale.x, scale.y)
		|> words(scale.z.to_bits(), extra)

words : List(U8), U32, U32 -> List(U8)
words = |list, a, b| a.to_u64().bitwise_or(b.to_u64().shl_wrap(32)).append_le_bytes_to(list, 8) ?? crash "draw: 8 bytes of two words"

floats : List(U8), F32, F32 -> List(U8)
floats = |list, a, b| words(list, a.to_bits(), b.to_bits())

# Sort the instances by bucket, write their slots to the frame buffer and add one item with a draw for each
# level of each model. In the main picture a level has a bucket for each step of distance. `first` is the slot of the first record: 1 + its place in units of 16 bytes. No record has slot 0.
draw_sorted : Buckets, List(U32), List(Library.Model), U32, Stage, Bool, Models.Handles -> { sort : Buckets, stage : Stage }
draw_sorted = |sort, buckets, rows, first, stage, is_caster, set| {
	steps = if (is_caster) 1 else Buckets.steps.to_u64()
	sorted = sort.sort(buckets, 4 * steps * rows.len(), |i| first + 3 * i.to_u32_wrap())
	if sorted.count() == 0 {
		{ sort: sorted, stage }
	} else {
		(s1, room) = stage.room(4, |b| sorted.put(b))
		s2 = if room.bytes == 0 {
			s1
		} else {
			start = |d| d.vertices(1, { buffer: room.buffer, offset: room.offset }).indices({ buffer: set.indices, offset: 0 }, Index32).group(2, set.records).group(3, set.posed)
			s1.draw(if (is_caster) Casters else Opaque, |d| draw_buckets(start(d), sorted, steps, rows, set, is_caster, 0, 0, nothing_bound))
		}
		{ sort: sorted, stage: s2 }
	}
}

# What the last draw of an item left bound: the pipeline, group 1 and the vertices.
Bound : { pipeline : U64, sheet : U64, vertices : U64 }

nothing_bound : Bound
nothing_bound = { pipeline: 0xFFFF_FFFF_FFFF, sheet: 0xFFFF_FFFF_FFFF, vertices: 0xFFFF_FFFF_FFFF }

draw_buckets : Stage.Draws, Buckets, U64, List(Library.Model), Models.Handles, Bool, U64, U32, Bound -> Stage.Draws
draw_buckets = |d, sorted, steps, rows, set, is_caster, bucket, start, bound|
	match rows.get(bucket // 4) {
		Err(_) => d
		Ok(row) => {
			end = sorted.end_of(steps * bucket + steps - 1)
			if end == start {
				draw_buckets(d, sorted, steps, rows, set, is_caster, bucket + 1, start, bound)
			} else {
				needed = needs(set, row, is_caster)
				d1 = draw_level(bind(d, bound, needed), row, bucket.to_u32_wrap() % 4, start, end - start)
				draw_buckets(d1, sorted, steps, rows, set, is_caster, bucket + 1, end, needed)
			}
		}
	}

needs : Models.Handles, Library.Model, Bool -> Bound
needs = |set, row, is_caster| {
	pairs = if (row.skinned) set.skinned_kinds else set.kinds
	pair = pairs.get(if (row.kind > blend_kind) 0 else row.kind.to_u64()) ?? { main: 0, cast: 0 }
	{
		pipeline: if (is_caster) pair.cast else pair.main,
		sheet: if (row.sheet == no_sheet) set.plain else set.sheets.get(row.sheet.to_u64()) ?? set.plain,
		vertices: if (row.skinned) set.skinned else set.vertices,
	}
}

bind : Stage.Draws, Bound, Bound -> Stage.Draws
bind = |d, bound, needed| {
	d1 = if (needed.pipeline == bound.pipeline) d else d.pipeline(needed.pipeline)
	d2 = if (needed.sheet == bound.sheet) d1 else d1.group(1, needed.sheet)
	if (needed.vertices == bound.vertices) d2 else d2.vertices(0, { buffer: needed.vertices, offset: 0 })
}

draw_level : Stage.Draws, Library.Model, U32, U32, U32 -> Stage.Draws
draw_level = |d, row, level, first_instance, instances| {
	range = match level {
		0 => row.l0
		1 => row.l1
		2 => row.l2
		_ => row.l3
	}
	d.draw_indexed({ indices: range.count, instances, first_index: range.first, base_vertex: row.base, first_instance })
}

# One item for each blended instance, because the stage sorts items by their distance.
draw_glass : Stage, List(Models.Glass), List(Library.Model), U32, Models.Handles -> Stage
draw_glass = |stage, glass, rows, first, set| {
	# With a branch for an empty list, --opt=speed copies the frame buffer here. An empty room
	# has 0 bytes too.
	(s1, room) = stage.room(4, |b| put_glass_slots(b, glass, 0, first))
	if (room.bytes == 0) s1 else draw_panes(s1, glass, rows, room, set, 0)
}

put_glass_slots : Stage.Bytes, List(Models.Glass), U64, U32 -> Stage.Bytes
put_glass_slots = |b, glass, i, first|
	match glass.get(i) {
		Ok(g) => put_glass_slots(b.u32(first + g.slot), glass, i + 1, first)
		Err(_) => b
	}

draw_panes : Stage, List(Models.Glass), List(Library.Model), Stage.Room, Models.Handles, U64 -> Stage
draw_panes = |stage, glass, rows, room, set, i|
	match glass.get(i) {
		Err(_) => stage
		Ok(g) => match rows.get(g.bucket.to_u64() // 4) {
			Err(_) => draw_panes(stage, glass, rows, room, set, i + 1)
			Ok(row) => {
				s1 = stage.draw(
					Blend(g.distance),
					|d|
						d
							.vertices(1, { buffer: room.buffer, offset: room.offset })
							.indices({ buffer: set.indices, offset: 0 }, Index32)
							.group(2, set.records)
							.group(3, set.posed)
							|> bind(nothing_bound, needs(set, row, Bool.False))
							|> draw_level(row, g.bucket % 4, i.to_u32_wrap(), 1),
				)
				draw_panes(s1, glass, rows, room, set, i + 1)
			}
		}
	}

# ---- Tests

# Pack 1 has four models: 0 opaque with three levels, 1 cutout with textures, 2 blend, 3 with a
# skeleton of 9 joints. Their materials start at 2, 3, 4 and 5. Clip 0 has 5 poses in a second,
# clip 1 has 2, and clip 2 is for another skeleton. Pack 2 is not loaded.
test_library : {} -> Library
test_library = |{}| {
	part = |len| { file: 0, at: 0, len, size: len, codec: Raw }
	model = { cx: 0, cy: 0, cz: 0, radius: 1, extent: 2, kind: 0, sheet: no_sheet, first_vertex: 0, skinned: Bool.False, casts: Bool.True, first_material: 2, first_joint: 0, joints: 0, lods: [{ first_index: 0, index_count: 30, error: 0, hero_count: 0 }], sockets: [] }
	sheet = { width: 4, height: 4, layers: 1, variants: [{ variant: Plain, format: Rgba8Srgb, levels: 1, layers: [part(64)] }] }
	models = [
		{ ..model, lods: [{ first_index: 0, index_count: 30, error: 0, hero_count: 0 }, { first_index: 30, index_count: 21, error: 0.1, hero_count: 0 }, { first_index: 51, index_count: 12, error: 0.4, hero_count: 0 }] },
		{ ..model, kind: 1, sheet: 0, first_material: 3 },
		{ ..model, kind: 2, first_material: 4, casts: Bool.False },
		{ ..model, skinned: Bool.True, first_material: 5, first_joint: 3, joints: 9, sockets: [{ joint: 8, x: 1, y: 2, z: 3, qx: 0, qy: 0, qz: 0.6, qw: 0.8 }] },
	]
	clip = { seconds: 1, loops: Bool.True, joints: 9, keys_per_second: 4, first_key: 10, samples: 5, extent: 6, markers: [] }
	pack = {
		name: "test",
		ids: 0,
		needs: [],
		files: [{ variant: Any, path: "test", size: 4096 }],
		blocks: [{ pool: Vertices, count: 100, section: part(2000) }, { pool: Skinned, count: 10, section: part(280) }, { pool: Indices, count: 63, section: part(252) }, { pool: Materials, count: 6, section: part(384) }, { pool: Joints, count: 12, section: part(768) }, { pool: Keys, count: 100, section: part(1600) }],
		sheets: [sheet],
		models,
		images: [],
		sounds: [],
		fonts: [],
		clips: [clip, { ..clip, first_key: 55, samples: 2, keys_per_second: 1 }, { ..clip, joints: 8 }],
		data: [],
	}
	bytes = Pack.write_index({ packs: [pack, { ..pack, name: "test2" }] }) ?? []
	start = Library.new(Library.defaults).builtin(Models.built_in({}))
	library = (start.indexed(bytes) ?? start).want({ owner: 1, pack: { id: 1, ids: 0 }, priority: 1 })
	library.next().map_ok(|job| library.begin(job).finish(job, Ok({ clips: [], data: [], textures: job.sheets.map(|_| 9) }))).ok_or(library)
}

test_handles : Models.Handles
test_handles = {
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

# The eye is at z = -10 and looks along z. One cascade reaches 40.
test_stage : Stage.Config -> Stage
test_stage = |config|
	Stage.new(config)
		.install(Stage.no_parts)
		.turn()
		.begin(Deep({ eye: { x: 0, y: 0, z: -10 }, target: Vec3.zero, up: { x: 0, y: 1, z: 0 }, fovy: 1, near: 0.1, far: 1000 }), { width: 100, height: 100, scale: 1 })
		.light(Sun({ toward: { x: 0, y: 1, z: 0 }, colour: { x: 1, y: 1, z: 1 }, casts: Bool.True }))

test_config : Stage.Config
test_config = { ..Stage.light_solid, frame_bytes: 65536, shadows: Cascades({ count: 1, size: 16, far: 40 }) }

still : F32, F32, F32 -> Store.Pose3
still = |x, y, z| { x, y, z, qx: 0, qy: 0, qz: 0, qw: 1 }

pack_model : U32 -> Look
pack_model = |i| Look.model({ id: 65536 + i })

# The command list of a frame with these instances.
frame : Stage.Config, List((Look, Store.Pose3)) -> List(U8)
frame = |config, instances| {
	s1 = test_stage(config)
	models = instances.fold(Models.new(1).begin(test_library({}), s1.eye_of()), |m, (look, at)| m.one(look, at))
	(_, s2) = models.draw(s1, test_handles)
	s2.finish().commands()
}

word_at : List(U8), U64 -> U32
word_at = |list, at| U32.from_le_bytes(list, at) ?? 0

# The records of a pass: 0 the shadows, 1 the main pass. Without the passes themselves.
pass_of : List(U8), U64 -> List(List(U32))
pass_of = |list, number| {
	var $at = 4.U64
	var $pass = 0.U64
	var $out = []
	while $at < list.len() {
		head = word_at(list, $at)
		op = head.bitwise_and(0xFFFF)
		size = if (head < 65536) word_at(list, $at + 4) else head.shr_zf_wrap(16)
		if op == 0x0101 {
			$pass = $pass + 1
		} else if $pass == number + 1 and op != 0x0102 {
			start = $at
			$out = $out.append(List.repeat(0.U32, size.to_u64()).map_with_index(|_, i| if (i == 0) op else word_at(list, start + 4 * i)))
		}
		$at = $at + 4 * size.max(1).to_u64()
	}
	$out
}

only : List(List(U32)), U32 -> List(List(U32))
only = |records, op| records.keep_if(|r| r.first() == Ok(op)).map(|r| r.drop_first(1))

# The indexed draws of a pass: indices, instances, first index, base vertex, first instance.
draws_of : List(U8), U64 -> List(List(U32))
draws_of = |list, number| only(pass_of(list, number), 0x0108)

# The numbers of the instances in the order of the slots of the first item of a pass.
order_of : List(U8), U64, U64 -> List(U32)
order_of = |list, number, count| {
	slots = only(pass_of(list, number), 0x0105).keep_if(|r| r.first() == Ok(1))
	place = slots.first().ok_or([]).get(2).ok_or(0).to_u64()
	first = 512 // 16 + 1
	List.repeat(0.U32, count).map_with_index(|_, i| (word_at(list, 28 + place + 4 * i) - first) // 3)
}

# The sort groups the instances by model and keeps their order in a model.
expect {
	at = |x| still(x, 0, 0)
	list = frame(test_config, [(pack_model(1), at(0)), (Look.box(1, 1, 1, 0), at(1)), (pack_model(1), at(2)), (Look.box(1, 1, 1, 0), at(-1)), (pack_model(1), at(-2))])
	(order_of(list, 1, 5), order_of(list, 0, 5)) == ([1, 3, 0, 2, 4], [1, 3, 0, 2, 4])
		and draws_of(list, 1).map(|d| (d.get(1), d.get(4))) == [(Ok(2), Ok(0)), (Ok(3), Ok(2))]
}

# In the picture the near instances of a level come first, in one draw. A shadow keeps the order of the calls.
expect {
	list = frame(test_config, [20, 5, 5.1, -3, 9].map(|z| (Look.box(1, 1, 1, 0), still(0, 0, z))))
	(order_of(list, 1, 5), order_of(list, 0, 5)) == ([3, 1, 2, 4, 0], [0, 1, 2, 3, 4]) and draws_of(list, 1).map(|d| d.get(1)) == [Ok(5)]
}

# A model of a pack that is not loaded, and an unknown one, are boxes.
expect {
	list = frame(test_config, [(Look.model({ id: 2 * 65536 + 1 }), still(0, 0, 0)), (Look.model({ id: 9 * 65536 }), still(1, 0, 0))])
	draws_of(list, 1) == [[36, 2, 0, 0, 0]]
}

# `absent` names the model of a box that stands for it, and not a box of the game. The next frame starts anew.
expect {
	library = test_library({})
	eye = test_stage(test_config).eye_of()
	began = Models.new(1).begin(library, eye)
	with_model = |model| began.one(Look.box(1, 1, 1, 0), still(0, 0, 0)).one(Look.model(model), still(0, 0, 0))
	missing = with_model({ id: 131073 })
	(with_model({ id: 65536 }).absent(), missing.absent(), missing.begin(library, eye).absent()) == (0, 131073, 0)
}

# Before the first load there are the built-in models.
expect {
	library = Library.new(Library.defaults).builtin(Models.built_in({}))
	s1 = test_stage(test_config)
	(_, s2) = Models.new(1).begin(library, s1.eye_of()).one(pack_model(0), still(0, 0, 0)).draw(s1, test_handles)
	draws_of(s2.finish().commands(), 1) == [[36, 1, 0, 0, 0]]
}

# Pipeline, group 1 and vertices change only when the next model needs others. A model with a
# skeleton has its own vertices and pipelines.
expect {
	list = frame(test_config, [(pack_model(3), still(0, 0, 0)), (pack_model(1), still(0, 0, 0)), (Look.ball(1, 0), still(0, 0, 0)), (Look.box(1, 1, 1, 0), still(0, 0, 0))])
	records = pass_of(list, 1)
	only(records, 0x0103) == [[30], [32], [40]]
		and only(records, 0x0104).keep_if(|r| r.first() == Ok(1)).map(|r| r.get(1)) == [Ok(50), Ok(51), Ok(50)]
		and only(records, 0x0105).keep_if(|r| r.first() == Ok(0)).map(|r| r.get(1)) == [Ok(20), Ok(21)]
		and only(pass_of(list, 0), 0x0103) == [[31], [33], [41]]
}

# The level is the coarsest one whose error is smaller than a pixel. The scale of the look counts.
expect {
	indices = |z, scale| draws_of(frame(test_config, [(pack_model(0).scale(scale), still(0, 0, z))]), 1).map(|d| d.get(0))
	# A pixel is 1 / 91.5 of the distance: 0.1 needs a distance of 9.2 + 1, and 0.4 of 36.6 + 1.
	indices(-5, 1) == [Ok(30)] and indices(0, 1) == [Ok(30)] and indices(1, 1) == [Ok(21)] and indices(27, 1) == [Ok(21)] and indices(28, 1) == [Ok(12)] and indices(40, 2) == [Ok(21)]
}

# In a flat view the distance does not count: 0.1 is a pixel at 10 pixels a unit.
expect {
	row = Library.models_of(test_library({})).get(5) ?? {
		crash "the row"
	}
	level_of(row, 10, 1, 0, Bool.False) == 1 and level_of(row, 11, 1, 0, Bool.False) == 0 and level_of(row, 2, 1, 0, Bool.False) == 2
}

# A model behind the eye casts a shadow into the picture. One that is too far does nothing.
expect {
	behind = frame(test_config, [(Look.box(1, 1, 1, 0), still(0, 0, -30))])
	far = frame(test_config, [(Look.box(1, 1, 1, 0), still(0, 0, -80))])
	(draws_of(behind, 0).len(), draws_of(behind, 1).len(), draws_of(far, 0).len()) == (1, 0, 0)
}

# Without shadows, an instance outside of the picture is not counted.
expect {
	s1 = test_stage({ ..test_config, shadows: NoShadows })
	count_at = |z| Models.new(1).begin(test_library({}), s1.eye_of()).one(Look.box(1, 1, 1, 0), still(0, 0, z)).count()
	# The eye is inside of the sphere of the second box, which ends before the near plane.
	[count_at(-30), count_at(-11.68), count_at(0)] == [0, 0, 1]
}

# The casters are those around `shadow_at`, also where that is far from the eye.
expect {
	view = { ..test_stage(test_config).eye_of(), shadow_at: { x: 0, y: 0, z: -80 }, shadow_far: 10 }
	count_at = |z| Models.new(1).begin(test_library({}), view).one(Look.box(1, 1, 1, 0), still(0, 0, z)).count()
	[count_at(-30), count_at(-80), count_at(-89)] == [0, 1, 1]
}

# Blended models are drawn one by one, the far one first, after the others, and cast no shadow
# when their model does not.
expect {
	list = frame(test_config, [(pack_model(2), still(0, 0, -5)), (Look.box(1, 1, 1, 0), still(0, 0, 0)), (pack_model(2), still(0, 0, 5))])
	pane_slots = only(pass_of(list, 1), 0x0105).keep_if(|r| r.first() == Ok(1)).last().ok_or([]).get(2).ok_or(0).to_u64() + 28
	first = 512 // 16 + 1
	(word_at(list, pane_slots), word_at(list, pane_slots + 4)) == (first, first + 6)
		and only(pass_of(list, 1), 0x0103) == [[30], [34], [34]]
		and draws_of(list, 1).map(|d| (d.get(1), d.get(4))) == [(Ok(1), Ok(0)), (Ok(1), Ok(1)), (Ok(1), Ok(0))]
		and draws_of(list, 0).len() == 1
}

# The 12 words of a record. The extent of the model is in the scale, and its first material in
# the last word.
expect {
	at = { x: 1, y: 2, z: 3, qx: 0.1, qy: 0.2, qz: 0.3, qw: 0.4 }
	bytes = Models.record([], test_library({}), { ..pack_model(1), colour: 0x1234_5678, sx: 1, sy: 2, sz: 3 }, at)
	floats_of = [1.F32, 2, 3, 0, 0.1, 0.2, 0.3, 0.4, 2, 4, 6].map(|x| x.to_bits())
	words_of = List.repeat(0.U32, bytes.len() // 4).map_with_index(|_, i| word_at(bytes, 4 * i))
	words_of == (floats_of.set(3, 0x1234_5678) ?? []).append(3)
}

# A capsule keeps its radius and half length, and has no material.
expect {
	bytes = Models.record([], test_library({}), Look.capsule(0.5, 3, 0), still(0, 0, 0))
	[32.U64, 36, 40, 44].map(|i| word_at(bytes, i)) == [(0.5.F32).to_bits(), (3.F32).to_bits(), (0.5.F32).to_bits(), 0x1_FFFF]
}

# A store, between its last two steps.
TestProp := { x : F32 }.{
	pose3 : TestProp -> Store.Pose3
	pose3 = |p| still(p.x, 0, 0)

	look : TestProp -> Look
	look = |_| Look.box(1, 1, 1, 0)
}

expect {
	store = Store.with_capacity3(1).spawn3(TestProp.({ x: 1 })).0.snapshot3().each({}, |p, _| TestProp.({ x: p.x + 1 }))
	s1 = test_stage(test_config)
	(_, s2) = Models.new(1).begin(test_library({}), s1.eye_of()).batch(store, 0.5).draw(s1, test_handles)
	word_at(s2.finish().commands(), 28 + 512) == (1.5.F32).to_bits()
}

# `draw` without instances adds nothing, and instances without `begin` are ignored.
expect {
	s1 = test_stage(test_config)
	(m, s2) = Models.new(1).one(Look.box(1, 1, 1, 0), still(0, 0, 0)).draw(s1, test_handles)
	(m2, s3) = m.begin(test_library({}), s1.eye_of()).draw(s2, test_handles)
	m2.one(Look.box(1, 1, 1, 0), still(0, 0, 0)).count() == 0 and s3.finish().stats().items == 0
}

# A second frame starts empty: the sort leaves no counts behind.
expect {
	s1 = test_stage(test_config)
	fill_one = |m| m.begin(test_library({}), s1.eye_of()).one(Look.box(1, 1, 1, 0), still(0, 0, 0))
	(m1, _) = fill_one(Models.new(1)).draw(s1, test_handles)
	(_, s2) = fill_one(m1).draw(s1, test_handles)
	draws_of(s2.finish().commands(), 1) == [[36, 1, 0, 0, 0]]
}

# A frame that ends with `skip` takes and draws nothing more, and the next one draws again.
expect {
	s1 = test_stage(test_config)
	box = |m| m.one(Look.box(1, 1, 1, 0), still(0, 0, 0))
	skipped = box(Models.new(1).begin(test_library({}), s1.eye_of())).skip()
	(m2, s2) = box(skipped).draw(s1, test_handles)
	(_, s3) = box(m2.begin(test_library({}), s1.eye_of())).draw(s1, test_handles)
	box(skipped).count() == 1 and s2.finish().stats().items == 0 and draws_of(s3.finish().commands(), 1) == [[36, 1, 0, 0, 0]]
}

# A frame buffer that is too small for the records draws nothing.
expect {
	s1 = test_stage({ ..test_config, frame_bytes: 8192 })
	many = List.repeat(0.U64, 200).fold(Models.new(1).begin(test_library({}), s1.eye_of()), |m, _| m.one(Look.box(1, 1, 1, 0), still(0, 0, 0)))
	(_, s2) = many.draw(s1, test_handles)
	s2.finish().stats().items == 0 and s2.stats().dropped == 1
}

# The kit and the handles agree on their places.
expect {
	kit = Models.kit(test_config, Library.defaults)
	from = |base, n| List.repeat(0.U64, n).map_with_index(|_, i| base + i)
	set = Models.handles({ ..Stage.no_parts, records: 9 }, { pipelines: from(100, kit.shapes.len()), buffers: from(200, 7), textures: [300], samplers: [400], groups: [500, 501] }, 600)
	shape_at = |pipeline| kit.shapes.get(pipeline - 100) ?? {
		crash "a pipeline"
	}
	entry = |pair| (shape_at(pair.main).fragment, shape_at(pair.cast).fragment, shape_at(pair.cast).color_targets.len())
	vertex_entries = |pairs| pairs.map(|pair| (shape_at(pair.main).vertex, shape_at(pair.cast).vertex))
	expected = [("fragment", "", 0), ("fragment_cutout", "cast_cutout", 0), ("fragment_blend", "", 0)]
	strides = |pairs| pairs.map(|pair| shape_at(pair.main).buffers.map(|b| b.stride))
	set.kinds.map(entry) == expected
		and set.skinned_kinds.map(entry) == expected
		and vertex_entries(set.kinds) == List.repeat(("vertex", "vertex"), 3)
		and vertex_entries(set.skinned_kinds) == List.repeat(("vertex_skinned", "vertex_skinned"), 3)
		and strides(set.kinds) == List.repeat([20, 4], 3)
		and strides(set.skinned_kinds) == List.repeat([28, 4], 3)
		and kit.buffers.map(|b| b.size) == [262144 * 20, 65536 * 28, 1048576 * 4, 4096 * 64, 4096 * 64, 262144 * 16, 65536 * 48]
		and (set.vertices, set.skinned, set.indices, set.materials) == (200, 201, 202, 203)
		and (set.joints, set.keys, set.poses) == (204, 205, 206)
		and (set.blank, set.sampler, set.plain, set.records, set.posed, set.pose) == (300, 400, 500, 9, 501, 600)
}

# `Flat` has no pipelines, and then nothing is drawn.
expect {
	flat = { ..test_config, picture: Flat }
	kit = Models.kit(flat, Library.defaults)
	set = Models.handles(Stage.no_parts, { pipelines: [], buffers: [1, 2, 3, 4], textures: [5], samplers: [6], groups: [] }, 0)
	s1 = test_stage(flat)
	(_, s2) = Models.new(1).begin(test_library({}), s1.eye_of()).one(Look.box(1, 1, 1, 0), still(0, 0, 0)).draw(s1, set)
	kit.shapes.is_empty() and kit.groups.is_empty() and s2.finish().stats().items == 0
}

# A base sheet takes the linear sheets after it as normal and roughness maps, and a list of
# slots grows as needed.
expect {
	sheet = |slot, format| { sheet: { slot, width: 4, height: 4, layers: 1, levels: 1, first: 0, format }, texture: 900 + slot.to_u64() }
	sheets = [sheet(3, Rgba8Srgb), sheet(4, Rgba8), sheet(5, Rgba8), sheet(6, Bc7Srgb), sheet(7, Astc4x4Srgb), sheet(8, Bc5)]
	kit = Models.sheet_kit(test_config, test_handles, sheets, 1)
	maps = kit.groups.map(|g| g.entries.drop_first(2))
	blank = OldTex(25)
	set = Models.with_sheets(test_handles, sheets, { pipelines: [1], buffers: [], textures: [], samplers: [], groups: [60, 61, 62, 63, 64, 65] })
	maps == [
		[OldTex(903), OldTex(904), OldTex(905)],
		[OldTex(904), OldTex(905), blank],
		[OldTex(905), blank, blank],
		[OldTex(906), blank, blank],
		[OldTex(907), OldTex(908), blank],
		[OldTex(908), blank, blank],
	]
		and set.sheets == [51, 0, 0, 60, 61, 62, 63, 64, 65]
}

# Sheets with small levels only get a sampler that stays off the levels that are missing in any of
# their maps. With `blur` the limit comes down, and 0 takes the sampler of all levels.
expect {
	sheet = |first, format| { sheet: { slot: 0, width: 256, height: 256, layers: 1, levels: 9, first, format }, texture: 900 }
	sheets = [sheet(2, Rgba8Srgb), sheet(3, Rgba8), sheet(0, Rgba8Srgb), sheet(3, Rgba8Srgb), sheet(0, Rgba8Srgb), sheet(0, Rgba8), sheet(2, Rgba8)]
	seen = |blur| {
		kit = Models.sheet_kit(test_config, test_handles, sheets, blur)
		(kit.groups.map(|g| g.entries.get(1) ?? Buf(0)), kit.samplers.map(|s| (4 * (s.?lod_min ?? 0)).to_u32_wrap()))
	}
	all = OldSamp(test_handles.sampler)
	seen(1) == ([Samp(0), Samp(0), all, Samp(0), Samp(1), Samp(1), Samp(1)], [12, 8])
		and seen(0.5) == ([Samp(0), Samp(0), all, Samp(0), Samp(1), Samp(1), Samp(1)], [6, 4]) and seen(0) == (List.repeat(all, 7), [])
}

# The built-in meshes go to the start of the buffers, also in a turn without a picture.
expect {
	list = Models.fill(Stage.new(test_config).turn(), test_handles).finish().commands()
	built = Models.built_in({})
	second = 4 + 4 * word_at(list, 8).to_u64()
	built.models.len() == Library.builtin_models.to_u64()
		and (word_at(list, 12), word_at(list, 24)) == (20, built.vertices * 20)
		and (word_at(list, second + 8), word_at(list, second + 20)) == (22, built.indices * 4)
}

# ---- Tests of the actors

clip_of : U32 -> Handle.Clip
clip_of = |i| { id: 65536 + i, seconds: 1, loops: Bool.True }

hand : Handle.Socket
hand = { model: 65539, index: 0 }

# A frame that `f` fills.
acted : (Models -> Models) -> { models : Models, list : List(U8) }
acted = |f| {
	s1 = test_stage(test_config)
	(models, s2) = f(Models.new(1).begin(test_library({}), s1.eye_of())).draw(s1, test_handles)
	{ models, list: s2.finish().commands() }
}

# An actor of model `i` at x = 0.
act : Models, U32, Anim -> (Models, Models.Actor)
act = |m, i, anim| m.actor(pack_model(i), anim.shown(1), still(0, 0, 0))

dispatches : List(U8) -> List(List(U32))
dispatches = |list| {
	var $at = 4.U64
	var $out = []
	while $at < list.len() {
		head = word_at(list, $at)
		size = if (head < 65536) word_at(list, $at + 4) else head.shr_zf_wrap(16)
		start = $at
		if head.bitwise_and(0xFFFF) == 0x0205 {
			$out = $out.append(List.repeat(0.U32, size.to_u64() - 1).map_with_index(|_, i| word_at(list, start + 4 + 4 * i)))
		}
		$at = $at + 4 * size.max(1).to_u64()
	}
	$out
}

# The last word of record `i`: the number of a matrix, and the material.
extra_at : List(U8), U64 -> (U32, U32)
extra_at = |list, i| {
	word_there = word_at(list, 28 + 512 + 48 * i + 44)
	(word_there.shr_zf_wrap(16), word_there.bitwise_and(0xFFFF))
}

# Two actors of 9 joints take two blocks of 8 matrices each, after the 16 that stay. The kernel
# reads the actors behind the records, and the owners of the blocks behind the actors.
expect {
	{ models, list } = acted(
		|m| {
			(m1, _) = act(m, 3, Anim.start(clip_of(0)))
			act(m1, 3, Anim.start(clip_of(1)).advance(0.25)).0
		},
	)
	actor_at = |i| PoseGpu.actor_at(list, 28 + 512 + 256 + PoseGpu.actor_bytes * i)
	(one, two) = (actor_at(0), actor_at(1))
	owners = [0.U64, 1, 2, 3].map(|i| word_at(list, 28 + 512 + 512 + 4 * i))
	dispatches(list) == [[70, 1, 1, 1, 5, 0, 768, 0, 152, 0, 27, 0, 0, 0, 0, 28, 0, 0, 0, 0, 0, 1024, 0, 16, 0, 29, 768, 0, 1536, 0]]
		and (extra_at(list, 0), extra_at(list, 1)) == ((16, 5), (32, 5)) and owners == [0, 0, 1, 1]
		and (one.first, one.first_joint, one.joints, one.shrink, one.base_a, one.base_b) == (0, 3, 9, 0.5, 10, 19)
		and (two.first, two.base_a, two.base_b, two.base_t, two.base_extent) == (16, 55, 64, 0.25, 6)
		and (one.from_weight, one.over_weight, models.unposed()) == (0, 0, 0)
		and only(pass_of(list, 1), 0x0104).keep_if(|r| r.first() == Ok(3)) == [[3, 52, 0]]
		and only(pass_of(list, 1), 0x0103) == [[40]]
}

# The two poses around a time. The last pose of a clip has no next one.
expect {
	at = |time| {
		s = sample_of(test_library({}), 9, { clip: 65536, time, weight: 1 })
		(s.a, s.b, s.t)
	}
	at(0) == (10, 19, 0) and at(0.375) == (19, 28, 0.5) and at(1) == (46, 46, 0) and at(7) == (46, 46, 0) and at(-1) == (10, 19, 0)
}

# A fade and an overlay come from their own clips.
expect {
	anim = Anim.start(clip_of(0)).play(clip_of(1), 1).overlay(clip_of(0), { mask: { groups: 4 }, fade: 0.5 }).advance(0.25)
	{ list, .. } = acted(|m| act(m, 3, anim).0)
	one = PoseGpu.actor_at(list, 28 + 512 + 256)
	(one.base_a, one.from_a, one.from_weight, one.over_a, one.over_weight, one.mask, one.over_extent) == (55, 19, 0.75, 19, 0.5, 4, 6)
}

# The rest pose: a clip that is not loaded, one for another skeleton, and a model without a
# skeleton. The old clip goes on while the new one is not loaded.
expect {
	far : Handle.Clip
	far = { id: 2 * 65536, seconds: 1, loops: Bool.True }
	matrix_of = |i, anim| {
		{ list, .. } = acted(|m| act(m, i, anim).0)
		(extra_at(list, 0).0, dispatches(list).len())
	}
	matrix_of(3, Anim.start(far)) == (0, 0) and matrix_of(3, Anim.start(clip_of(2))) == (0, 0) and matrix_of(0, Anim.start(clip_of(0))) == (0, 0)
		and matrix_of(3, Anim.start(clip_of(0)).play(far, 1)) == (16, 1)
}

# A second frame has its own actors only.
expect {
	s1 = test_stage(test_config)
	one_actor = |m| act(m.begin(test_library({}), s1.eye_of()), 3, Anim.start(clip_of(0))).0.draw(s1, test_handles)
	(m1, first) = one_actor(Models.new(1))
	(_, second) = one_actor(m1)
	second.finish().commands() == first.finish().commands()
}

# Two draws of a turn with the same handles, begun before either is drawn. The matrices of the
# second one come after the 2 blocks of the first, in the records and in the kernel, also those
# of a model in a hand. `draw_two` gives the numbers of the matrices in the last records.
draw_two : U32, (Models -> Models), (Models -> Models) -> { first : Models, second : Models, list : List(U8) }
draw_two = |full, f, g| {
	s1 = test_stage(test_config).with_posed({ matrices: full, unposed: 0 })
	begun = |fill_in| fill_in(Models.new(1).begin(test_library({}), s1.eye_of()))
	(one, two) = (begun(f), begun(g))
	(first, s2) = one.draw(s1, test_handles)
	(second, s3) = two.draw(s2, test_handles)
	{ first, second, list: s3.finish().commands() }
}

# The high half of the last word of record `i`.
number_at : Models, U64 -> U32
number_at = |m, i| (m.records.get(48 * i + 46) ?? 0).to_u32() + 256 * (m.records.get(48 * i + 47) ?? 0).to_u32()

# Where a dispatch writes: the offset and the size of its last binding.
written : List(U8) -> List((U32, U32))
written = |list| dispatches(list).map(|d| (d.get(26) ?? 0, d.get(28) ?? 0))

armed : Models -> Models
armed = |m| {
	(m1, to) = act(m, 3, Anim.start(clip_of(1)))
	m1.attach(to, hand, pack_model(0))
}

expect {
	{ first, second, list } = draw_two(0, |m| act(m, 3, Anim.start(clip_of(0))).0, |m| act(armed(m), 3, Anim.start(clip_of(0))).0)
	number_at(first, 0) == 16
		and [0, 1, 3].map(|i| number_at(second, i)) == [32, 40, 48]
		and written(list) == [(768, 768), (1536, 1536)]
		and (first.unposed(), second.unposed()) == (0, 0)
}

# An actor of 3 blocks takes 4, because the binding of the next draw starts at a multiple of 256.
expect {
	three = |m| act(act(act(m, 3, Anim.start(clip_of(0))).0, 3, Anim.start(clip_of(0))).0, 3, Anim.start(clip_of(0))).0
	odd = { matrices: 0, unposed: 0 }
	(s2, _) = post_poses(test_stage(test_config), { buffer: 1, offset: 0, bytes: 1024 }, 48, three(Models.new(1).begin(test_library({}), test_stage(test_config).eye_of())).poses, { blocks: 3, after: 16 }, test_handles)
	s2.posed() == { ..odd, matrices: 48 }
}

# The last two blocks of the buffer are free. The first actor of the second draw takes them. The
# others and the model in the hand of one of them stand in the rest pose, and `unposed` counts
# the actors of both draws. A draw after that has no room at all.
expect {
	one_actor = |m| act(m, 3, Anim.start(clip_of(0))).0
	{ first, second, list } = draw_two(65520 - 32, one_actor, |m| armed(one_actor(m)))
	none = draw_two(65520, |m| m.one(pack_model(0), still(0, 0, 0)), armed)
	(number_at(first, 0), first.unposed()) == (65504, 0)
		and [0, 1, 2].map(|i| number_at(second, i)) == [65520, 0, 2]
		and second.unposed() == 1
		and written(list) == [(48 * 65504, 768), (48 * 65520, 768)]
		and ([0, 1].map(|i| number_at(none.second, i)), none.second.unposed(), dispatches(none.list).len()) == ([0, 2], 1, 0)
}

# The actors without room of a draw count in the draws after it, also in one of no actors.
expect {
	one_actor = |m| act(m, 3, Anim.start(clip_of(0))).0
	(draws, empty) = (draw_two(65520, one_actor, one_actor), draw_two(65520, one_actor, |m| m))
	(draws.first.unposed(), draws.second.unposed(), empty.second.unposed()) == (1, 2, 1)
}

# An actor that is not in the picture and casts no shadow has no matrices.
expect {
	{ models, list } = acted(|m| m.actor(pack_model(3), Anim.start(clip_of(0)).shown(1), still(0, 0, -80)).0)
	models.count() == 0 and dispatches(list).is_empty()
}

# The buffer has room for 65520 joints, so 4095 actors of two blocks. The next ones stand in
# their rest pose and are counted, and a new frame starts at 0.
expect {
	library = test_library({})
	row = Library.models_of(library).get(8) ?? {
		crash "the row"
	}
	shown = Anim.start(clip_of(0)).shown(1)
	fill_up = |poses, n| if (n == 0) (poses, 0) else {
		(next, first) = pose_in(poses, library, row, shown)
		if (n == 1) (next, first) else fill_up(next, n - 1)
	}
	(full, last) = fill_up(Models.new(1).poses, 4095)
	(over, none) = pose_in(full, library, row, shown)
	(over2, _) = pose_in(over, library, row, shown)
	(_, plain) = pose_in(Models.new(1).poses, library, { ..row, skinned: Bool.False }, shown)
	m = { ..Models.new(1), poses: over2 }
	(last, full.unposed, none, plain, over2.actors.len()) == (16 + 4094 * 16, 0, 0, 0, 4095) and m.unposed() == 2
		and m.begin(library, test_stage(test_config).eye_of()).unposed() == 0
}

# An attached model has the place of the actor, the matrix of its joint, its own colour and
# material, and a second record. Its item draws one instance.
expect {
	{ models, list } = acted(
		|m| {
			(m1, to) = m.actor(pack_model(3).scale(3), Anim.start(clip_of(0)).shown(1), still(1, 0, 0))
			m1.attach(to, hand, pack_model(0).tint(0x1234_5678).scale(0.5))
		},
	)
	rows = [0.U64, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11].map(|i| F32.from_bits(word_at(list, 28 + 512 + 96 + 4 * i)))
	# The turn of 2 * atan(3 / 4) about z has the cosine 0.28 and the sine 0.96. The mesh has
	# the extent 2 and the scale 0.5, and the positions are parts of the extent 2.
	expected = [0.14, -0.48, 0, 0.5, 0.48, 0.14, 0, 1, 0, 0, 0.5, 1.5]
	same = rows.map2(expected, |a, b| (a - b).abs() < 0.0001).fold(True, |ok, one| ok and one)
	same and extra_at(list, 1) == (24, 2) and word_at(list, 28 + 512 + 48 + 12) == 0x1234_5678
		and word_at(list, 28 + 512 + 48) == (1.F32).to_bits() and word_at(list, 28 + 512 + 48 + 32) == (6.F32).to_bits()
		and models.count() == 3 and draws_of(list, 1).map(|d| d.get(1)) == [Ok(1), Ok(1)] and draws_of(list, 0).len() == 2
}

# Behind an attached model the records go on at their own places.
expect {
	{ list, .. } = acted(
		|m| {
			(m1, to) = act(m, 3, Anim.start(clip_of(0)))
			m1.attach(to, hand, pack_model(0)).one(Look.box(1, 1, 1, 0), still(1, 0, 0))
		},
	)
	(order_of(list, 1, 3), order_of(list, 0, 3)) == ([3, 1, 0], [3, 1, 0])
}

# In the rest pose the identities take the place of the joints. Nothing is attached to an actor
# that is not drawn, on an unknown socket, and no model with a skeleton is attached.
expect {
	count_of = |to_z, socket, look| {
		{ models, list } = acted(
			|m| {
				(m1, to) = m.actor(pack_model(3), Anim.start(clip_of(2)).shown(1), still(0, 0, to_z))
				m1.attach(to, socket, look)
			},
		)
		(models.count(), extra_at(list, 1).0)
	}
	count_of(0, hand, pack_model(0)) == (3, 2) and count_of(-80, hand, pack_model(0)).0 == 0 and count_of(0, { ..hand, index: 1 }, pack_model(0)).0 == 1 and count_of(0, hand, pack_model(3)).0 == 1
}

# A capsule on a joint keeps its radius and its half length.
expect {
	{ list, .. } = acted(
		|m| {
			(m1, to) = act(m, 3, Anim.start(clip_of(0)))
			m1.attach(to, hand, Look.capsule(0.5, 3, 0))
		},
	)
	at = |i| F32.from_bits(word_at(list, 28 + 512 + 96 + 4 * i))
	extra_at(list, 1).0 == 24 and (at(0) - 0.28 / 2).abs() < 0.0001 and (at(1) + 0.96 * 3.5 / 2).abs() < 0.0001 and at(10) == 0.5
}

# A store of actors, each with a model in its hand.
TestActor := { x : F32, anim : Anim }.{
	pose3 : TestActor -> Store.Pose3
	pose3 = |p| still(p.x, 0, 0)

	look : TestActor -> Look
	look = |_| pack_model(3)

	anim : TestActor -> Anim
	anim = |p| p.anim
}

expect {
	store = Store.with_capacity3(2).spawn3(TestActor.({ x: 1, anim: Anim.start(clip_of(0)).advance(0.5) })).0.spawn3(TestActor.({ x: 2, anim: Anim.start(clip_of(0)) })).0
	plain = acted(|m| m.actors(store, 0.5))
	dressed = acted(|m| m.actors_with(store, 0.5, |now, _, to| now.attach(to, hand, pack_model(0))))
	first = |list, count| PoseGpu.actor_at(list, 28 + 512 + count * 256).base_a
	plain.models.count() == 2 and first(plain.list, 1) == 19 and dressed.models.count() == 6 and extra_at(dressed.list, 1).0 == 24 and extra_at(dressed.list, 4).0 == 40
}

# The first 16 matrices are identities.
expect {
	list = Models.fill(Stage.new(test_config).turn(), test_handles).finish().commands()
	tail = list.len() - 16 * 48
	m = PoseGpu.matrix_at(list, tail + 15 * 48)
	(m.m00, m.m01, m.m03, m.m11, m.m22, m.m23) == (1, 0, 0, 1, 1, 0) and word_at(list, tail - 16) == 29 and word_at(list, tail - 4) == 768
}

# A library without joints has a small buffer for the matrices.
expect Models.kit(test_config, { ..Library.defaults, joints: 0 }).buffers.get(6).map_ok(|b| b.size) == Ok(768)
