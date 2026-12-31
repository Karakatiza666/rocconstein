import Blocks
import Fallen
import Row
import Troop
import assets.Handle
import assets.Library
import assets.Pack
import draw.Buckets
import draw.Models
import gpu.Gfx
import math.Vec3
import rb.Store
import stage.Stage
import "troops.wgsl" as troops_file : Str

troops_source : Str
troops_source = Gfx.wgsl(troops_file)

## The figures of a frame, from any number of stores, and the fallen. Each figure and level of
## detail is one draw in the picture and one in the shadows, with the light and the materials of `Models`.
##
## ```roc
## s1 = stage.turn().begin(Deep(camera), size).light(Sun(sun))
## (troops, s2) = all.troops.begin(now).batch(library, s1.eye_of(), w.men, alpha).fallen(w.fallen).draw(s1, library, handles)
## ```
##
## `now` is the time of the picture: that of the last step but one, and `alpha` steps more. A
## figure outside of the picture that casts no visible shadow costs a sphere test only. A
## frame allocates nothing after the largest one.
Troops :: {
	now : F32,
	parts : Troops.Handles,
	# `Row.bytes` for each figure of the frame.
	records : List(U8),
	# For each drawn figure its place in `records` or in the buffer of the fallen, and its bucket in
	# the picture and in the shadows, or `no_bucket`. A bucket is a level of detail: 4 * row + level.
	slots : List(U32),
	main : List(U32),
	cast : List(U32),
	sort : Buckets,
	# The ids of the clips in the order of the table of the frame. They stay for the fallen.
	clips : List(U32),
	field : Troops.Field,
	# The last figure of the frame whose pack is not loaded, or 0.
	missed : U32,
}.{

	## `fallen`: the bodies that the field can hold, 32 bytes of GPU memory each. It is the
	## number that `Fallen.new` got, or 1 for a game that shows none.
	Config : { fallen : U32 }

	# The fallen that the GPU has: how many of all that fell, and the last one. `fresh` has the
	# records of a frame for the buffer.
	Field : { blocks : Blocks, seen : U32, last : [None, Last(Row)], fresh : List(U8) }

	Handles : { near : U64, far : U64, cast : U64, group : U64, fallen : U64 }

	## Room for `figures` in a frame. More of them make the lists grow. Call it at run time.
	new : U64 -> Troops
	new = |figures| {
		now: 0,
		parts: no_handles,
		records: List.with_capacity(Row.bytes * figures),
		slots: List.with_capacity(figures),
		main: List.with_capacity(figures),
		cast: List.with_capacity(figures),
		sort: Buckets.new(figures),
		clips: List.with_capacity(64),
		field: { blocks: Blocks.none, seen: 0, last: None, fresh: List.with_capacity(1024) },
		missed: 0,
	}

	## A value with no room and no GPU objects, to put in the place of another one.
	none : Troops
	none = { now: 0, parts: no_handles, records: [], slots: [], main: [], cast: [], sort: Buckets.new(0), clips: [], field: { blocks: Blocks.none, seen: 0, last: None, fresh: [] }, missed: 0 }

	## The GPU objects, for the buffers of the library in `models`. Give what the adapter makes of
	## them to `install`. A `Flat` picture has none.
	kit : Stage.Config, Troops.Config, Models.Handles -> Gfx.Kit
	kit = |stage, config, models| {
		if stage.picture == Flat {
			return Gfx.no_kit
		}
		mesh = Models.mesh_buffer(28)
		slot = { stride: 4, step: PerInstance, attributes: [{ location: 4, format: U32, offset: 0 }] }
		unit = { stride: 0, step: PerInstance, attributes: [{ location: 7, format: F32x2, offset: 0 }, { location: 8, format: U32, offset: 8 }, { location: 9, format: U32, offset: 12 }] }
		shape = |phase, vertex, fragment| {
			s = Models.shape(stage, phase, Replace, { vertex, fragment, cull: Back, buffers: [mesh, slot, unit] })
			{ ..s, source: Str.concat(s.source, troops_source), groups: s.groups.take_first(3).append(key_slots) }
		}
		{
			..Gfx.no_kit,
			shapes: [shape(Opaque, "vertex_troop", "fragment"), shape(Opaque, "vertex_far", "fragment"), shape(Casters, "cast_troop", "")],
			buffers: [{ size: Row.bytes * config.fallen.max(1).to_u64(), usage: [Storage, CopyDst], data: [] }],
			groups: [{ shape: 0, group: 3, entries: [OldBuf(models.keys), Buf(0)] }],
		}
	}

	## The GPU objects are made, or made anew: the next frame draws, and writes the fallen again.
	install : Troops, Gfx.Made -> Troops
	install = |t, made| {
		at = |list, i| list.get(i) ?? 0
		{ now, parts: _, records, slots, main, cast, sort, clips, field, missed } = t
		parts = { near: at(made.pipelines, 0), far: at(made.pipelines, 1), cast: at(made.pipelines, 2), group: at(made.groups, 0), fallen: at(made.buffers, 0) }
		{ now, parts, records, slots, main, cast, sort, clips, field: { ..field, blocks: field.blocks.clear(), seen: 0, last: None }, missed }
	}

	## Start the figures of a frame.
	begin : Troops, F32 -> Troops
	begin = |{ now: _, parts, records, slots, main, cast, sort, clips, field, missed: _ }, now| {
		{ now, parts, records: records.clear(), slots: slots.clear(), main: main.clear(), cast: cast.clear(), sort, clips, field, missed: 0 }
	}

	## Add the entities of a store, between their last two steps. A figure whose pack is not
	## loaded is not drawn.
	batch : Troops, Library, Stage.View, Store(e), F32 -> Troops where [e.pose3 : e -> Store.Pose3, e.troop : e -> Troop]
	batch = |{ now, parts, records, slots, main, cast, sort, clips, field, missed }, library, view, store, alpha| {
		got = store.fold_drawn3(alpha, { records, slots, main, cast, clips, missed }, |acc, _, item, at| put(acc, library, view, item.troop(), at))
		{ now, parts, records: got.records, slots: got.slots, main: got.main, cast: got.cast, sort, clips: got.clips, field, missed: got.missed }
	}

	## Add one figure that is in no store.
	one : Troops, Library, Stage.View, Troop, Store.Pose3 -> Troops
	one = |{ now, parts, records, slots, main, cast, sort, clips, field, missed }, library, view, troop, at| {
		got = put({ records, slots, main, cast, clips, missed }, library, view, troop, at)
		{ now, parts, records: got.records, slots: got.slots, main: got.main, cast: got.cast, sort, clips: got.clips, field, missed: got.missed }
	}

	## Add the fallen. The GPU gets each body once, in the first frame after its fall. A picture then
	## reads the squares of 16 m that are in it. Its room must be that of `Config`.
	fallen : Troops, Stage, Library, Fallen -> (Troops, Stage)
	fallen = |t, stage, library, list| {
		{ now, parts, records, slots, main, cast, sort, clips, field, missed } = t
		view = stage.eye_of()
		if parts.fallen == 0 {
			({ now, parts, records, slots, main, cast, sort, clips, field, missed }, stage)
		} else {
			(known, more, s1) = taught(field, clips, stage, list, parts.fallen)
			got = lying(known.blocks, library, view, { slots, main, cast })
			({ now, parts, records, slots: got.slots, main: got.main, cast: got.cast, sort, clips: more, field: known, missed }, s1)
		}
	}

	## Write the figures to the frame buffer and draw them. Further figures need a `begin`.
	draw : Troops, Stage, Library, Models.Handles -> (Troops, Stage)
	draw = |t, stage, library, set| {
		{ now, parts, records, slots, main, cast, sort, clips, field, missed } = t
		if parts.near == 0 or slots.is_empty() {
			({ now, parts, records, slots, main, cast, sort, clips, field, missed }, stage)
		} else {
			rows = Library.models_of(library)
			(s0, room) = put_figures(stage, records, clips, library)
			first = (room.offset // 16).to_u32_wrap()
			(s1, units) = put_all_units(s0, rows, first + (records.len() // 16).to_u32_wrap(), now)
			if room.bytes == 0 or units.bytes == 0 {
				({ now, parts, records, slots, main, cast, sort, clips, field, missed }, s1)
			} else {
				at = { first, units: { buffer: units.buffer, offset: units.offset } }
				a = draw_sorted(sort, slots, main, rows, at, s1, Bool.False, parts, set)
				b = draw_sorted(a.sort, slots, cast, rows, at, a.stage, Bool.True, parts, set)
				({ now, parts, records, slots, main, cast, sort: b.sort, clips, field, missed }, b.stage)
			}
		}
	}

	## The figures and bodies of the frame that are in the picture or cast a shadow.
	count : Troops -> U64
	count = |t| t.slots.len()

	## The model of a figure of the frame that is not drawn because its pack is not loaded, or 0.
	absent : Troops -> U32
	absent = |t| t.missed
}

no_handles : Troops.Handles
no_handles = { near: 0, far: 0, cast: 0, group: 0, fallen: 0 }

key_slots : List(Gfx.Slot)
key_slots = [{ binding: 0, stages: VertexStage, kind: Storage({ stride: 16 }) }, { binding: 1, stages: VertexStage, kind: Storage({ stride: 16 }) }]

no_bucket : U32
no_bucket = Buckets.no_bucket

no_sheet : U32
no_sheet = 0xFFFF_FFFF

# In a slot: the record is in the buffer of the fallen.
fallen_bit : U32
fallen_bit = 0x8000_0000

# The number of a clip that the table does not have. A table has at most 255 clips.
no_clip : U32
no_clip = 255

Acc : { records : List(U8), slots : List(U32), main : List(U32), cast : List(U32), clips : List(U32), missed : U32 }

# Add a figure, if the picture or a shadow needs it.
put : Acc, Library, Stage.View, Troop, Store.Pose3 -> Acc
put = |acc, library, view, troop, at| {
	model = troop.parts().model
	number = library.row_of(model)
	match Library.models_of(library).get(number.to_u64()) {
		Ok(row) if row.live and row.skinned => {
			here = { x: at.x, y: at.y, z: at.z }
			away = Vec3.sub(here, view.eye)
			distance2 = Vec3.dot(away, away)
			seen = Stage.sees(view, here, row.radius)
			casts = casts_at(view, row, here)
			if seen or casts {
				{ records, slots, main, cast, clips, missed } = acc
				level = level_of(row, view, distance2, rough)
				bucket = 4 * number + level
				r = Row.of(troop, at)
				(c1, own) = number_of(clips, r.clip)
				(c2, from) = if (r.from == 0) (c1, no_clip) else number_of(c1, r.from)
				{
					slots: slots.append((records.len() // 16).to_u32_wrap()),
					records: put_row(records, r, own, from),
					main: main.append(if (seen) Buckets.steps * bucket + Buckets.step_of(distance2) else no_bucket),
					cast: cast.append(if (casts) coarser(row, bucket, level) else no_bucket),
					clips: c2,
					missed,
				}
			} else {
				acc
			}
		}
		_ => if (number == 0 and model != 0) { ..acc, missed: model } else acc
	}
}

casts_at : Stage.View, Library.Model, Vec3.Vec3 -> Bool
casts_at = |view, row, here| {
	away = Vec3.sub(here, view.shadow_at)
	reach = view.shadow_far + row.radius
	row.casts and view.shadow_far > 0 and Vec3.dot(away, away) < reach * reach
}

# The shadow has one level less than the picture.
coarser : Library.Model, U32, U32 -> U32
coarser = |row, bucket, level| if (level + 1 < row.lods) bucket + 1 else bucket

# The pixels by which the shape of a figure may be wrong. A triangle smaller than a few pixels costs more in
# the picture than all other work for a figure, and `Models`, which draws few of them, allows one pixel.
rough : F32
rough = 1.5

# A body lies among many others and does not move.
rough_body : F32
rough_body = 2

# The coarsest level whose error is smaller than `most` pixels at the nearest point of the figure.
level_of : Library.Model, Stage.View, F32, F32 -> U32
level_of = |row, view, distance2, most| {
	fits = |error|
		if view.deep {
			needed = error * view.pixels / most + row.radius
			needed * needed <= distance2
		} else {
			error * view.pixels <= most
		}
	if (row.lods > 3 and fits(row.e3)) 3 else if (row.lods > 2 and fits(row.e2)) 2 else if (row.lods > 1 and fits(row.e1)) 1 else 0
}

# The number of a clip in the table, with the clip added if it is new.
number_of : List(U32), U32 -> (List(U32), U32)
number_of = |clips, id| {
	at = place_in(clips, id, 0)
	if at < clips.len() {
		(clips, at.to_u32_wrap())
	} else if at < no_clip.to_u64() {
		(clips.append(id), at.to_u32_wrap())
	} else {
		(clips, no_clip)
	}
}

place_in : List(U32), U32, U64 -> U64
place_in = |clips, id, i|
	match clips.get(i) {
		Ok(c) if c != id => place_in(clips, id, i + 1)
		_ => i
	}

put_row : List(U8), Row, U32, U32 -> List(U8)
put_row = |list, r, own, from|
	list
		|> words(r.x.to_bits(), r.y.to_bits())
		|> words(r.z.to_bits(), r.turn)
		|> words(r.tint, r.lean_with(own, from))
		|> words(r.turned.to_bits(), r.times)

words : List(U8), U32, U32 -> List(U8)
words = |list, a, b| a.to_u64().bitwise_or(b.to_u64().shl_wrap(32)).append_le_bytes_to(list, 8) ?? crash "troops: 8 bytes of two words"

# The fallen that came since the last frame go to the GPU and into the squares. A list that is not
# the one of the last frame with more bodies, as after a load, goes there as a whole.
taught : Troops.Field, List(U32), Stage, Fallen, U64 -> (Troops.Field, List(U32), Stage)
taught = |{ blocks, seen, last, fresh }, clips, stage, list, buffer| {
	count = list.count()
	is_same = match last {
		None => seen == 0
		Last(row) => seen <= count and list.count() - seen < list.room() and list.row(seen - 1) == Ok(row)
	}
	if is_same and seen == count {
		({ blocks, seen, last, fresh }, clips, stage)
	} else {
		first = if (is_same) seen else count - list.len().to_u32_wrap()
		start = if (is_same) blocks else blocks.clear()
		got = learn(start, clips, fresh.clear(), list, first, count, first)
		s1 = write_ring(stage, got.fresh, buffer, first % list.room(), list.room())
		newest = match list.row(count.minus_saturated(1)) {
			Ok(row) if count > 0 => Last(row)
			_ => None
		}
		({ blocks: got.blocks, seen: count, last: newest, fresh: got.fresh }, got.clips, s1)
	}
}

# The bodies `n` to `end`. A list that starts at body `base` puts the first one at its place in the ring.
learn : Blocks, List(U32), List(U8), Fallen, U32, U32, U32 -> { blocks : Blocks, clips : List(U32), fresh : List(U8) }
learn = |blocks, clips, fresh, list, n, end, base|
	match list.row(n) {
		Ok(row) if n < end => {
			(c1, own) = number_of(clips, row.clip)
			(c2, from) = if (row.from == 0) (c1, no_clip) else number_of(c1, row.from)
			learn(blocks.add(n % list.room(), { model: row.model, x: row.x, y: row.y, z: row.z }), c2, put_row(fresh, row, own, from), list, n + 1, end, base)
		}
		_ => { blocks, clips, fresh }
	}

# Write records from place `at` of the ring on, and the rest from its start.
write_ring : Stage, List(U8), U64, U32, U32 -> Stage
write_ring = |stage, fresh, buffer, at, room| {
	head = (Row.bytes * (room - at).to_u64()).min(fresh.len())
	s1 = stage.write({ buffer, offset: Row.bytes * at.to_u64() }, |b| b.list(fresh.sublist({ start: 0, len: head })))
	if (head == fresh.len()) s1 else s1.write({ buffer, offset: 0 }, |b| b.list(fresh.drop_first(head)))
}

Lying : { slots : List(U32), main : List(U32), cast : List(U32) }

lying : Blocks, Library, Stage.View, Lying -> Lying
lying = |blocks, library, view, start| {
	rows = Library.models_of(library)
	reach = rows.fold(0.F32, |most, row| if (row.skinned and row.live) most.max(row.radius) else most)
	blocks.fold_near(
		view,
		reach,
		# A cascade around the eye has large texels in its far half, and the shadow of a body is smaller.
		if (view.shadow_at == view.eye) view.shadow_far / 2 else view.shadow_far,
		start,
		|{ slots, main, cast }, i, model, distance2, seen, casts| {
			number = library.row_of(model)
			match rows.get(number.to_u64()) {
				Ok(row) if row.live and row.skinned => {
					level = level_of(row, view, distance2, rough_body)
					bucket = 4 * number + level
					{
						slots: slots.append((2 * i).bitwise_or(fallen_bit)),
						main: main.append(if (seen) Buckets.steps * bucket + Buckets.step_of(distance2) else no_bucket),
						cast: cast.append(if (casts and row.casts) coarser(row, bucket, level) else no_bucket),
					}
				}
				_ => { slots, main, cast }
			}
		},
	)
}

# The records, and behind them the table of the clips with 16 bytes for each.
put_figures : Stage, List(U8), List(U32), Library -> (Stage, Stage.Room)
put_figures = |stage, records, clips, library| stage.room(16, |b| put_clips(b.list(records), clips, library, 0))

# What is equal for all figures of a model: 16 bytes for each row of the library.
put_all_units : Stage, List(Library.Model), U32, F32 -> (Stage, Stage.Room)
put_all_units = |stage, rows, table, now| stage.room(4, |b| put_units(b, rows, table, now, 0))

put_clips : Stage.Bytes, List(U32), Library, U64 -> Stage.Bytes
put_clips = |b, clips, library, i|
	match clips.get(i) {
		Err(_) => b
		Ok(id) => {
			b1 = match library.clip({ id, seconds: 0, loops: Bool.False }) {
				Ok(c) => b.two(c.first_key, c.samples).two(c.keys_per_second.to_bits(), c.extent.to_bits())
				Err(_) => b.two(0, 0).two(0, 0)
			}
			put_clips(b1, clips, library, i + 1)
		}
	}

put_units : Stage.Bytes, List(Library.Model), U32, F32, U64 -> Stage.Bytes
put_units = |b, rows, table, now, i|
	match rows.get(i) {
		Err(_) => b
		Ok(row) => put_units(b.two(row.extent.to_bits(), now.to_bits()).two(row.material0.bitwise_and(0xFFFF).bitwise_or(row.joints.shl_wrap(16)), table), rows, table, now, i + 1)
	}

At : { first : U32, units : { buffer : U64, offset : U64 } }

# Sort the figures by bucket, write their slots to the frame buffer and add one item with a draw for each
# level of each model. In the main picture a level has a bucket for each step of distance. `at.first` is the place of the first record in units of 16 bytes.
draw_sorted : Buckets, List(U32), List(U32), List(Library.Model), At, Stage, Bool, Troops.Handles, Models.Handles -> { sort : Buckets, stage : Stage }
draw_sorted = |sort, slots, buckets, rows, at, stage, is_caster, parts, set| {
	steps = if (is_caster) 1 else Buckets.steps.to_u64()
	sorted = sort.sort(buckets, 4 * steps * rows.len(), |i| {
		own = slots.get(i) ?? 0
		if (own >= fallen_bit) own else own + at.first
	})
	if sorted.count() == 0 {
		{ sort: sorted, stage }
	} else {
		(s1, room) = stage.room(4, |b| sorted.put(b))
		s2 = if room.bytes == 0 {
			s1
		} else {
			start = |d| d
				.vertices(0, { buffer: set.skinned, offset: 0 })
				.vertices(1, { buffer: room.buffer, offset: room.offset })
				.indices({ buffer: set.indices, offset: 0 }, Index32)
				.group(2, set.records)
				.group(3, parts.group)
			s1.draw(if (is_caster) Casters else Opaque, |d| draw_buckets(start(d), sorted, steps, rows, at, is_caster, parts, set, 0, 0, nothing_bound))
		}
		{ sort: sorted, stage: s2 }
	}
}

# What the last draw of an item left bound: the pipeline, group 1 and the model of the unit.
Bound : { pipeline : U64, sheet : U64, unit : U64 }

nothing_bound : Bound
nothing_bound = { pipeline: 0xFFFF_FFFF_FFFF, sheet: 0xFFFF_FFFF_FFFF, unit: 0xFFFF_FFFF_FFFF }

draw_buckets : Stage.Draws, Buckets, U64, List(Library.Model), At, Bool, Troops.Handles, Models.Handles, U64, U32, Bound -> Stage.Draws
draw_buckets = |d, sorted, steps, rows, at, is_caster, parts, set, bucket, start, bound|
	match rows.get(bucket // 4) {
		Err(_) => d
		Ok(row) => {
			end = sorted.end_of(steps * bucket + steps - 1)
			if end == start {
				draw_buckets(d, sorted, steps, rows, at, is_caster, parts, set, bucket + 1, start, bound)
			} else {
				level = bucket % 4
				range = match level {
					0 => row.l0
					1 => row.l1
					2 => row.l2
					_ => row.l3
				}
				needed = {
					pipeline: if (is_caster) parts.cast else if (level < 2) parts.near else parts.far,
					sheet: if (row.sheet == no_sheet) set.plain else set.sheets.get(row.sheet.to_u64()) ?? set.plain,
					unit: bucket // 4,
				}
				d1 = if (needed.pipeline == bound.pipeline) d else d.pipeline(needed.pipeline)
				d2 = if (needed.sheet == bound.sheet) d1 else d1.group(1, needed.sheet)
				d3 = if (needed.unit == bound.unit) d2 else d2.vertices(2, { buffer: at.units.buffer, offset: at.units.offset + 16 * needed.unit })
				d4 = d3.draw_indexed({ indices: range.count, instances: end - start, first_index: range.first, base_vertex: row.base, first_instance: start })
				draw_buckets(d4, sorted, steps, rows, at, is_caster, parts, set, bucket + 1, end, needed)
			}
		}
	}

# ---- Tests

# Pack 1 has two figures with 2 joints and three levels, the second one with textures, then a model with
# no skeleton, and two clips. Pack 2 is not loaded.
test_library : {} -> Library
test_library = |{}| {
	part = |len| { file: 0, at: 0, len, size: len, codec: Raw }
	figure = { cx: 0, cy: 0, cz: 0, radius: 1, extent: 2, kind: 0, sheet: no_sheet, first_vertex: 0, skinned: Bool.True, casts: Bool.True, first_material: 2, first_joint: 0, joints: 2, lods: [{ first_index: 0, index_count: 30, error: 0, hero_count: 0 }, { first_index: 30, index_count: 21, error: 0.1, hero_count: 0 }, { first_index: 51, index_count: 12, error: 0.4, hero_count: 0 }], sockets: [] }
	sheet = { width: 4, height: 4, layers: 1, variants: [{ variant: Plain, format: Rgba8Srgb, levels: 1, layers: [part(64)] }] }
	clip = { seconds: 1, loops: Bool.True, joints: 2, keys_per_second: 4, first_key: 10, samples: 5, extent: 6, markers: [] }
	pack = {
		name: "test",
		ids: 0,
		needs: [],
		files: [{ variant: Any, path: "test", size: 4096 }],
		blocks: [{ pool: Vertices, count: 100, section: part(2000) }, { pool: Skinned, count: 10, section: part(280) }, { pool: Indices, count: 63, section: part(252) }, { pool: Materials, count: 6, section: part(384) }, { pool: Joints, count: 12, section: part(768) }, { pool: Keys, count: 100, section: part(1600) }],
		sheets: [sheet],
		models: [figure, { ..figure, sheet: 0, first_material: 3 }, { ..figure, skinned: Bool.False, joints: 0 }],
		images: [],
		sounds: [],
		fonts: [],
		clips: [clip, { ..clip, first_key: 20, samples: 9, loops: Bool.False }],
		data: [],
	}
	bytes = Pack.write_index({ packs: [pack, { ..pack, name: "test2" }] }) ?? []
	start = Library.new(Library.defaults).builtin(Models.built_in({}))
	library = (start.indexed(bytes) ?? start).want({ owner: 1, pack: { id: 1, ids: 0 }, priority: 1 })
	library.next().map_ok(|job| library.begin(job).finish(job, Ok({ clips: [], data: [], textures: job.sheets.map(|_| 9) }))).ok_or(library)
}

test_set : Models.Handles
test_set = { vertices: 20, skinned: 21, indices: 22, materials: 23, joints: 27, keys: 28, poses: 29, pose: 70, posed: 52, sampler: 24, blank: 25, records: 26, kinds: [], skinned_kinds: [], plain: 50, sheets: [51] }

test_troops : {} -> Troops
test_troops = |{}| Troops.new(4).install({ buffers: [60], textures: [], samplers: [], pipelines: [40, 41, 42], groups: [53] })

# The eye is at z = -10 and looks along z. One cascade reaches 40.
test_stage : {} -> Stage
test_stage = |{}|
	Stage.new({ ..Stage.light_solid, frame_bytes: 65536, shadows: Cascades({ count: 1, size: 16, far: 40 }) })
		.install(Stage.no_parts)
		.turn()
		.begin(Deep({ eye: { x: 0, y: 0, z: -10 }, target: Vec3.zero, up: { x: 0, y: 1, z: 0 }, fovy: 1, near: 0.1, far: 1000 }), { width: 100, height: 100, scale: 1 })
		.light(Sun({ toward: { x: 0, y: 1, z: 0 }, colour: { x: 1, y: 1, z: 1 }, casts: Bool.True }))

test_walk : Handle.Clip
test_walk = { id: 65536, seconds: 1, loops: Bool.True }

test_fall : Handle.Clip
test_fall = { id: 65537, seconds: 2, loops: Bool.False }

figure_of : U32 -> Troop
figure_of = |i| Troop.start({ id: 65536 + i }, test_walk, 0)

at_z : F32 -> Store.Pose3
at_z = |z| { x: 0, y: 0, z, qx: 0, qy: 0, qz: 0, qw: 1 }

word_at : List(U8), U64 -> U32
word_at = |list, at| U32.from_le_bytes(list, at) ?? 0

# The records of a command list, each with its header, without the contract word.
decode : List(U8) -> List(List(U32))
decode = |list| {
	var $at = 4.U64
	var $out = []
	while $at < list.len() {
		head = word_at(list, $at)
		size = (if (head < 65536) word_at(list, $at + 4) else head.shr_zf_wrap(16)).to_u64()
		start = $at
		$out = $out.append(List.repeat({}, size).map_with_index(|_, i| word_at(list, start + 4 * i)))
		$at = $at + 4 * size.max(1)
	}
	$out
}

# The indexed draws of a frame as (first index in the pack, instances, first instance), the shadows
# first. The indices of the built-in models are before those of the pack.
draws_of : List(List(U32)) -> List((U32, U32, U32))
draws_of = |records| records.keep_if(|r| (r.first() ?? 0).bitwise_and(0xFFFF) == 0x0108).map(|r| ((r.get(3) ?? 0).minus_wrap(Models.built_in({}).indices), r.get(2) ?? 0, r.get(5) ?? 0))

# The words that were written to a buffer.
writes_to : List(List(U32)), U32 -> List(List(U32))
writes_to = |records, buffer| records.keep_if(|r| r.first() == Ok(0x0201) and r.get(2) == Ok(buffer)).map(|r| r.drop_first(3))

# A frame with these figures at the time 3.
frame : List((Troop, Store.Pose3)) -> List(List(U32))
frame = |figures| {
	(library, s1) = (test_library({}), test_stage({}))
	view = s1.eye_of()
	troops = figures.fold(test_troops({}).begin(3), |t, (troop, at)| t.one(library, view, troop, at))
	(_, s2) = troops.draw(s1, library, test_set)
	decode(s2.finish().commands())
}

# Near figures have the finest level and a shadow of the next one. Here level 1 starts at 7.1 m and level 2
# at 25.4 m, where their errors are 1.5 pixels. A figure behind the eye throws a shadow only. The levels 0 and 1
# have the pipeline with two joints.
expect {
	records = frame([(figure_of(0), at_z(-6)), (figure_of(1), at_z(-5)), (figure_of(0), at_z(1)), (figure_of(0), at_z(20)), (figure_of(0), at_z(300)), (figure_of(0), at_z(-12))])
	draws_of(records) == [(30, 2, 0), (51, 2, 2), (30, 1, 4), (0, 1, 0), (30, 1, 1), (51, 2, 2), (0, 1, 4)]
		and records.keep_if(|r| (r.first() ?? 0).bitwise_and(0xFFFF) == 0x0103).map(|r| r.get(1)) == [Ok(42), Ok(40), Ok(41), Ok(40)]
}

# The casters are the figures and the bodies around `shadow_at`, also where that is far from the eye. Around the
# eye, the bodies in the far half cast none.
expect {
	of = |shadow_at, z| {
		view = { ..test_stage({}).eye_of(), shadow_at, shadow_far: 40 }
		figure = test_troops({}).begin(3).one(test_library({}), view, figure_of(0), at_z(z))
		body = lying(Blocks.none.add(0, { model: 65536, x: 0, y: 0, z }), test_library({}), view, { slots: [], main: [], cast: [] })
		(figure.count(), body.cast.count_if(|b| b != no_bucket))
	}
	behind = { x: 0, y: 0, z: -200 }
	eye = { x: 0, y: 0, z: -10 }
	(of(behind, -170), of(behind, -50), of(eye, -50), of(eye, -90)) == ((1, 1), (0, 0), (1, 0), (0, 0))
}

# `absent` names the model of a figure whose pack is not loaded, until the next frame begins.
expect {
	shown = |model| test_troops({}).begin(3).one(test_library({}), test_stage({}).eye_of(), Troop.start({ id: model }, test_walk, 0), at_z(0))
	missing = shown(131072)
	(shown(65536).absent(), missing.absent(), missing.begin(4).absent()) == (0, 131072, 0)
}

# A model without a skeleton and one of a pack that is not loaded are not drawn.
expect draws_of(frame([(figure_of(2), at_z(0)), (figure_of(65536), at_z(0))])) == []

# The records, the table of the clips, the units and the slots in the frame buffer.
expect {
	falls = figure_of(0).play(test_fall, { now: 2.5, fade: 0.5 })
	words_ = writes_to(frame([(figure_of(0), at_z(0)), (falls, at_z(1))]), 0).first() ?? []
	# The place of the record of the first figure: x, y and z are 0, and the speeds are 32 / 32.
	at = List.repeat({}, words_.len()).map_with_index(|_, i| i).find_first(|i| words_.sublist({ start: i, len: 5 }) == [0, 0, 0, 0x2020_0000, 0x00FF_FFFF]) ?? 0
	read = |from, len| words_.sublist({ start: at + from, len })
	table = [10, 5, F32.to_bits(4), F32.to_bits(6), 20, 9, F32.to_bits(4), F32.to_bits(6)]
	read(5, 3) == [0xFF00, 0, 0x8000_0000] and read(12, 4) == [0x32FF_FFFF, 0x0001, F32.to_bits(2.5), 0x0100_8000] and read(16, 8) == table
		# The unit of row 5, the first model of the pack, behind the five built-in ones.
		and read(24 + 20, 3) == [F32.to_bits(2), F32.to_bits(3), 0x0002_0002]
		# A slot is the place of a record in units of 16 bytes from the start of the buffer.
		and has_run(words_, [slot_of(words_, at), slot_of(words_, at) + 2], 0)
}

# The place of the record at word `at` of a write, whose first three words are its place and its length.
slot_of : List(U32), U64 -> U32
slot_of = |write, at| ((write.first() ?? 0) + 4 * (at.to_u32_wrap() - 3)) // 16

# Whether these slots are one behind the other in the words.
has_run : List(U32), List(U32), U64 -> Bool
has_run = |list, slots, i| i + 1 < list.len() and (list.sublist({ start: i, len: slots.len() }) == slots or has_run(list, slots, i + 1))

# In the picture the near figures of a level come first, in one draw. A shadow keeps the order of the calls.
expect {
	records = frame([(figure_of(0), at_z(14)), (figure_of(0), at_z(5)), (figure_of(0), at_z(0))])
	words_ = writes_to(records, 0).first() ?? []
	at = List.repeat({}, words_.len()).map_with_index(|_, i| i).find_first(|i| words_.sublist({ start: i, len: 5 }) == [0, 0, (14.F32).to_bits(), 0x2020_0000, 0x00FF_FFFF]) ?? 0
	slot = slot_of(words_, at)
	draws_of(records).map(|(_, n, _)| n) == [3, 3] and has_run(words_, [slot + 4, slot + 2, slot], 0) and has_run(words_, [slot, slot + 2, slot + 4], 0)
}

# The same for bodies, by the distance of their square.
expect {
	step_at = |z| {
		got = lying(Blocks.none.add(0, { model: 65536, x: 0, y: 0, z }), test_library({}), test_stage({}).eye_of(), { slots: [], main: [], cast: [] })
		got.main.map(|b| b % Buckets.steps).first() ?? 0
	}
	step_at(0) < step_at(60) and step_at(60) < step_at(200)
}

# The fallen of a turn: what the GPU gets, and how many bodies the picture has.
fallen_turn : Troops, Fallen -> (Troops, List(List(U32)), List((U32, U32, U32)))
fallen_turn = |troops, list| {
	(library, s1) = (test_library({}), test_stage({}))
	(t1, s2) = troops.begin(3).fallen(s1, library, list)
	(t2, s3) = t1.draw(s2, library, test_set)
	records = decode(s3.finish().commands())
	(t2, writes_to(records, 60), draws_of(records))
}

body_at : F32 -> (Troop, Store.Pose3)
body_at = |z| (figure_of(0).play(test_fall, { now: 1, fade: 0 }), at_z(z))

falls_at : Fallen, F32 -> Fallen
falls_at = |list, z| {
	(troop, at) = body_at(z)
	list.add(troop, at)
}

# Each body goes to the GPU once. The third one takes the place of the first, and the fourth wraps around.
expect {
	l2 = falls_at(falls_at(Fallen.new(3), 1), 2)
	(t1, w1, d1) = fallen_turn(test_troops({}), l2)
	(t2, w2, d2) = fallen_turn(t1, l2)
	(t3, w3, d3) = fallen_turn(t2, falls_at(falls_at(l2, 3), 4))
	sizes = |writes| writes.map(|w| (w.first(), w.len()))
	sizes(w1) == [(Ok(0), 19)] and w2 == [] and sizes(w3) == [(Ok(64), 11), (Ok(0), 11)] and d1 == d2
		and d1.map(|(_, n, _)| n) == [2, 2] and d3.map(|(_, n, _)| n) == [3, 3] and t3.count() == 3
}

# After a load, a list with other bodies goes to the GPU as a whole, also one of the same length.
expect {
	(t1, _, _) = fallen_turn(test_troops({}), falls_at(falls_at(Fallen.new(3), 1), 2))
	(_, writes, _) = fallen_turn(t1, falls_at(falls_at(Fallen.new(3), 1), 5))
	(t2, none_, draws) = fallen_turn(t1, Fallen.new(3))
	(_, again, _) = fallen_turn(t1.install({ buffers: [60], textures: [], samplers: [], pipelines: [40, 41, 42], groups: [53] }), falls_at(falls_at(Fallen.new(3), 1), 2))
	writes.map(|w| w.len()) == [19] and none_.map(|w| w.len()) == [] and draws == [] and t2.count() == 0 and again.map(|w| w.len()) == [19]
}

# The bodies in the squares near the eye, more than a table can number: figures with other clips are still drawn.
expect {
	clips = List.repeat({}, 300).fold([], |list, _| number_of(list, 65536 + list.len().to_u32_wrap()).0)
	clips.len() == 255 and number_of(clips, 65540) == (clips, 4) and number_of(clips, 1).1 == no_clip
}

# A flat picture has no pipelines, and one in 3D has the group of the keys.
expect {
	flat = Troops.kit(Stage.flat, { fallen: 9 }, test_set)
	deep = Troops.kit(Stage.solid, { fallen: 9 }, test_set)
	flat.shapes.is_empty() and flat.buffers.is_empty() and deep.shapes.map(|s| s.vertex) == ["vertex_troop", "vertex_far", "cast_troop"] and deep.buffers.map(|b| b.size) == [288] and deep.shapes.all(|s| s.groups.len() == 4)
}
