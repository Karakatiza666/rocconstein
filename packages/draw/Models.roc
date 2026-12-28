import Meshes
import assets.Library
import assets.Look
import assets.Pack
import gpu.Gfx
import math.Math
import math.Vec3
import rb.Store
import stage.Stage
import "model.wgsl" as model_source : Str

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
	# For the sort. `counts` has a 0 for each bucket between frames.
	counts : List(U32),
	order : List(U32),
}.{

	## The pipelines of a material kind: for the main picture and for the shadows.
	Pair : { main : U64, cast : U64 }

	## The GPU objects, by their handles. `Library` allocates the ranges of the buffers
	## `vertices` (`Pack.Pool` `Vertices`), `skinned`, `indices` and `materials`, and its loader
	## writes into them.
	Handles : {
		vertices : U64,
		skinned : U64,
		indices : U64,
		materials : U64,
		sampler : U64,

		## An array texture with one white texel, for the maps that a sheet does not have.
		blank : U64,

		## Group 2 with the frame buffer (`Stage.Parts.records`).
		records : U64,

		## The pipelines by `Library.Model.kind`: opaque, cutout, blend.
		kinds : List(Models.Pair),

		## The same for models with a skeleton, which are drawn in their rest pose.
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
		counts: [],
		order: List.with_capacity(instances),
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
		{ models, vertices: (made.vertices.len() // 20).to_u32_wrap(), indices: (made.indices.len() // 4).to_u32_wrap() }
	}

	## Write the built-in meshes to the start of the buffers. Call it in one turn after the
	## objects are made, between `turn` and `finish`. A turn without a picture works too.
	fill : Stage, Models.Handles -> Stage
	fill = |stage, set| {
		made = Meshes.all({})
		stage
			.write({ buffer: set.vertices, offset: 0 }, |b| b.list(made.vertices))
			.write({ buffer: set.indices, offset: 0 }, |b| b.list(made.indices))
	}

	## The GPU objects, with the buffer sizes of the library. Give what the adapter makes of them
	## to `handles`.
	kit : Stage.Config, Library.Config -> Gfx.Kit
	kit = |stage, sizes| {
		buffer = |elements, stride, usage| { size: elements.max(1).to_u64() * stride, usage: [usage, CopyDst], data: [] }
		base = {
			..Gfx.no_kit,
			buffers: [buffer(sizes.vertices, 20, Vertex), buffer(sizes.skinned, 28, Vertex), buffer(sizes.indices, 4, Index), buffer(sizes.materials, 48, Storage)],
			textures: [{ size: Fixed({ width: 1, height: 1 }), layers: 1, mips: 1, samples: 1, format: Rgba8, usage: [Sampled, CopyDst], data: [255, 255, 255, 255] }],
			samplers: [{ filter: Linear, wrap: Repeat, compare: NoCompare, anisotropy: 4 }],
		}
		if stage.picture == Flat {
			base
		} else {
			{
				..base,
				shapes: shapes_of(stage, 20).concat(shapes_of(stage, 28)),
				groups: [{ shape: 0, group: 1, entries: [Buf(3), Samp(0), Tex(0), Tex(0), Tex(0)] }],
			}
		}
	}

	handles : Stage.Parts, Gfx.Made -> Models.Handles
	handles = |parts, made| {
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
	sheet_kit : Stage.Config, Models.Handles, List({ sheet : Library.NewSheet, texture : U64 }) -> Gfx.Kit
	sheet_kit = |stage, set, sheets|
		if stage.picture == Flat or sheets.is_empty() {
			Gfx.no_kit
		} else {
			map_at = |i| match sheets.get(i) {
				Ok(s) if !is_srgb(s.sheet.format) => OldTex(s.texture)
				_ => OldTex(set.blank)
			}
			group = |s, i| {
				normal = map_at(i + 1)
				orm = if (normal == OldTex(set.blank)) normal else map_at(i + 2)
				{ shape: 0, group: 1, entries: [OldBuf(set.materials), OldSamp(set.sampler), OldTex(s.texture), normal, orm] }
			}
			{ ..Gfx.no_kit, shapes: shapes_of(stage, 20).take_first(1), groups: sheets.map_with_index(group) }
		}

	## The handles with the groups that the adapter made of `sheet_kit` for the same list.
	with_sheets : Models.Handles, List({ sheet : Library.NewSheet, texture : U64 }), Gfx.Made -> Models.Handles
	with_sheets = |set, sheets, made| {
		most = sheets.fold(0.U64, |n, s| n.max(s.sheet.slot.to_u64() + 1))
		room = set.sheets.concat(List.repeat(0, most.minus_saturated(set.sheets.len())))
		groups = sheets.map_with_index(|s, i| (s.sheet.slot.to_u64(), made.groups.get(i) ?? 0))
		{ ..set, sheets: groups.fold(room, |list, (slot, group)| list.set(slot, group) ?? list) }
	}

	## Start the instances of a frame, for the camera of `Stage.eye_of`.
	begin : Models, Library, Stage.View -> Models
	begin = |m, library, view| {
		{ table: _, view: _, records, main, cast, glass, counts, order } = m
		buckets = 4 * Library.models_of(library).len()
		{
			table: Rows(library),
			view,
			records: records.clear(),
			main: main.clear(),
			cast: cast.clear(),
			glass: glass.clear(),
			counts: zeros_to(counts, buckets),
			order,
		}
	}

	## Add the entities of a store, between their last two steps. A model whose pack is not
	## loaded is a box with the sizes of the look.
	batch : Models, Store(e), F32 -> Models where [e.pose3 : e -> Store.Pose3, e.look : e -> Look]
	batch = |m, store, alpha|
		match m.table {
			NoLibrary => m
			Rows(library) => {
				{ table, view, records, main, cast, glass, counts, order } = m
				got = store.fold_drawn3(alpha, { records, main, cast, glass }, |acc, _, item, at| put(acc, library, view, item.look(), at))
				{ table, view, records: got.records, main: got.main, cast: got.cast, glass: got.glass, counts, order }
			}
		}

	## Add one instance that is in no store.
	one : Models, Look, Store.Pose3 -> Models
	one = |m, look, at|
		match m.table {
			NoLibrary => m
			Rows(library) => {
				{ table, view, records, main, cast, glass, counts, order } = m
				got = put({ records, main, cast, glass }, library, view, look, at)
				{ table, view, records: got.records, main: got.main, cast: got.cast, glass: got.glass, counts, order }
			}
		}

	## Write the instances to the frame buffer and draw them. Further instances need a `begin`.
	draw : Models, Stage, Models.Handles -> (Models, Stage)
	draw = |m, stage, set| {
		{ table, view, records, main, cast, glass, counts, order } = m
		match table {
			Rows(library) if !set.kinds.is_empty() and !main.is_empty() => {
				(s1, room) = stage.room(16, |b| b.list(records))
				if room.bytes == 0 {
					({ table: NoLibrary, view, records, main, cast, glass, counts, order }, s1)
				} else {
					first = (room.offset // 16).to_u32_wrap() + 1
					rows = Library.models_of(library)
					a = draw_sorted(counts, order, main, rows, first, s1, Bool.False, set)
					b = draw_sorted(a.counts, a.order, cast, rows, first, a.stage, Bool.True, set)
					s2 = draw_glass(b.stage, glass, rows, first, set)
					({ table: NoLibrary, view, records, main, cast, glass, counts: b.counts, order: b.order }, s2)
				}
			}
			_ => ({ table: NoLibrary, view, records, main, cast, glass, counts, order }, stage)
		}
	}

	## The instances of the frame that are in the picture or cast a shadow.
	count : Models -> U64
	count = |m| m.main.len()

	## Append the 48-byte record of an instance, for a buffer that a kernel reads and
	## `Streams.listed` draws. A record of a model whose pack is not loaded is a box, so write it
	## again after the load.
	record : List(U8), Library, Look, Store.Pose3 -> List(U8)
	record = |list, library, look, at| {
		number = library.row_of(look.model)
		match Library.models_of(library).get(number.to_u64()) {
			Ok(row) => put_record(list, look, at, scale_of(row, number, look), extra_of(row, number))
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
		stride,
		step: PerVertex,
		attributes: [
			{ location: 0, format: I16x4Norm, offset: 0 },
			{ location: 1, format: I16x2Norm, offset: 8 },
			{ location: 2, format: U16x2Norm, offset: 12 },
			{ location: 3, format: U8x4Norm, offset: 16 },
		],
	}

	## A pipeline of model.wgsl. For the package only.
	shape : Stage.Config, Stage.Phase, Gfx.Blend, { vertex : Str, fragment : Str, cull : [None, Back, Front], buffers : List(Gfx.VertexBuffer) } -> Gfx.Shape
	shape = |config, phase, blend, s| {
		fit = Stage.fit_of(config, phase, blend)
		{
			contract: 1,
			source: Str.concat(fit.prelude, model_source),
			vertex: s.vertex,
			fragment: s.fragment,
			buffers: s.buffers,
			groups: [fit.group0, sheet_slots, fit.records],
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

no_bucket : U32
no_bucket = 0xFFFF_FFFF

no_sheet : U32
no_sheet = 0xFFFF_FFFF

# The row of the capsule, whose sizes are a radius and a half length and not scales.
capsule_row : U32
capsule_row = 2

blend_kind : U32
blend_kind = 2

sheet_slots : List(Gfx.Slot)
sheet_slots = [
	{ binding: 0, stages: FragmentStage, kind: Storage({ stride: 48 }) },
	{ binding: 1, stages: FragmentStage, kind: Sampler },
	{ binding: 2, stages: FragmentStage, kind: Texture2dArray },
	{ binding: 3, stages: FragmentStage, kind: Texture2dArray },
	{ binding: 4, stages: FragmentStage, kind: Texture2dArray },
]

# The pipelines for vertices of `stride` bytes: opaque, cutout, blend, and the shadows of solid
# and of cutout materials. `Models.handles` names them by their places.
shapes_of : Stage.Config, U32 -> List(Gfx.Shape)
shapes_of = |config, stride| {
	buffers = [Models.mesh_buffer(stride), { stride: 4, step: PerInstance, attributes: [{ location: 4, format: U32, offset: 0 }] }]
	shape = |phase, blend, fragment, cull| Models.shape(config, phase, blend, { vertex: "vertex", fragment, cull, buffers })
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

# `counts` with a 0 for each of `buckets`. All its numbers are 0 already.
zeros_to : List(U32), U64 -> List(U32)
zeros_to = |counts, buckets| if (counts.len() < buckets) List.repeat(0, buckets) else counts

Acc : { records : List(U8), main : List(U32), cast : List(U32), glass : List(Models.Glass) }

# Add an instance, if the picture or a shadow needs it.
put : Acc, Library, Stage.View, Look, Store.Pose3 -> Acc
put = |acc, library, view, look, at| {
	number = library.row_of(look.model)
	match Library.models_of(library).get(number.to_u64()) {
		Ok(row) if row.live => {
			size = look.sx.max(look.sy).max(look.sz)
			radius = row.radius * size
			here = { x: at.x, y: at.y, z: at.z }
			away = Vec3.sub(here, view.eye)
			distance2 = Vec3.dot(away, away)
			seen = Stage.sees(view, here, radius)
			reach = view.shadow_far + radius
			casts = row.casts and view.shadow_far > 0 and distance2 < reach * reach
			if seen or casts {
				bucket = 4 * number + level_of(row, size * view.pixels, radius, distance2, view.deep)
				is_glass = row.kind == blend_kind
				{ records, main, cast, glass } = acc
				# A use of `main` after its append would copy the list.
				slot = 3 * main.len().to_u32_wrap()
				{
					records: put_record(records, look, at, scale_of(row, number, look), extra_of(row, number)),
					main: main.append(if (seen and !is_glass) bucket else no_bucket),
					cast: cast.append(if (casts) bucket else no_bucket),
					glass: if (seen and is_glass) glass.append({ slot, bucket, distance: Math.sqrt(distance2) }) else glass,
				}
			} else {
				acc
			}
		}
		_ => acc
	}
}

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

# The first material in the low half. The high half is 1 for a capsule. For a skinned model it is
# free for the joints: 0 is the rest pose.
extra_of : Library.Model, U32 -> U32
extra_of = |row, number| row.material0.bitwise_and(0xFFFF) + (if (number == capsule_row) 0x1_0000 else 0)

put_record : List(U8), Look, Store.Pose3, Vec3.Vec3, U32 -> List(U8)
put_record = |list, look, at, scale, extra|
	list
		|> floats(at.x, at.y)
		|> words(at.z.to_bits(), look.colour)
		|> floats(at.qx, at.qy)
		|> floats(at.qz, at.qw)
		|> floats(scale.x, scale.y)
		|> words(scale.z.to_bits(), extra)

words : List(U8), U32, U32 -> List(U8)
words = |list, a, b| a.to_u64().bitwise_or(b.to_u64().shl_wrap(32)).append_le_bytes_to(list, 8) ?? crash "draw: 8 bytes of two words"

floats : List(U8), F32, F32 -> List(U8)
floats = |list, a, b| words(list, a.to_bits(), b.to_bits())

# Sort the instances by bucket with a counting sort, which keeps the order in a bucket. Write
# their slots to the frame buffer and add one item with a draw for each bucket. `first` is the
# slot of the first record: 1 + its place in units of 16 bytes. No record has slot 0.
draw_sorted : List(U32), List(U32), List(U32), List(Library.Model), U32, Stage, Bool, Models.Handles -> { counts : List(U32), order : List(U32), stage : Stage }
draw_sorted = |counts, order, buckets, rows, first, stage, is_caster, set| {
	total = 4 * rows.len()
	starts = starts_of(count_each(counts, buckets, 0), 0, total, 0)
	n = starts.sum.to_u64()
	# After this, `counts[b]` is the end of bucket b.
	sorted = scatter(starts.counts, room_for(order, n), buckets, 0, first)
	if n == 0 {
		{ counts: sorted.counts, order: sorted.order, stage }
	} else {
		(s1, room) = stage.room(4, |b| put_slots(b, sorted.order, 0, n))
		s2 = if room.bytes == 0 {
			s1
		} else {
			start = |d| d.vertices(1, { buffer: room.buffer, offset: room.offset }).indices({ buffer: set.indices, offset: 0 }, Index32).group(2, set.records)
			s1.draw(if (is_caster) Casters else Opaque, |d| draw_buckets(start(d), sorted.counts, rows, set, is_caster, 0, 0, nothing_bound))
		}
		{ counts: clear(sorted.counts, 0, total), order: sorted.order, stage: s2 }
	}
}

count_each : List(U32), List(U32), U64 -> List(U32)
count_each = |counts, buckets, i|
	match buckets.get(i) {
		Err(_) => counts
		Ok(b) => count_each(if (b == no_bucket) counts else counts.set(b.to_u64(), (counts.get(b.to_u64()) ?? 0) + 1) ?? crash bad_bucket, buckets, i + 1)
	}

starts_of : List(U32), U64, U64, U32 -> { counts : List(U32), sum : U32 }
starts_of = |counts, i, total, sum|
	if i == total {
		{ counts, sum }
	} else {
		n = counts.get(i) ?? 0
		starts_of(counts.set(i, sum) ?? crash bad_bucket, i + 1, total, sum + n)
	}

scatter : List(U32), List(U32), List(U32), U64, U32 -> { counts : List(U32), order : List(U32) }
scatter = |counts, order, buckets, i, slot|
	match buckets.get(i) {
		Err(_) => { counts, order }
		Ok(b) =>
			if b == no_bucket {
				scatter(counts, order, buckets, i + 1, slot + 3)
			} else {
				at = counts.get(b.to_u64()) ?? 0
				scatter(counts.set(b.to_u64(), at + 1) ?? crash bad_bucket, order.set(at.to_u64(), slot) ?? crash bad_bucket, buckets, i + 1, slot + 3)
			}
	}

clear : List(U32), U64, U64 -> List(U32)
clear = |counts, i, total| if (i == total) counts else clear(counts.set(i, 0) ?? crash bad_bucket, i + 1, total)

bad_bucket : Str
bad_bucket = "draw: a bucket is outside of the lists of the sort"

room_for : List(U32), U64 -> List(U32)
room_for = |order, n| if (order.len() < n) room_for(order.append(0), n) else order

put_slots : Stage.Bytes, List(U32), U64, U64 -> Stage.Bytes
put_slots = |b, slots, i, n|
	if i + 1 < n {
		put_slots(b.two(slots.get(i) ?? 0, slots.get(i + 1) ?? 0), slots, i + 2, n)
	} else if i < n {
		b.u32(slots.get(i) ?? 0)
	} else {
		b
	}

# What the last draw of an item left bound: the pipeline, group 1 and the vertices.
Bound : { pipeline : U64, sheet : U64, vertices : U64 }

nothing_bound : Bound
nothing_bound = { pipeline: 0xFFFF_FFFF_FFFF, sheet: 0xFFFF_FFFF_FFFF, vertices: 0xFFFF_FFFF_FFFF }

draw_buckets : Stage.Draws, List(U32), List(Library.Model), Models.Handles, Bool, U64, U32, Bound -> Stage.Draws
draw_buckets = |d, ends, rows, set, is_caster, bucket, start, bound|
	match rows.get(bucket // 4) {
		Err(_) => d
		Ok(row) => {
			end = ends.get(bucket) ?? 0
			if end == start {
				draw_buckets(d, ends, rows, set, is_caster, bucket + 1, start, bound)
			} else {
				needed = needs(set, row, is_caster)
				d1 = draw_level(bind(d, bound, needed), row, bucket.to_u32_wrap() % 4, start, end - start)
				draw_buckets(d1, ends, rows, set, is_caster, bucket + 1, end, needed)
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
							|> bind(nothing_bound, needs(set, row, Bool.False))
							|> draw_level(row, g.bucket % 4, i.to_u32_wrap(), 1),
				)
				draw_panes(s1, glass, rows, room, set, i + 1)
			}
		}
	}

# ---- Tests

# Pack 1 has four models: 0 opaque with three levels, 1 cutout with textures, 2 blend, 3 with a
# skeleton. Their materials start at 2, 3, 4 and 5. Pack 2 is not loaded.
test_library : {} -> Library
test_library = |{}| {
	part = |len| { file: 0, at: 0, len, size: len, codec: Raw }
	model = { cx: 0, cy: 0, cz: 0, radius: 1, extent: 2, kind: 0, sheet: no_sheet, first_vertex: 0, skinned: Bool.False, casts: Bool.True, first_material: 2, first_joint: 0, joints: 0, lods: [{ first_index: 0, index_count: 30, error: 0 }], sockets: [] }
	sheet = { width: 4, height: 4, layers: 1, variants: [{ variant: Plain, format: Rgba8Srgb, levels: 1, layers: [part(64)] }] }
	models = [
		{ ..model, lods: [{ first_index: 0, index_count: 30, error: 0 }, { first_index: 30, index_count: 21, error: 0.1 }, { first_index: 51, index_count: 12, error: 0.4 }] },
		{ ..model, kind: 1, sheet: 0, first_material: 3 },
		{ ..model, kind: 2, first_material: 4, casts: Bool.False },
		{ ..model, skinned: Bool.True, first_material: 5 },
	]
	pack = {
		name: "test",
		ids: 0,
		needs: [],
		files: [{ variant: Any, path: "test", size: 4096 }],
		blocks: [{ pool: Vertices, count: 100, section: part(2000) }, { pool: Skinned, count: 10, section: part(280) }, { pool: Indices, count: 63, section: part(252) }, { pool: Materials, count: 6, section: part(288) }],
		sheets: [sheet],
		models,
		images: [],
		sounds: [],
		fonts: [],
		clips: [],
		data: [],
	}
	bytes = Pack.write_index({ packs: [pack, { ..pack, name: "test2" }] }) ?? []
	start = Library.new(Library.defaults).builtin(Models.built_in({}))
	library = (start.indexed(bytes) ?? start).want({ owner: 1, pack: { id: 1, ids: 0 }, priority: 1 })
	library.next().map_ok(|job| library.begin(job).finish(job, Ok({ clips: [], data: [] }))).ok_or(library)
}

test_handles : Models.Handles
test_handles = {
	vertices: 20,
	skinned: 21,
	indices: 22,
	materials: 23,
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

# A model of a pack that is not loaded, and an unknown one, are boxes.
expect {
	list = frame(test_config, [(Look.model({ id: 2 * 65536 + 1 }), still(0, 0, 0)), (Look.model({ id: 9 * 65536 }), still(1, 0, 0))])
	draws_of(list, 1) == [[36, 2, 0, 0, 0]]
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

# A frame buffer that is too small for the records draws nothing.
expect {
	s1 = test_stage({ ..test_config, frame_bytes: 8192 })
	many = List.repeat(0.U64, 100).fold(Models.new(1).begin(test_library({}), s1.eye_of()), |m, _| m.one(Look.box(1, 1, 1, 0), still(0, 0, 0)))
	(_, s2) = many.draw(s1, test_handles)
	s2.finish().stats().items == 0 and s2.stats().dropped == 1
}

# The kit and the handles agree on their places.
expect {
	kit = Models.kit(test_config, Library.defaults)
	from = |base, n| List.repeat(0.U64, n).map_with_index(|_, i| base + i)
	set = Models.handles({ ..Stage.no_parts, records: 9 }, { pipelines: from(100, kit.shapes.len()), buffers: from(200, 4), textures: [300], samplers: [400], groups: [500] })
	shape_at = |pipeline| kit.shapes.get(pipeline - 100) ?? {
		crash "a pipeline"
	}
	entry = |pair| (shape_at(pair.main).fragment, shape_at(pair.cast).fragment, shape_at(pair.cast).color_targets.len())
	expected = [("fragment", "", 0), ("fragment_cutout", "cast_cutout", 0), ("fragment_blend", "", 0)]
	strides = |pairs| pairs.map(|pair| shape_at(pair.main).buffers.map(|b| b.stride))
	set.kinds.map(entry) == expected
		and set.skinned_kinds.map(entry) == expected
		and strides(set.kinds) == List.repeat([20, 4], 3)
		and strides(set.skinned_kinds) == List.repeat([28, 4], 3)
		and kit.buffers.map(|b| b.size) == [262144 * 20, 65536 * 28, 1048576 * 4, 4096 * 48]
		and (set.vertices, set.skinned, set.indices, set.materials) == (200, 201, 202, 203)
		and (set.blank, set.sampler, set.plain, set.records) == (300, 400, 500, 9)
}

# `Flat` has no pipelines, and then nothing is drawn.
expect {
	flat = { ..test_config, picture: Flat }
	kit = Models.kit(flat, Library.defaults)
	set = Models.handles(Stage.no_parts, { pipelines: [], buffers: [1, 2, 3, 4], textures: [5], samplers: [6], groups: [] })
	s1 = test_stage(flat)
	(_, s2) = Models.new(1).begin(test_library({}), s1.eye_of()).one(Look.box(1, 1, 1, 0), still(0, 0, 0)).draw(s1, set)
	kit.shapes.is_empty() and kit.groups.is_empty() and s2.finish().stats().items == 0
}

# A base sheet takes the linear sheets after it as normal and roughness maps, and a list of
# slots grows as needed.
expect {
	sheet = |slot, format| { sheet: { slot, width: 4, height: 4, layers: 1, levels: 1, format }, texture: 900 + slot.to_u64() }
	sheets = [sheet(3, Rgba8Srgb), sheet(4, Rgba8), sheet(5, Rgba8), sheet(6, Bc7Srgb), sheet(7, Astc4x4Srgb), sheet(8, Bc5)]
	kit = Models.sheet_kit(test_config, test_handles, sheets)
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

# The built-in meshes go to the start of the buffers, also in a turn without a picture.
expect {
	list = Models.fill(Stage.new(test_config).turn(), test_handles).finish().commands()
	built = Models.built_in({})
	second = 4 + 4 * word_at(list, 8).to_u64()
	built.models.len() == Library.builtin_models.to_u64()
		and (word_at(list, 12), word_at(list, 24)) == (20, built.vertices * 20)
		and (word_at(list, second + 8), word_at(list, second + 20)) == (22, built.indices * 4)
}
