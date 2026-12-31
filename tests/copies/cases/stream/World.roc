import core.Game
import stream.Cells
import stream.Grid
import stream.Lane
import stream.Zone

## The world of the cases of `stream`: two focus points over cells of 10, and stand-ins for the
## encoder, the mail and the maker services that keep their lists.
World :: [].{
	User : { zone : Zone, spots : List(Zone.Spot), seen : U64 }

	Ev := [Changed(Zone.Change)]

	Note := [Quiet].{
		index : World.Note -> U64
		index = |_| 0
	}

	Post : { port : U32, stamp : U64, at : U64, len : U64 }

	Pen := { posts : List(World.Post), bytes : List(U8) }.{
		post : World.Pen, U32, U64, List(U8) -> World.Pen
		post = |{ posts, bytes }, port, stamp, message| {
			at = bytes.len()
			{ posts: posts.append({ port, stamp, at, len: message.len() }), bytes: add_bytes(bytes, message, 0) }
		}
	}

	Mail := { records : List(Cells.Mail), bytes : List(U8) }.{
		fold : World.Mail, a, (a, Cells.Mail -> a) -> a
		fold = |mail, init, f| fold_from(mail.records, 0, init, f)

		u32_at : World.Mail, U64 -> U32
		u32_at = |mail, at| Lane.word_at(mail.bytes, at)

		copy_into : World.Mail, U64, U32, List(U8), U64 -> List(U8)
		copy_into = |mail, at, len, into, to| copy_from(into, to, mail.bytes, at, len.to_u64(), 0)
	}

	Model : {
		game : Game.State(World.User, {}, World.Ev, World.Note),
		cells : Cells,
		lane : Lane(U64),
		pen : World.Pen,
		mail : World.Mail,
		kept : Zone,
		frame : U64,
		pieces : U64,
		# The bytes of a cell, as a collider would take them.
		taken : List(U8),
	}

	start : U64, U64 -> World.Model
	start = |case, n| {
		cells = match Cells.new({ dims: Flat, edge: 10, radii: [25, 45], keep: 1, capacity: n.to_u32_wrap(), in_flight: 16, data_bytes: 8, solid_bytes: 4, lanes: if (inline(case)) [] else [1, 2], only: All }) {
			Ok(c) => c
			Err(_) => crash "the cache was refused"
		}
		spots = [{ x: 5, z: 5 }, { x: 205, z: 5 }]
		{
			game: Game.start(spec, { zone: new_zone({}), spots, seen: 0 }),
			cells,
			lane: Lane.new(0.U64, make_cell),
			pen: World.Pen.{ posts: List.with_capacity(64), bytes: List.with_capacity(2048) },
			mail: World.Mail.{ records: List.with_capacity(64), bytes: List.with_capacity(4096) },
			kept: new_zone({}),
			frame: 0,
			pieces: 0,
			taken: List.with_capacity(16),
		}
	}

	frames : World.Model, U64, U64 -> World.Model
	frames = |model, case, left|
		if (left == 0) model else World.frames(one_frame(model, case), case, left - 1)
}

inline : U64 -> Bool
inline = |case| case == 2 or case == 5

new_zone : {} -> Zone
new_zone = |_| Zone.new({ edge: 10, radius: 12, keep: 3, delay: 2, per_step: 5, window: 8 })

# One byte of the key and the seed in each section.
make_cell : U64, Lane.Job, Lane.Out -> (U64, Lane.Out)
make_cell = |made, job, { data, mesh, solid }| {
	low = Grid.key(job.cell).to_u8_wrap()
	(made + 1, { data: data.append(low).append(job.seed.to_u8_wrap()).append(0).append(0), mesh: mesh.append(low).append(1).append(2).append(3), solid: solid.append(low).append(1).append(2).append(3) })
}

zone_of : Game.Lens(World.User, Zone, b, c)
zone_of = |w, b, f| {
	(a, c) = f(w.zone, b)
	({ ..w, zone: a }, c)
}

# A walk of 32 frames out and 32 back.
move : World.User, U64 -> World.User
move = |{ zone, spots, seen }, tick| {
	phase = tick % 64
	ahead = (if (phase < 32) phase else 64 - phase).to_f32() * 2.5
	moved = spots.set(0, { x: 5 + ahead, z: 5 }) ?? []
	{ zone, spots: moved.set(1, { x: 205, z: 5 + ahead }) ?? [], seen }
}

look_around : World.User, Cells, U64 -> U64
look_around = |w, cells, i|
	match w.spots.get(i) {
		Ok(spot) => {
			cell = Grid.cell_at(10, 0, { x: spot.x, y: 0, z: spot.z })
			seen = if w.zone.live(cell) {
				match cells.word(cell, 0) {
					Ok(v) => v.to_u64()
					Err(_) => 1
				}
			} else {
				2
			}
			seen + look_around(w, cells, i + 1)
		}
		Err(_) => 0
	}

spec : Game.Spec(World.User, {}, World.Ev, World.Note, Cells)
spec = {
	step_ns: 10_000_000,
	max_steps: 1,
	events: 256,
	cues: { room: 0, window: 0 },
	stores: [],
	phases: [
		Zone.phase("cells", zone_of, |w| w.zone, |w| w.spots, |cells, cell| cells.here(cell), |change| Changed(change)),
		Game.run_with("read", |g, cells, _| (g.edit(|w| { ..w, seen: w.seen.plus_wrap(look_around(w, cells, 0)) }), cells)),
		Game.on("changes", |g, _, Changed(change)| g.edit(|w| { ..w, seen: w.seen.plus_wrap(match change {
			Enter(c) => Grid.key(c)
			Leave(c) => Grid.key(c) + 1
		}) })),
	],
	huds: [],
	merge: |_, b| b,
}

fold_from : List(Cells.Mail), U64, a, (a, Cells.Mail -> a) -> a
fold_from = |records, i, acc, f|
	match records.get(i) {
		Ok(r) => fold_from(records, i + 1, f(acc, r), f)
		Err(_) => acc
	}

# Byte by byte: `concat` onto an empty list gives the second list itself, which its owner
# then copies at its next write.
add_bytes : List(U8), List(U8), U64 -> List(U8)
add_bytes = |into, from, i|
	match from.get(i) {
		Ok(b) => add_bytes(into.append(b), from, i + 1)
		Err(_) => into
	}

copy_from : List(U8), U64, List(U8), U64, U64, U64 -> List(U8)
copy_from = |into, to, from, at, len, i|
	if i >= len {
		into
	} else {
		copy_from(into.set(to + i, from.get(at + i) ?? 0) ?? [], to, from, at, len, i + 1)
	}

# The maker services: an answer to each post, in the mail of the next frame.
serve : Lane(U64), World.Pen, World.Mail, U64, Bool -> { lane : Lane(U64), pen : World.Pen, mail : World.Mail }
serve = |lane, pen, { records, bytes }, i, lossy|
	match pen.posts.get(i) {
		Ok(post) => {
			(served, answer) = lane.step(pen.bytes.sublist({ start: post.at, len: post.len }))
			record = { tag: post.port, stamp: post.stamp, frame: 0, status: if (lossy and post.stamp % 3 == 0) 11 else 200, at: bytes.len(), len: answer.len().to_u32_wrap() }
			serve(served, pen, World.Mail.{ records: records.append(record), bytes: add_bytes(bytes, answer, 0) }, i + 1, lossy)
		}
		Err(_) => { lane, pen, mail: World.Mail.{ records, bytes } }
	}

clear_pen : World.Pen -> World.Pen
clear_pen = |{ posts, bytes }| World.Pen.{ posts: posts.clear(), bytes: bytes.clear() }

clear_mail : World.Mail -> World.Mail
clear_mail = |{ records, bytes }| World.Mail.{ records: records.clear(), bytes: bytes.clear() }

# The loads with no lanes, 16 at most each frame.
load_inline : Cells, Lane(U64), List(U8), U64, Bool -> { cells : Cells, lane : Lane(U64), job : List(U8) }
load_inline = |cells, lane, job, left, holes|
	if left == 0 {
		{ cells, lane, job }
	} else {
		match cells.next() {
			(asked, Want({ cell, stamp, .. })) => {
				message = Lane.write_job(job, { cell, seed: 7 })
				(served, answer) = lane.step(message)
				loaded = if (holes and stamp % 5 == 0) asked.failed(stamp, Missing) else asked.deliver(stamp, answer)
				load_inline(loaded, served, message, left - 1, holes)
			}
			(asked, Nothing) => { cells: asked, lane, job }
		}
	}

one_frame : World.Model, U64 -> World.Model
one_frame = |{ game, cells, lane, pen, mail, kept, frame, pieces, taken }, case| {
	{ user, events, cues, engine } = game
	{ zone, spots, seen } = user
	spot = spots.get(0) ?? { x: 0, z: 0 }
	looked = cells.look({ x: spot.x, y: 0, z: spot.z }, zone, frame * 10_000_000)
	(read, count) = looked.take(mail, pieces, |n, _, _| n + 1)
	loaded = if inline(case) {
		# The job list of the inline loads is the byte list of the pen.
		{ posts, bytes } = pen
		done = load_inline(read, lane, bytes, 16, case == 5)
		{ cells: done.cells, lane: done.lane, pen: World.Pen.{ posts, bytes: done.job }, mail: clear_mail(mail) }
	} else {
		# Case 6 starts another world every 10 frames, with jobs in flight.
		# Case 7 changes the look of its world as often, and keeps the cells.
		seed = if (case >= 6) frame // 10 else 7
		held = if (case == 7) read.renew(seed) else read
		(asked, sent) = held.ask(clear_pen(pen), seed)
		served = serve(lane, sent, clear_mail(mail), 0, case == 4)
		{ cells: asked, lane: served.lane, pen: served.pen, mail: served.mail }
	}
	walked = if (case == 0) { zone, spots, seen } else move({ zone, spots, seen }, frame)
	started : Game.State(World.User, {}, World.Ev, World.Note)
	started = { user: walked, events, cues, engine }
	(stepped, after) = Game.step(spec, started, { now_ns: frame * 10_000_000, first: {}, later: {} }, loaded.cells)
	next = Game.sent(stepped)
	copied = if (case == 3) kept.copy_from(next.user.zone) else kept
	cell = Grid.cell_at(10, 0, { x: spot.x, y: 0, z: spot.z })
	heights = after.solid(cell, after.data(cell, taken))
	{ game: next, cells: after, lane: loaded.lane, pen: loaded.pen, mail: loaded.mail, kept: copied, frame: frame + 1, pieces: count, taken: heights }
}
