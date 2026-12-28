import math.Camera
import stage.Stage
import stream.Cells
import stream.Grid
import stream.Lane
import stream.Zone
import terrain.Terrain

## The cache, the maker and the tiles of the cases of `terrain`, with no lanes.
World :: [].{
	Mail := { bytes : List(U8) }.{
		append_to : World.Mail, U64, U32, List(U8) -> List(U8)
		append_to = |mail, at, count, list| list.concat(mail.bytes.sublist({ start: at, len: count.to_u64() }))
	}

	Model : {
		cells : Cells,
		lane : Lane(Terrain.Scratch),
		job : List(U8),
		terrain : Terrain,
		stage : Stage,
		zone : Zone,
		mail : World.Mail,
		frame : U64,
		bytes : U32,
	}

	start : U64, U64 -> World.Model
	start = |_, n| {
		slots = n.to_u32_wrap()
		cells = match Cells.new({ dims: Flat, edge: 32, radii: [40, 80], keep: 0.5, capacity: slots, in_flight: 8, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes: [], only: All }) {
			Ok(c) => c
			Err(_) => crash "the cache was refused"
		}
		conf : Terrain.Config
		conf = { edge: 32, slots, materials: [{ colour: 0xFF30A040, rough: 1 }] }
		parts = { ..Stage.no_parts, records: 9, frame: 6, view_group: 7, lit_group: 8 }
		made = { pipelines: [101, 102], buffers: [201, 202, 203], textures: [], samplers: [], groups: [301, 302] }
		lane = Lane.new(Terrain.scratch, Terrain.tile({ edge: 32, height: slope, material: one }))
		cell = { x: 0, y: 0, z: 0, level: 0 }
		# A copy of the answer, so that the lane keeps its own list to itself.
		answer = lane.step(Lane.write_job([], { cell, seed: 1 })).1.fold(List.with_capacity(24000), |l, b| l.append(b))
		{
			cells,
			lane: Lane.new(Terrain.scratch, Terrain.tile({ edge: 32, height: slope, material: one })),
			job: List.with_capacity(24),
			terrain: Terrain.new(conf).install(made, parts),
			stage: Stage.new(Stage.light_solid).install(parts),
			zone: Zone.new({ edge: 32, radius: 1, keep: 1, delay: 1, per_step: 8, window: 4 }),
			mail: World.Mail.{ bytes: answer },
			frame: 0,
			bytes: 0,
		}
	}

	frames : World.Model, U64, U64 -> World.Model
	frames = |model, case, left|
		if (left == 0) model else World.frames(one_frame(model, case), case, left - 1)
}

slope : U64, I64, I64 -> F32
slope = |_, x, z| (x + z).to_f32() * 0.1

one : U64, I64, I64, F32 -> U8
one = |_, _, _, _| 0

# Up to `left` loads, each uploaded from the answer of the maker.
load : Cells, Lane(Terrain.Scratch), List(U8), Terrain, Stage, U64 -> { cells : Cells, lane : Lane(Terrain.Scratch), job : List(U8), terrain : Terrain, stage : Stage }
load = |cells, lane, job, terrain, stage, left|
	if left == 0 {
		{ cells, lane, job, terrain, stage }
	} else {
		match cells.next() {
			(asked, Want({ cell, slot, stamp })) => {
				message = Lane.write_job(job, { cell, seed: 1 })
				(served, answer) = lane.step(message)
				written = terrain.upload_answer(stage, slot, answer)
				load(asked.deliver(stamp, answer), served, message, terrain, written, left - 1)
			}
			(asked, Nothing) => { cells: asked, lane, job, terrain, stage }
		}
	}

one_frame : World.Model, U64 -> World.Model
one_frame = |{ cells, lane, job, terrain, stage, zone, mail, frame, bytes: _ }, case| {
	phase = frame % 64
	x = if (case == 0) 16 else 16 + (if (phase < 32) phase else 64 - phase).to_f32() * 4
	looked = cells.look({ x, y: 0, z: 16 }, zone, frame * 10_000_000)
	turn = stage.turn()
	if case == 2 {
		piece = { cell: { x: 0, y: 0, z: 0, level: 0 }, slot: 3, mesh: { at: 4404, len: 19536 }, solid: { at: 0, len: 0 } }
		done = terrain.upload(turn, piece, mail).finish()
		sent = done.stats().bytes
		{ cells: looked, lane, job, terrain, stage: done, zone, mail, frame: frame + 1, bytes: sent }
	} else {
		loaded = load(looked, lane, job, terrain, turn, 4)
		pictured = loaded.stage
			.begin(Deep(Camera.look_at({ x, y: 30, z: -20 }, { x, y: 0, z: 40 })), { width: 1600, height: 900, scale: 2 })
			.light(Sun({ toward: { x: 1, y: 2, z: 0 }, colour: { x: 1, y: 1, z: 1 }, casts: Bool.True }))
		(drawn, after) = loaded.terrain.draw(pictured, loaded.cells)
		done = after.finish()
		items = done.stats().items
		# The picture must have tiles, or the case runs nothing.
		if (frame > 64 and items == 0) {
			crash "terrain: nothing was drawn"
		}
		sent = done.stats().bytes
		{ cells: loaded.cells, lane: loaded.lane, job: loaded.job, terrain: drawn, stage: done, zone, mail, frame: frame + 1, bytes: sent }
	}
}
