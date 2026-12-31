import math.Vec3
import core.Game
import core.Out
import Grid
import Lane
import Zone

## The cache of the bytes of cells: those that the zone needs and those near the camera. It is
## not simulation state. Make one in `init!` or a load task, not as a top-level constant: the
## first write to a constant copies it.
##
## A new world or another seed keeps the cache and its lanes: `restart`, or `ask` with the new
## seed. No answer of the old world is taken after that.
##
## A turn calls `look`, then `take`, then `ask`. `new` gives all lists their size, so a turn
## allocates nothing.
Cells :: {
	conf : Cells.Config,
	book : Cells.Book,
	# The `data` and `solid` sections, one block of equal size for each slot.
	store : List(U8),
	# Scratch list for one job.
	job : List(U8),
	# The slots of the cells near the camera, coarse levels first and near cells first.
	near : List(U32),
	# The slots of the cells that the zone needs.
	pins : List(Cells.Pin),
	clock : Cells.Clock,
}.{

	## `edge`: of a cell of level 0, equal to that of the zone. `radii`: the draw radius of each
	## level, level 0 first, and `[]` on a server with no camera. `keep`: a cell stays until it is
	## this many of its own edges past its radius. `capacity`: cells in the cache. `in_flight`: the
	## most cells that wait for an answer. `data_bytes`, `solid_bytes`: the most bytes of these
	## sections of one cell. `lanes`: the ports of the maker services, `[]` for `next` and
	## `deliver`. `only`: the keys of the cells that have content, sorted, from the pack index.
	Config : {
		dims : [Flat, Volume],
		edge : F32,
		radii : List(F32),
		keep : F32,
		capacity : U32,
		in_flight : U32,
		data_bytes : U32,
		solid_bytes : U32,
		lanes : List(U32),
		only : [All, These(List(U64))],
	}

	## A cell to load: give its answer to `deliver`, or tell `failed`, with `stamp`.
	Want : { cell : Grid.Cell, slot : U32, stamp : U64 }

	## A cell whose answer `take` read. The spans are byte ranges of the mail.
	Piece : { cell : Grid.Cell, slot : U32, mesh : Lane.Span, solid : Lane.Span }

	## One record of the mail, as `Frame.Arrival`.
	Mail : { tag : U32, stamp : U64, frame : U64, status : U32, at : U64, len : U32 }

	## Engine: one cell of the cache. `old`: the bytes of its look before `renew` are here until the new answer.
	Slot : { key : U64, state : U8, old : Bool, stamp : U64, lane : U32, attempts : U32, retry_ns : U64, failed_ns : U64, data_len : U32, solid_len : U32, pin : U64, keep_until : U64 }

	## Engine: the slots, the hash table from keys to slots (slot + 1, 0 is empty), the free
	## slots and the number of cells that wait for an answer.
	Book : { slots : List(Cells.Slot), table : List(U32), free : List(U32), flying : U32 }

	## Engine.
	Pin : { slot : U32, due : U64 }

	## Engine: what a look writes into the slot of a cell of the zone.
	Mark : { looks : U64, tick : U64, keep_until : U64 }

	## Engine: the last stamp, the time and the number of the last `look`, the camera cell of the
	## last pass over `radii`, and the seed of the cells. A stamp is used once: `restart` keeps the
	## count.
	Clock : { stamp : U64, now_ns : U64, looks : U64, camera : [None, At(Grid.Cell)], seed : [None, Of(U64)] }

	new : Cells.Config -> Try(Cells, [Refused(List(Str))])
	new = |conf| {
		reasons = faults(conf)
		if !reasons.is_empty() {
			return Err(Refused(reasons))
		}
		capacity = conf.capacity.to_u64()
		stride = conf.data_bytes.to_u64() + conf.solid_bytes.to_u64()
		empty : Cells.Slot
		empty = { key: 0, state: free_state, old: False, stamp: 0, lane: 0, attempts: 0, retry_ns: 0, failed_ns: 0, data_len: 0, solid_len: 0, pin: 0, keep_until: 0 }
		Ok(
			{
				conf,
				book: { slots: List.repeat(empty, capacity), table: List.repeat(0.U32, table_size(capacity, 16)), free: free_from(List.with_capacity(capacity), conf.capacity), flying: 0 },
				store: List.repeat(0.U8, capacity * stride),
				job: List.with_capacity(24),
				near: List.with_capacity(capacity),
				pins: List.with_capacity(capacity),
				clock: { stamp: 0, now_ns: 0, looks: 0, camera: None, seed: None },
			},
		)
	}

	## Once per turn. `zone`: its cells are wanted first and are never evicted. A cell that the
	## zone held in its last `window` steps stays too, unless the zone needs its slot. `eye`: the
	## camera. `now_ns`: for the delay before a failed cell is asked again.
	look : Cells, Vec3.Vec3, Zone, U64 -> Cells
	look = |{ conf, book, store, job, near, pins, clock }, eye, zone, now_ns| {
		if zone.edge_of() != conf.edge {
			crash "Cells.look: the zone and the cache have different edges"
		}
		looks = clock.looks + 1
		# All cells that the zone holds get their mark before one that it lacks takes a slot.
		{ tick, window } = zone.history()
		pin = { looks, tick, keep_until: tick + window }
		marked = zone.fold_cells(book, |b, cell, _| mark(b, cell, pin))
		camera = Grid.cell_at(conf.edge, 0, if (conf.dims == Flat) { ..eye, y: 0 } else eye)
		pinned = zone.fold_cells(
			{ book: marked, pins: pins.clear() },
			|p, cell, due|
				if wants(conf, cell) {
					{ book: held, slot } = hold(p.book, conf, camera, cell, pin)
					{ book: held, pins: p.pins.append({ slot, due }) }
				} else {
					p
				},
		)
		if clock.camera == At(camera) {
			{ conf, book: pinned.book, store, job, near, pins: pinned.pins, clock: { ..clock, now_ns, looks } }
		} else {
			swept = sweep(pinned.book, conf, camera, pin, 0)
			passed = pass(swept, near.clear(), conf, camera, looks, conf.radii.len())
			{ conf, book: passed.book, store, job, near: passed.near, pins: pinned.pins, clock: { ..clock, now_ns, looks, camera: At(camera) } }
		}
	}

	## Drop all cells and what is in flight, for a new world. The lanes stay. `seed`: of the new
	## world. A load that was started before fails to reach the cache, whether it succeeds or not.
	## The next `look` wants the cells again.
	restart : Cells, U64 -> Cells
	restart = |{ conf, book, store, job, near, pins, clock }, seed| {
		conf,
		book: empty_book(book, conf.capacity),
		store,
		job,
		near: near.clear(),
		pins: pins.clear(),
		clock: { ..clock, camera: None, seed: Of(seed) },
	}

	## The same world with another look: snow, a season, a new road. All cells are asked again with
	## `seed`, and each one stays in the picture until its new answer is here. Call it before `ask`,
	## in each turn: with the seed that the cache has, it changes nothing. The bytes of a cell change
	## in the turn of its answer, so nothing that a step reads may differ between the two seeds. A cell
	## that only `keep` holds has its old look until the camera is near.
	renew : Cells, U64 -> Cells
	renew = |cells, seed|
		match cells.clock.seed {
			Of(held) if held != seed => {
				{ conf, book, store, job, near, pins, clock } = cells
				{ slots, table, free, flying: _ } = book
				{ conf, book: { slots: asked_again(slots, 0), table, free, flying: 0 }, store, job, near, pins, clock: { ..clock, seed: Of(seed) } }
			}
			_ => cells.seeded(seed)
		}

	## Ask only the cells again that meet a box in metres, for a change of the world in a few places: a
	## cell on the border of two boxes, and its levels, one time each. `margin` is the share of its own edge
	## that a cell reads outside of itself. The rest is as for `renew`.
	renew_in : Cells, List({ min : { x : F32, z : F32 }, max : { x : F32, z : F32 } }), F32 -> Cells
	renew_in = |{ conf, book: { slots, table, free, flying }, store, job, near, pins, clock }, boxes, margin| {
		is_met = |s| {
			cell = Grid.from_key(s.key)
			size = conf.edge * Grid.pow2(cell.level).to_f32()
			(x, z, more) = (cell.x.to_f32() * size, cell.z.to_f32() * size, margin * size)
			boxes.any(|b| b.max.x >= x - more and b.min.x <= x + size + more and b.max.z >= z - more and b.min.z <= z + size + more)
		}
		var $slots = slots
		var $flying = flying
		for i in 0.U64..<slots.len() {
			s = slot_at($slots, i.to_u32_wrap())
			if s.state != free_state and s.state != missing_state and is_met(s) {
				$flying = if (s.state == flight_state) $flying - 1 else $flying
				$slots = $slots.set(i, queued(s)) ?? []
			}
		}
		{ conf, book: { slots: $slots, table, free, flying: $flying }, store, job, near, pins, clock }
	}

	## Post jobs for cells that are not here, up to `in_flight`: those of the zone first, the
	## earliest step first, then those near the camera. `seed`: the seed of the world. Another seed
	## than that of the last `ask` or `restart` restarts the cache first, and the jobs go out in
	## the `ask` after the next `look`.
	ask : Cells, p, U64 -> (Cells, p) where [p.post : p, U32, U64, List(U8) -> p]
	ask = |cells, pen, seed| cells.seeded(seed).post_jobs(pen, seed)

	## Engine: the cache for the cells of `seed`.
	seeded : Cells, U64 -> Cells
	seeded = |cells, seed|
		match cells.clock.seed {
			Of(held) => if (held == seed) cells else cells.restart(seed)
			None => {
				{ conf, book, store, job, near, pins, clock } = cells
				{ conf, book, store, job, near, pins, clock: { ..clock, seed: Of(seed) } }
			}
		}

	## Engine: `ask` after `seeded`.
	post_jobs : Cells, p, U64 -> (Cells, p) where [p.post : p, U32, U64, List(U8) -> p]
	post_jobs = |cells, pen, seed|
		if cells.conf.lanes.is_empty() {
			(cells, pen)
		} else {
			match cells.next() {
				(sent, Want({ cell, slot, stamp })) => {
					{ conf, book, store, job, near, pins, clock } = sent
					port = conf.lanes.get(stamp % conf.lanes.len()) ?? 0
					message = Lane.write_job(job, { cell, seed })
					posted = pen.post(port, stamp, message)
					after : Cells
					after = { conf, book: set_lane(book, slot, port), store, job: message, near, pins, clock }
					after.post_jobs(posted, seed)
				}
				(same, Nothing) => (same, pen)
			}
		}

	## For a load with no worker service: the next cell to load, which then waits for `deliver`
	## or `failed`. `Nothing` when `in_flight` cells wait, or all cells are here or on their way.
	next : Cells -> (Cells, [Want(Cells.Want), Nothing])
	next = |{ conf, book, store, job, near, pins, clock }|
		match choose(book, conf, pins, near, clock.now_ns) {
			Ok(slot) => {
				stamp = clock.stamp + 1
				{ slots, table, free, flying } = book
				s = slot_at(slots, slot)
				started = { slots: slots.set(slot.to_u64(), { ..s, state: flight_state, stamp, lane: 0 }) ?? [], table, free, flying: flying + 1 }
				({ conf, book: started, store, job, near, pins, clock: { ..clock, stamp } }, Want({ cell: Grid.from_key(s.key), slot, stamp }))
			}
			Err(_) => ({ conf, book, store, job, near, pins, clock }, Nothing)
		}

	## Whether `next` has a cell to load. A load task can wait for it with `io.when!`, which looks again
	## after a write or a refresh of the page. So a frame loop sets a bit of `Frame.Out.changed` in a turn
	## that has such a cell: it can be due only because time passed. `Kit.land` of the adapter does this.
	has_next : Cells -> Bool
	has_next = |cells| choose(cells.book, cells.conf, cells.pins, cells.near, cells.clock.now_ns).is_ok()

	## Whether the config lists the cells that have content.
	has_only : Cells -> Bool
	has_only = |cells| cells.conf.only != All

	## The edge of a cell of level 0.
	edge : Cells -> F32
	edge = |cells| cells.conf.edge

	## Read the answers of the lanes from the mail. `f` gets each good one once, to upload its
	## `mesh` section from the mail. An answer for a cell that no longer waits for it is dropped. A
	## lost or damaged answer is a `Retry` failure.
	take : Cells, m, a, (a, Cells.Piece, m -> a) -> (Cells, a)
		where [m.fold : m, Cells.Reading(m, a), (Cells.Reading(m, a), Cells.Mail -> Cells.Reading(m, a)) -> Cells.Reading(m, a), m.u32_at : m, U64 -> U32, m.copy_into : m, U64, U32, List(U8), U64 -> List(U8)]
	take = |cells, mail, init, f| {
		# `one_answer` gets `mail` and `f` in its state. With a closure that holds `f`, the compiler
		# (nightly-2026-12-16) copies the whole game in each turn of `Kit`.
		done = mail.fold({ cells, acc: init, mail, f }, one_answer)
		(done.cells, done.acc)
	}

	## Engine: the state of `take` between two answers.
	Reading(m, a) : { cells : Cells, acc : a, mail : m, f : (a, Cells.Piece, m -> a) }

	## The answer of a cell from `next`, or the file of an authored cell. A damaged one is a
	## `Retry` failure, and one that was made for another seed is dropped. The `mesh` section is not kept: the loader uploads it from its own list
	## (`Lane.sections`).
	deliver : Cells, U64, List(U8) -> Cells
	deliver = |cells, stamp, answer| {
		parsed = Lane.sections(answer.len(), 0, answer, Lane.word_at)
		if parsed != Err(BadAnswer) and cells.other_world(Lane.made_for(answer, Lane.word_at)) {
			return cells
		}
		cells.fill(stamp, parsed, |into, span, to| copy_list(into, to, answer, span.at, span.len.to_u64(), 0)).0
	}

	## Engine: whether answers of this port are for the cache.
	listens : Cells, U32 -> Bool
	listens = |cells, port| cells.conf.lanes.contains(port)

	## Engine: whether an answer was made for another seed than that of the cache.
	other_world : Cells, [Any, Seed(U64)] -> Bool
	other_world = |cells, made|
		match (made, cells.clock.seed) {
			(Seed(seed), Of(held)) => seed != held
			_ => False
		}

	## Engine: whether the cell of `stamp` waits for this port.
	waits_on : Cells, U64, U32 -> Bool
	waits_on = |cells, stamp, port|
		match waiting_slot(cells.book.slots, stamp, 0) {
			Ok(slot) => slot_at(cells.book.slots, slot).lane == port
			Err(_) => False
		}

	## Engine: keep the sections of the answer to `stamp`.
	fill : Cells, U64, Try(Lane.Sections, [BadAnswer]), (List(U8), Lane.Span, U64 -> List(U8)) -> (Cells, [Piece(Cells.Piece), Dropped])
	fill = |cells, stamp, parsed, copy|
		match waiting_slot(cells.book.slots, stamp, 0) {
			Ok(slot) => {
				{ conf, book, store, job, near, pins, clock } = cells
				{ slots, table, free, flying } = book
				s = slot_at(slots, slot)
				match parsed {
					Ok({ cell, data: d, mesh, solid: c }) =>
						if Grid.key(cell) == s.key and d.len <= conf.data_bytes and c.len <= conf.solid_bytes {
							base = slot.to_u64() * (conf.data_bytes.to_u64() + conf.solid_bytes.to_u64())
							stored = copy(copy(store, d, base), c, base + conf.data_bytes.to_u64())
							ready = { ..s, state: ready_state, old: False, data_len: d.len, solid_len: c.len, attempts: 0 }
							after = { conf, book: { slots: slots.set(slot.to_u64(), ready) ?? [], table, free, flying: flying - 1 }, store: stored, job, near, pins, clock }
							(after, Piece({ cell, slot, mesh, solid: c }))
						} else {
							(refuse({ conf, book: { slots, table, free, flying }, store, job, near, pins, clock }, stamp), Dropped)
						}
					Err(_) => (refuse({ conf, book: { slots, table, free, flying }, store, job, near, pins, clock }, stamp), Dropped)
				}
			}
			Err(_) => (cells, Dropped)
		}

	## The load of `stamp` failed. `Missing`: the cell has no content, as the pack index says,
	## which is equal on all peers. It counts as an empty cell. `Retry`: any other failure, such
	## as a network error. The cell is asked again after 0.5, 1, 2 and 4 s, then every 4 s. A stamp
	## that no cell waits for changes nothing.
	failed : Cells, U64, [Missing, Retry] -> Cells
	failed = |{ conf, book, store, job, near, pins, clock }, stamp, why|
		{ conf, book: fail(book, stamp, why, clock.now_ns), store, job, near, pins, clock }

	## Set the ports of the lanes, for example after a service was lost. The cells that wait for
	## a port that is not in `lanes` fail with `Retry`.
	ports : Cells, List(U32) -> Cells
	ports = |{ conf, book, store, job, near, pins, clock }, lanes|
		{ conf: { ..conf, lanes }, book: drop_lanes(book, lanes, clock.now_ns, 0), store, job, near, pins, clock }

	## The ports of the lanes.
	lane_ports : Cells -> List(U32)
	lane_ports = |cells| cells.conf.lanes

	## `ports` without one port: the host reports that its service was lost.
	lost : Cells, U32 -> Cells
	lost = |cells, port|
		if cells.listens(port) {
			cells.ports(cells.conf.lanes.drop_if(|lane| lane == port))
		} else {
			cells
		}

	## True when the cache has the bytes of a cell, or knows that it has none. This is the `here`
	## of `Zone.phase`.
	here : Cells, Grid.Cell -> Bool
	here = |cells, cell|
		!wants(cells.conf, cell) or match find_slot(cells.book, Grid.key(cell)) {
			Ok(slot) => is_here(slot_at(cells.book.slots, slot))
			Err(_) => False
		}

	## Word `i` of the `data` section of a cell. `Pending`: the cell is not here yet. `Empty`: it
	## is here and has nothing at this place. A step reads only a cell that the zone says is live.
	word : Cells, Grid.Cell, U32 -> Try(U32, [Pending, Empty])
	word = |cells, cell, i| {
		(slot, s) = cells.filled(cell)?
		if i.to_u64() * 4 + 4 > s.data_len.to_u64() {
			Err(Empty)
		} else {
			Ok(Lane.word_at(cells.store, cells.block(slot) + i.to_u64() * 4))
		}
	}

	## `into`, cleared, with a copy of the `data` section of a cell. It stays empty for a cell that is not
	## here or has none.
	data : Cells, Grid.Cell, List(U8) -> List(U8)
	data = |cells, cell, into|
		match cells.filled(cell) {
			Ok((slot, s)) => refill(into.clear(), cells.store, cells.block(slot), s.data_len.to_u64())
			Err(_) => into.clear()
		}

	## `data` for the `solid` section.
	solid : Cells, Grid.Cell, List(U8) -> List(U8)
	solid = |cells, cell, into|
		match cells.filled(cell) {
			Ok((slot, s)) => refill(into.clear(), cells.store, cells.block(slot) + cells.conf.data_bytes.to_u64(), s.solid_len.to_u64())
			Err(_) => into.clear()
		}

	## Engine: the slot of a cell that has its bytes.
	filled : Cells, Grid.Cell -> Try((U32, Cells.Slot), [Pending, Empty])
	filled = |cells, cell| {
		if !wants(cells.conf, cell) {
			return Err(Empty)
		}
		match find_slot(cells.book, Grid.key(cell)) {
			Ok(slot) => {
				s = slot_at(cells.book.slots, slot)
				if has_bytes(s) Ok((slot, s)) else if (s.state == missing_state) Err(Empty) else Err(Pending)
			}
			Err(_) => Err(Pending)
		}
	}

	## Engine: the byte of the store where the block of a slot starts.
	block : Cells, U32 -> U64
	block = |cells, slot| slot.to_u64() * (cells.conf.data_bytes.to_u64() + cells.conf.solid_bytes.to_u64())

	## The cells to draw, with their slots. A cell is left out when its children cover it: all are
	## here, and `only` lists one of them or more. A cell under a drawn cell of a coarser level is
	## left out too. So there is no overlap, and no hole once the coarsest level is here.
	fold_shown : Cells, a, (a, Grid.Cell, U32 -> a) -> a
	fold_shown = |cells, init, f| shown_from(cells, init, f, 0)

	## The cells in the cache, and those of them that are here, for a loading screen.
	progress : Cells -> { wanted : U32, here : U32 }
	progress = |cells|
		cells.book.slots.fold(
			{ wanted: 0.U32, here: 0.U32 },
			|n, s|
				if s.state == free_state {
					n
				} else {
					{ wanted: n.wanted + 1, here: n.here + (if (is_here(s)) 1 else 0) }
				},
		)

	## The cells that failed and are not here yet, and the age of the oldest failure, for a
	## message to the player.
	trouble : Cells -> { retrying : U32, seconds : F32 }
	trouble = |cells| {
		now = cells.clock.now_ns
		worst = cells.book.slots.fold(
			{ retrying: 0.U32, age: 0.U64 },
			|t, s|
				if s.state == free_state or s.attempts == 0 {
					t
				} else {
					{ retrying: t.retrying + 1, age: t.age.max(now - s.failed_ns) }
				},
		)
		{ retrying: worst.retrying, seconds: worst.age.to_f32() / 1000000000 }
	}

	## The cells that wait for an answer.
	in_flight : Cells -> U32
	in_flight = |cells| cells.book.flying
}

refuse : Cells, U64 -> Cells
refuse = |cells, stamp| cells.failed(stamp, Retry)

one_answer : Cells.Reading(m, a), Cells.Mail -> Cells.Reading(m, a)
	where [m.u32_at : m, U64 -> U32, m.copy_into : m, U64, U32, List(U8), U64 -> List(U8)]
one_answer = |{ cells, acc, mail, f }, r| {
	if !cells.listens(r.tag) or !cells.waits_on(r.stamp, r.tag) {
		return { cells, acc, mail, f }
	}
	if r.status != 200 {
		return { cells: cells.failed(r.stamp, Retry), acc, mail, f }
	}
	parsed = Lane.sections(r.len.to_u64(), r.at, mail, |m, at| m.u32_at(r.at + at))
	# The answer of an old world, to the same stamp of a cache before this one: the answer of
	# this world can follow.
	if parsed != Err(BadAnswer) and cells.other_world(Lane.made_for(mail, |m, at| m.u32_at(r.at + at))) {
		return { cells, acc, mail, f }
	}
	(after, piece) = cells.fill(r.stamp, parsed, |into, span, to| mail.copy_into(span.at, span.len, into, to))
	match piece {
		Piece(p) => { cells: after, acc: f(acc, p, mail), mail, f }
		Dropped => { cells: after, acc, mail, f }
	}
}

free_state : U8
free_state = 0

queued_state : U8
queued_state = 1

flight_state : U8
flight_state = 2

ready_state : U8
ready_state = 3

missing_state : U8
missing_state = 4

# Failed, and asked again at `retry_ns`.
waiting_state : U8
waiting_state = 5

first_delay_ns : U64
first_delay_ns = 500_000_000

# A port with more waiting messages is behind (Boink hosts).
lane_queue : U64
lane_queue = 8

faults : Cells.Config -> List(Str)
faults = |conf| {
	checks = [
		(!(conf.edge > 0), "`edge` must be above 0"),
		(!(conf.keep >= 0), "`keep` must be 0 or more"),
		(conf.radii.len() > 16, "at most 16 levels"),
		(conf.in_flight == 0, "`in_flight` must be above 0"),
		(!conf.lanes.is_empty() and conf.in_flight.to_u64() > lane_queue * conf.lanes.len(), "`in_flight` is at most 8 for each lane"),
		(
			match conf.only {
				All => False
				These(keys) => !is_sorted(keys, 1)
			},
			"the keys of `only` must be sorted and unique",
		),
	]
	found = checks.keep_if(|c| c.0).map(|c| c.1)
	if !found.is_empty() {
		return found
	}
	need = view_bound(conf, 0)
	if need.max(1) > conf.capacity.to_u64() ["`capacity` ${conf.capacity.to_str()} is below the ${need.to_str()} cells that `radii` can need"] else []
}

is_sorted : List(U64), U64 -> Bool
is_sorted = |keys, i|
	match (keys.get(i - 1), keys.get(i)) {
		(Ok(a), Ok(b)) => a < b and is_sorted(keys, i + 1)
		_ => True
	}

# The most cells that `radii` want for any camera cell: a cell `k` away from the cell of the
# camera in its level is at least `|k| - 1` of its edges from the camera.
view_bound : Cells.Config, U64 -> U64
view_bound = |conf, level|
	match conf.radii.get(level) {
		Ok(radius) => {
			size = conf.edge * Grid.pow2(level.to_u32_wrap()).to_f32()
			reach = reach_of(radius, size)
			var $count = 0.U64
			var $i = 0.U64
			side = (2 * reach + 1).to_u64_wrap()
			total = if (conf.dims == Flat) side * side else side * side * side
			while $i < total {
				o = offset_of($i, reach, conf.dims)
				gap = |k| (k.abs() - 1).max(0).to_f32() * size
				if gap(o.x) * gap(o.x) + gap(o.y) * gap(o.y) + gap(o.z) * gap(o.z) <= radius * radius {
					$count = $count + 1
				}
				$i = $i + 1
			}
			$count + view_bound(conf, level + 1)
		}
		Err(_) => 0
	}

# How many cells of a level `radius` reaches to each side, with one to spare.
reach_of : F32, F32 -> I32
reach_of = |radius, size| (radius / size).floor_to_i32_try().ok_or(0) + 2

# Offset `i` of the cube (or the square) of offsets from `-reach` to `reach`.
offset_of : U64, I32, [Flat, Volume] -> { x : I32, y : I32, z : I32 }
offset_of = |i, reach, dims| {
	side = (2 * reach + 1).to_u64_wrap()
	axis = |v| v.to_i32_wrap() - reach
	{ x: axis(i % side), z: axis(i // side % side), y: if (dims == Flat) 0 else axis(i // (side * side)) }
}

table_size : U64, U64 -> U64
table_size = |capacity, size| if (size >= 2 * capacity) size else table_size(capacity, size * 2)

empty_book : Cells.Book, U32 -> Cells.Book
empty_book = |{ slots, table, free, flying: _ }, capacity| { slots: free_slots(slots, 0), table: clear_from(table, 0), free: free_from(free.clear(), capacity), flying: 0 }

free_slots : List(Cells.Slot), U64 -> List(Cells.Slot)
free_slots = |slots, i|
	match slots.get(i) {
		Ok(s) => free_slots(slots.set(i, { ..s, state: free_state, old: False, keep_until: 0 }) ?? [], i + 1)
		Err(_) => slots
	}

# The slot of a cell that is asked again and keeps its bytes until then.
queued : Cells.Slot -> Cells.Slot
queued = |s| { ..s, state: queued_state, old: has_bytes(s), attempts: 0 }

# An answer to a job of before finds no slot that waits for its stamp.
asked_again : List(Cells.Slot), U64 -> List(Cells.Slot)
asked_again = |slots, i|
	match slots.get(i) {
		Ok(s) => {
			next = if (s.state == free_state or s.state == missing_state) s else queued(s)
			asked_again(slots.set(i, next) ?? [], i + 1)
		}
		Err(_) => slots
	}

free_from : List(U32), U32 -> List(U32)
free_from = |free, n| if (n == 0) free else free_from(free.append(n - 1), n - 1)

wants : Cells.Config, Grid.Cell -> Bool
wants = |conf, cell|
	match conf.only {
		All => True
		These(keys) => has_key(keys, Grid.key(cell), 0, keys.len())
	}

has_key : List(U64), U64, U64, U64 -> Bool
has_key = |keys, key, lo, hi|
	if lo >= hi {
		False
	} else {
		mid = (lo + hi) // 2
		match keys.get(mid) {
			Ok(k) => if (k == key) True else if (k < key) has_key(keys, key, mid + 1, hi) else has_key(keys, key, lo, mid)
			Err(_) => False
		}
	}

is_here : Cells.Slot -> Bool
is_here = |s| has_bytes(s) or s.state == missing_state

has_bytes : Cells.Slot -> Bool
has_bytes = |s| s.state == ready_state or s.old

slot_at : List(Cells.Slot), U32 -> Cells.Slot
slot_at = |slots, i|
	match slots.get(i.to_u64()) {
		Ok(s) => s
		Err(_) => crash "Cells: no such slot"
	}

home : List(U32), U64 -> U64
home = |table, key| key.times_wrap(0x9E37_79B9_7F4A_7C15).shr_zf_wrap(32).bitwise_and(table.len() - 1)

find_slot : Cells.Book, U64 -> Try(U32, [Absent])
find_slot = |book, key| probe(book, key, home(book.table, key))

probe : Cells.Book, U64, U64 -> Try(U32, [Absent])
probe = |book, key, at| {
	entry = book.table.get(at) ?? 0
	if entry == 0 {
		Err(Absent)
	} else if slot_at(book.slots, entry - 1).key == key {
		Ok(entry - 1)
	} else {
		probe(book, key, (at + 1).bitwise_and(book.table.len() - 1))
	}
}

insert : List(U32), U64, U32, U64 -> List(U32)
insert = |table, key, slot, at|
	if (table.get(at) ?? 0) == 0 {
		table.set(at, slot + 1) ?? []
	} else {
		insert(table, key, slot, (at + 1).bitwise_and(table.len() - 1))
	}

# Fill the table again from the slots, in place.
rehash : Cells.Book -> Cells.Book
rehash = |{ slots, table, free, flying }| { slots, table: rehash_from(slots, clear_from(table, 0), 0), free, flying }

clear_from : List(U32), U64 -> List(U32)
clear_from = |table, i| if (i >= table.len()) table else clear_from(table.set(i, 0) ?? [], i + 1)

rehash_from : List(Cells.Slot), List(U32), U64 -> List(U32)
rehash_from = |slots, table, i|
	match slots.get(i) {
		Ok(s) => {
			at = home(table, s.key)
			next = if (s.state == free_state) table else insert(table, s.key, i.to_u32_wrap(), at)
			rehash_from(slots, next, i + 1)
		}
		Err(_) => table
	}

# Keep the slot of a cell of the zone.
mark : Cells.Book, Grid.Cell, Cells.Mark -> Cells.Book
mark = |book, cell, pin|
	match find_slot(book, Grid.key(cell)) {
		Ok(slot) => mark_slot(book, slot, pin)
		Err(_) => book
	}

mark_slot : Cells.Book, U32, Cells.Mark -> Cells.Book
mark_slot = |{ slots, table, free, flying }, slot, { looks, keep_until, .. }| {
	s = slot_at(slots, slot)
	{ slots: slots.set(slot.to_u64(), { ..s, pin: looks, keep_until }) ?? [], table, free, flying }
}

# Give a free slot to a cell that is not in the cache.
take_free : Cells.Book, U64, U64 -> { book : Cells.Book, slot : U32 }
take_free = |{ slots, table, free, flying }, key, pin| {
	slot = free.last() ?? crash "Cells: no free slot"
	fresh = { key, state: queued_state, old: False, stamp: 0, lane: 0, attempts: 0, retry_ns: 0, failed_ns: 0, data_len: 0, solid_len: 0, pin, keep_until: 0 }
	# Read the place first: with `home` in the call, `table` is shared there and copied.
	at = home(table, key)
	placed = insert(table, key, slot, at)
	{ book: { slots: slots.set(slot.to_u64(), fresh) ?? [], table: placed, free: free.drop_last(1), flying }, slot }
}

# Free one slot. The table is out of date until `rehash`.
evict : Cells.Book, U32 -> Cells.Book
evict = |{ slots, table, free, flying }, slot| {
	s = slot_at(slots, slot)
	{
		slots: slots.set(slot.to_u64(), { ..s, state: free_state, old: False }) ?? [],
		table,
		free: free.append(slot),
		flying: if (s.state == flight_state) flying - 1 else flying,
	}
}

# The slot of a cell of the zone, which must have one: evict cells that the zone does not need.
hold : Cells.Book, Cells.Config, Grid.Cell, Grid.Cell, Cells.Mark -> { book : Cells.Book, slot : U32 }
hold = |book, conf, camera, cell, pin| {
	key = Grid.key(cell)
	match find_slot(book, key) {
		Ok(slot) => { book, slot }
		Err(_) => {
			room = if (book.free.is_empty()) sweep(book, conf, camera, pin, 0) else book
			cleared = if room.free.is_empty() {
				match farthest(room.slots, conf, camera, pin.looks, 0, { slot: 0, far: -1.0 }) {
					Ok(slot) => rehash(evict(room, slot))
					Err(_) => crash "Cells.look: `capacity` is too small for the cells of the zone"
				}
			} else {
				room
			}
			taken = take_free(cleared, key, pin.looks)
			{ book: mark_slot(taken.book, taken.slot, pin), slot: taken.slot }
		}
	}
}

# Evict the cells that are past `keep` and that the zone has not held for `window` steps.
sweep : Cells.Book, Cells.Config, Grid.Cell, Cells.Mark, U64 -> Cells.Book
sweep = |book, conf, camera, pin, i|
	match book.slots.get(i) {
		Ok(s) => {
			next = if s.state != free_state and s.pin != pin.looks and s.keep_until <= pin.tick and !in_view(conf, camera, Grid.from_key(s.key), conf.keep) {
				evict(book, i.to_u32_wrap())
			} else {
				book
			}
			sweep(next, conf, camera, pin, i + 1)
		}
		Err(_) => rehash(book)
	}

farthest : List(Cells.Slot), Cells.Config, Grid.Cell, U64, U64, { slot : U32, far : F32 } -> Try(U32, [None])
farthest = |slots, conf, camera, looks, i, best|
	match slots.get(i) {
		Ok(s) => {
			far = if (s.state == free_state or s.pin == looks) -1.0 else distance_sq(conf, camera, Grid.from_key(s.key))
			farthest(slots, conf, camera, looks, i + 1, if (far > best.far) { slot: i.to_u32_wrap(), far } else best)
		}
		Err(_) => if (best.far < 0) Err(None) else Ok(best.slot)
	}

# The square of the distance from the cell of the camera to a cell, both as boxes. The gaps are
# whole numbers of level 0 cells.
distance_sq : Cells.Config, Grid.Cell, Grid.Cell -> F32
distance_sq = |conf, camera, cell| {
	span = Grid.pow2(cell.level).to_i64()
	gap = |c, m| {
		lo = c.to_i64() * span
		at = m.to_i64()
		(lo - at - 1).max(at - lo - span).max(0).to_f32() * conf.edge
	}
	x = gap(cell.x, camera.x)
	z = gap(cell.z, camera.z)
	y = if (conf.dims == Flat) 0 else gap(cell.y, camera.y)
	x * x + y * y + z * z
}

# True when a cell is within the radius of its level and `keep` of its edges.
in_view : Cells.Config, Grid.Cell, Grid.Cell, F32 -> Bool
in_view = |conf, camera, cell, keep|
	match conf.radii.get(cell.level.to_u64()) {
		Ok(radius) => {
			reach = radius + keep * conf.edge * Grid.pow2(cell.level).to_f32()
			distance_sq(conf, camera, cell) <= reach * reach
		}
		Err(_) => False
	}

# The levels below `levels`, coarse first, and in each level rings from the camera outwards.
pass : Cells.Book, List(U32), Cells.Config, Grid.Cell, U64, U64 -> { book : Cells.Book, near : List(U32) }
pass = |book, near, conf, camera, looks, levels|
	if levels == 0 {
		{ book, near }
	} else {
		level = (levels - 1).to_u32_wrap()
		radius = conf.radii.get(levels - 1) ?? 0
		span = Grid.pow2(level)
		down = |v| if (v < 0) (v - span + 1) // span else v // span
		centre = { x: down(camera.x), y: down(camera.y), z: down(camera.z), level }
		reach = reach_of(radius, conf.edge * span.to_f32())
		done = rings({ book, near }, conf, camera, centre, looks, reach, 0)
		pass(done.book, done.near, conf, camera, looks, levels - 1)
	}

rings : { book : Cells.Book, near : List(U32) }, Cells.Config, Grid.Cell, Grid.Cell, U64, I32, I32 -> { book : Cells.Book, near : List(U32) }
rings = |acc, conf, camera, centre, looks, reach, r|
	if r > reach {
		acc
	} else {
		side = (2 * r + 1).to_u64_wrap()
		total = if (conf.dims == Flat) side * side else side * side * side
		rings(ring(acc, conf, camera, centre, looks, r, 0, total), conf, camera, centre, looks, reach, r + 1)
	}

ring : { book : Cells.Book, near : List(U32) }, Cells.Config, Grid.Cell, Grid.Cell, U64, I32, U64, U64 -> { book : Cells.Book, near : List(U32) }
ring = |acc, conf, camera, centre, looks, r, i, total|
	if i >= total {
		acc
	} else {
		o = offset_of(i, r, conf.dims)
		cell = { x: centre.x + o.x, y: centre.y + o.y, z: centre.z + o.z, level: centre.level }
		on_ring = o.x.abs() == r or o.y.abs() == r or o.z.abs() == r
		next = if on_ring and in_view(conf, camera, cell, 0) and wants(conf, cell) {
			add_near(acc, Grid.key(cell), looks)
		} else {
			acc
		}
		ring(next, conf, camera, centre, looks, r, i + 1, total)
	}

# Put a cell in the list of the near cells. With no free slot it is left out: the zone holds them.
add_near : { book : Cells.Book, near : List(U32) }, U64, U64 -> { book : Cells.Book, near : List(U32) }
add_near = |{ book, near }, key, looks|
	match find_slot(book, key) {
		Ok(slot) => { book, near: near.append(slot) }
		Err(_) =>
			if book.free.is_empty() {
				{ book, near }
			} else {
				# The pin of an older look: the zone does not need this cell.
				taken = take_free(book, key, looks - 1)
				{ book: taken.book, near: near.append(taken.slot) }
			}
	}

# The slot to load next.
choose : Cells.Book, Cells.Config, List(Cells.Pin), List(U32), U64 -> Try(U32, [None])
choose = |book, conf, pins, near, now_ns|
	if book.flying >= conf.in_flight {
		Err(None)
	} else {
		match earliest(book.slots, pins, now_ns, 0, { slot: 0, due: 0, found: False }) {
			Ok(slot) => Ok(slot)
			Err(_) => first_sendable(book.slots, near, now_ns, 0)
		}
	}

sendable : Cells.Slot, U64 -> Bool
sendable = |s, now_ns| s.state == queued_state or (s.state == waiting_state and now_ns >= s.retry_ns)

# Of the cells of the zone, the one whose step is the first.
earliest : List(Cells.Slot), List(Cells.Pin), U64, U64, { slot : U32, due : U64, found : Bool } -> Try(U32, [None])
earliest = |slots, pins, now_ns, i, best|
	match pins.get(i) {
		Ok(p) => {
			better = sendable(slot_at(slots, p.slot), now_ns) and (!best.found or p.due < best.due)
			earliest(slots, pins, now_ns, i + 1, if (better) { slot: p.slot, due: p.due, found: True } else best)
		}
		Err(_) => if (best.found) Ok(best.slot) else Err(None)
	}

first_sendable : List(Cells.Slot), List(U32), U64, U64 -> Try(U32, [None])
first_sendable = |slots, near, now_ns, i|
	match near.get(i) {
		Ok(slot) => if (sendable(slot_at(slots, slot), now_ns)) Ok(slot) else first_sendable(slots, near, now_ns, i + 1)
		Err(_) => Err(None)
	}

set_lane : Cells.Book, U32, U32 -> Cells.Book
set_lane = |{ slots, table, free, flying }, slot, lane| {
	s = slot_at(slots, slot)
	{ slots: slots.set(slot.to_u64(), { ..s, lane }) ?? [], table, free, flying }
}

waiting_slot : List(Cells.Slot), U64, U64 -> Try(U32, [None])
waiting_slot = |slots, stamp, i|
	match slots.get(i) {
		Ok(s) => if (s.state == flight_state and s.stamp == stamp) Ok(i.to_u32_wrap()) else waiting_slot(slots, stamp, i + 1)
		Err(_) => Err(None)
	}

fail : Cells.Book, U64, [Missing, Retry], U64 -> Cells.Book
fail = |book, stamp, why, now_ns|
	match waiting_slot(book.slots, stamp, 0) {
		Ok(slot) => {
			{ slots, table, free, flying } = book
			s = slot_at(slots, slot)
			after = match why {
				Missing => { ..s, state: missing_state, old: False, attempts: 0, data_len: 0, solid_len: 0 }
				Retry => {
					# The delay doubles three times, from 0.5 s to 4 s.
					delay = first_delay_ns.shl_wrap(s.attempts.min(3).to_u8_wrap())
					{ ..s, state: waiting_state, attempts: s.attempts + 1, retry_ns: now_ns + delay, failed_ns: if (s.attempts == 0) now_ns else s.failed_ns }
				}
			}
			{ slots: slots.set(slot.to_u64(), after) ?? [], table, free, flying: flying - 1 }
		}
		Err(_) => book
	}

drop_lanes : Cells.Book, List(U32), U64, U64 -> Cells.Book
drop_lanes = |book, lanes, now_ns, i|
	match book.slots.get(i) {
		Ok(s) => {
			next = if (s.state == flight_state and s.lane != 0 and !lanes.contains(s.lane)) fail(book, s.stamp, Retry, now_ns) else book
			drop_lanes(next, lanes, now_ns, i + 1)
		}
		Err(_) => book
	}

# `into` and the `len` bytes of `from` at `at`. Not `concat`, which gives the second list
# itself for an empty one: the next write to the store would then copy all of it.
refill : List(U8), List(U8), U64, U64 -> List(U8)
refill = |into, from, at, len|
	if len == 0 {
		into
	} else {
		refill(into.append(from.get(at) ?? 0), from, at + 1, len - 1)
	}

copy_list : List(U8), U64, List(U8), U64, U64, U64 -> List(U8)
copy_list = |into, to, from, at, len, i|
	if i >= len {
		into
	} else {
		copy_list(into.set(to + i, from.get(at + i) ?? 0) ?? [], to, from, at, len, i + 1)
	}

# True when the children of a cell are all here and `only` lists one of them or more.
covered : Cells, Grid.Cell -> Bool
covered = |cells, cell| cell.level > 0 and children_from(cells, cell, 0, False)

children_from : Cells, Grid.Cell, I32, Bool -> Bool
children_from = |cells, cell, i, listed| {
	count = if (cells.conf.dims == Flat) 4 else 8
	if i >= count {
		listed
	} else {
		level = cell.level - 1
		# A flat world keeps `y` 0 in all levels.
		y = if (cells.conf.dims == Flat) 0 else cell.y * 2 + i // 4
		child = { x: cell.x * 2 + i % 2, y, z: cell.z * 2 + i // 2 % 2, level }
		cells.here(child) and children_from(cells, cell, i + 1, listed or wants(cells.conf, child))
	}
}

# True when a cell of a coarser level over this one is drawn.
hidden : Cells, Grid.Cell -> Bool
hidden = |cells, cell|
	if cell.level.to_u64() + 1 >= cells.conf.radii.len() {
		False
	} else {
		up = Grid.parent(cell)
		over = if (cells.conf.dims == Flat) { ..up, y: 0 } else up
		drawn = match find_slot(cells.book, Grid.key(over)) {
			Ok(slot) => has_bytes(slot_at(cells.book.slots, slot)) and !covered(cells, over)
			Err(_) => False
		}
		drawn or hidden(cells, over)
	}

shown_from : Cells, a, (a, Grid.Cell, U32 -> a), U64 -> a
shown_from = |cells, acc, f, i|
	match cells.book.slots.get(i) {
		Ok(s) => {
			next = if has_bytes(s) {
				cell = Grid.from_key(s.key)
				if (covered(cells, cell) or hidden(cells, cell)) acc else f(acc, cell, i.to_u32_wrap())
			} else {
				acc
			}
			shown_from(cells, next, f, i + 1)
		}
		Err(_) => acc
	}

# ------------------------------------------------------------ tests

plain : Cells.Config
plain = { dims: Flat, edge: 10, radii: [10], keep: 1, capacity: 64, in_flight: 4, data_bytes: 8, solid_bytes: 4, lanes: [], only: All }

still : Zone
still = Zone.new({ edge: 10, radius: 1, keep: 1, delay: 1, per_step: 8, window: 4 })

cache : Cells.Config -> Cells
cache = |conf|
	match Cells.new(conf) {
		Ok(c) => c
		Err(Refused(why)) => crash "refused: ${Str.join_with(why, ", ")}"
	}

# Two words of data (the key of the cell and the seed), one mesh byte and one solid word.
make_cell : {}, Lane.Job, Lane.Out -> ({}, Lane.Out)
make_cell = |scratch, job, { data, mesh, solid }| {
	key = Grid.key(job.cell)
	two = data.append(key.to_u8_wrap()).append(key.shr_zf_wrap(8).to_u8_wrap()).append(0).append(0)
	(scratch, { data: two.append(job.seed.to_u8_wrap()).append(0).append(0).append(0), mesh: mesh.append(9), solid: solid.append(1).append(2).append(3).append(4) })
}

answer_to : Cells.Want, U64 -> List(U8)
answer_to = |want, seed| Lane.new({}, make_cell).step(Lane.write_job([], { cell: want.cell, seed })).1

# Deliver every load until nothing is wanted, and give their cells in the order of the loads.
load_all : Cells, List(Grid.Cell) -> (Cells, List(Grid.Cell))
load_all = |cells, loaded|
	match cells.next() {
		(after, Want(want)) => load_all(after.deliver(want.stamp, answer_to(want, 7)), loaded.append(want.cell))
		(after, Nothing) => (after, loaded)
	}

at_x : F32 -> Vec3.Vec3
at_x = |x| { x, y: 0, z: 5 }

cell_x : I32 -> Grid.Cell
cell_x = |x| { x, y: 0, z: 0, level: 0 }

word_of : Cells, Grid.Cell -> Try(U32, [Pending, Empty])
word_of = |cells, cell| cells.word(cell, 0)

# The cells within 10 of the camera cell, as a scan finds them.
scan : Grid.Cell -> List(U64)
scan = |camera| {
	range = [-4, -3, -2, -1, 0, 1, 2, 3, 4]
	gap = |k| (k.abs() - 1).max(0).to_f32() * 10
	range.fold([], |l, dz| range.fold(l, |m, dx| if (gap(dx) * gap(dx) + gap(dz) * gap(dz) <= 100) m.append(Grid.key({ x: camera.x + dx, y: 0, z: camera.z + dz, level: 0 })) else m))
}

# The loaded cells are those of a scan, each asked once, the camera cell's ring first.
expect {
	(cells, loaded) = load_all(cache(plain).look(at_x(5), still, 0), [])
	keys = loaded.map(Grid.key)
	keys.len() == scan(cell_x(0)).len() and scan(cell_x(0)).all(|k| keys.contains(k)) and loaded.first() == Ok(cell_x(0))
		and cells.progress() == { wanted: keys.len().to_u32_wrap(), here: keys.len().to_u32_wrap() }
}

# The bytes of a cell, and the answers for places without them.
expect {
	(cells, _) = load_all(cache(plain).look(at_x(5), still, 0), [])
	key = Grid.key(cell_x(1))
	cells.word(cell_x(1), 0) == Ok(key.to_u32_wrap().bitwise_and(0xFFFF)) and cells.word(cell_x(1), 1) == Ok(7) and cells.word(cell_x(1), 2) == Err(Empty)
		and word_of(cells, cell_x(9)) == Err(Pending) and cells.solid(cell_x(1), [8, 8]) == [1, 2, 3, 4] and cells.data(cell_x(1), []).len() == 8 and cells.data(cell_x(9), [5]) == []
}

# The cap holds on a walk, and the cache holds no more cells than it has slots.
expect {
	walk = |cells, x| {
		var $c = cells.look(at_x(x), still, 0)
		var $ok = True
		var $i = 0.U64
		while $i < 10 {
			(c, want) = $c.next()
			$c = c
			$ok = $ok and c.in_flight() <= 4 and c.progress().wanted <= 64
			match want {
				Want(w) => {
					# Two of each four loads never answer.
					if w.stamp % 4 < 2 {
						$c = $c.deliver(w.stamp, answer_to(w, 7))
					}
				}
				Nothing => {}
			}
			$i = $i + 1
		}
		($c, $ok)
	}
	[5, 15, 25, 35, 45, 55, 65, 75, 85, 95].fold((cache(plain), True), |(cells, ok), x| {
		(after, fine) = walk(cells, x)
		(after, ok and fine)
	}).1
}

# A load for a cell that the camera left gives its place to the nearest cell.
expect {
	(c1, w1) = cache({ ..plain, in_flight: 1 }).look(at_x(5), still, 0).next()
	(c2, w2) = c1.look(at_x(505), still, 0).next()
	match (w1, w2) {
		(Want(old), Want(new)) => {
			after = c2.deliver(old.stamp, answer_to(old, 7))
			new.cell == cell_x(50) and c2.in_flight() == 1 and word_of(after, old.cell) == Err(Pending) and after.in_flight() == 1
		}
		_ => False
	}
}

# An answer to a stamp that no cell waits for changes nothing.
expect {
	(cells, want) = cache(plain).look(at_x(5), still, 0).next()
	match want {
		Want(w) => {
			other = cells.deliver(w.stamp + 1, answer_to(w, 7)).failed(w.stamp + 1, Missing)
			other.in_flight() == 1 and !other.here(w.cell) and cells.deliver(w.stamp, answer_to(w, 7)).deliver(w.stamp, answer_to(w, 8)).word(w.cell, 1) == Ok(7)
		}
		Nothing => False
	}
}

# An answer with the bytes of another cell is a failed load.
expect {
	(cells, want) = cache(plain).look(at_x(5), still, 0).next()
	match want {
		Want(w) => {
			after = cells.deliver(w.stamp, answer_to({ ..w, cell: cell_x(9) }, 7))
			!after.here(w.cell) and after.trouble().retrying == 1
		}
		Nothing => False
	}
}

# A walk to and fro over a border loads no cell again.
expect {
	(start, _) = load_all(cache(plain).look(at_x(9), still, 0), [])
	(there, first) = load_all(start.look(at_x(11), still, 0), [])
	(back, _) = load_all(there.look(at_x(9), still, 0), [])
	(_, again) = load_all(back.look(at_x(11), still, 0), [])
	(_, far) = load_all(back.look(at_x(41), still, 0), [])
	!first.is_empty() and again.is_empty() and !far.is_empty()
}

# `Missing` counts as an empty cell and is never asked again.
expect {
	(cells, want) = cache(plain).look(at_x(5), still, 0).next()
	match want {
		Want(w) => {
			(after, loaded) = load_all(cells.failed(w.stamp, Missing), [])
			after.here(w.cell) and word_of(after, w.cell) == Err(Empty) and !loaded.contains(w.cell) and after.trouble().retrying == 0
		}
		Nothing => False
	}
}

# `Retry` waits 0.5, 1, 2 and 4 s, then 4 s again, and `trouble` counts from the first failure.
expect {
	one = { ..plain, radii: [], in_flight: 1 }
	zone = stepped(still, [{ x: 5, z: 5 }])
	retry = |(cells, ok, now), delay| {
		(early, none) = cells.look(at_x(5), zone, now + delay - 1).next()
		(due, want) = early.look(at_x(5), zone, now + delay).next()
		match want {
			Want(w) => (due.failed(w.stamp, Retry), ok and none == Nothing, now + delay)
			Nothing => (due, False, now)
		}
	}
	(first, want) = cache(one).look(at_x(5), zone, 1000).next()
	match want {
		Want(w) => {
			(cells, ok, now) = [500_000_000, 1_000_000_000, 2_000_000_000, 4_000_000_000, 4_000_000_000].fold((first.failed(w.stamp, Retry), True, 1000), retry)
			ok and !cells.here(w.cell) and cells.trouble().retrying == 1 and cells.trouble().seconds == (now - 1000).to_f32() / 1000000000
		}
		Nothing => False
	}
}

stepped : Zone, List(Zone.Spot) -> Zone
stepped = |zone, spots| {
	out : Out(U8, {})
	out = Out.new({ events: 0, cues: { room: 0, window: 0 } })
	zone.step(1, spots, out, |_| 0).0
}

# Cells that `only` leaves out are never asked for and count as empty.
expect {
	keys = [Grid.key(cell_x(0)), Grid.key(cell_x(1))]
	(cells, loaded) = load_all(cache({ ..plain, only: These(keys) }).look(at_x(5), still, 0), [])
	loaded == [cell_x(0), cell_x(1)] and cells.here(cell_x(2)) and word_of(cells, cell_x(2)) == Err(Empty)
}

# A cell that the zone left stays for `window` steps, wherever the camera goes.
expect {
	zone = stepped(still, [{ x: 505, z: 5 }])
	(cells, _) = load_all(cache(plain).look(at_x(5), zone, 0), [])
	after = |z| cells.look(at_x(205), z, 0).look(at_x(405), z, 0).here(cell_x(50))
	out : Out(U8, {})
	out = Out.new({ events: 0, cues: { room: 0, window: 0 } })
	left = |tick| zone.step(tick, [], out, |_| 0).0
	after(left(4)) and !after(left(5))
}

# With no `window`, a cell of the zone stays all the same.
expect {
	zone = stepped(Zone.new({ edge: 10, radius: 1, keep: 1, delay: 1, per_step: 8, window: 0 }), [{ x: 505, z: 5 }])
	(cells, _) = load_all(cache(plain).look(at_x(5), zone, 0), [])
	cells.look(at_x(205), zone, 0).here(cell_x(50))
}

# The cells of the zone come first, and stay when the camera is far and the cache is full.
expect {
	zone = stepped(still, [{ x: 505, z: 5 }])
	(cells, loaded) = load_all(cache({ ..plain, capacity: 22 }).look(at_x(5), zone, 0), [])
	(moved, _) = load_all(cells.look(at_x(205), zone, 0).look(at_x(405), zone, 0), [])
	loaded.first() == Ok(cell_x(50)) and moved.here(cell_x(50))
}

expect Cells.new({ ..plain, capacity: 8 }).map_ok(|_| 0) == Err(Refused(["`capacity` 8 is below the 21 cells that `radii` can need"]))
expect Cells.new({ ..plain, lanes: [3], in_flight: 9 }).map_ok(|_| 0) == Err(Refused(["`in_flight` is at most 8 for each lane"]))
expect Cells.new({ ..plain, only: These([2, 1]) }).map_ok(|_| 0) == Err(Refused(["the keys of `only` must be sorted and unique"]))

# Levels: a cell is drawn until its children cover it, and nothing overlaps.
expect {
	two = { ..plain, radii: [0, 0], in_flight: 1 }
	shown = |cells| cells.fold_shown([], |l, c, _| l.append((c.level, c.x, c.z)))
	load_one = |cells| {
		(after, want) = cells.next()
		match want {
			Want(w) => after.deliver(w.stamp, answer_to(w, 7))
			Nothing => after
		}
	}
	start = cache(two).look({ x: 5, y: 0, z: 5 }, still, 0)
	# The first load is a coarse cell.
	coarse = load_one(start)
	(all, _) = load_all(coarse, [])
	drawn = shown(all)
	covers = |x, z| drawn.keep_if(|(level, cx, cz)| if (level == 1) cx == x // 2 and cz == z // 2 else cx == x and cz == z).len()
	shown(coarse).len() == 1 and covers(0, 0) == 1 and covers(1, 1) <= 1 and drawn.all(|(level, x, z)| level == 1 or covers(x, z) == 1)
}

# ------------------------------------------------------------ the mail and the pen

TestPen := { posts : List((U32, U64, List(U8))) }.{
	post : TestPen, U32, U64, List(U8) -> TestPen
	post = |p, port, stamp, bytes| { posts: p.posts.append((port, stamp, bytes)) }
}

TestMail := { records : List(Cells.Mail), bytes : List(U8) }.{
	fold : TestMail, a, (a, Cells.Mail -> a) -> a
	fold = |m, init, f| m.records.fold(init, f)

	u32_at : TestMail, U64 -> U32
	u32_at = |m, at| Lane.word_at(m.bytes, at)

	copy_into : TestMail, U64, U32, List(U8), U64 -> List(U8)
	copy_into = |m, at, len, into, to| copy_list(into, to, m.bytes, at, len.to_u64(), 0)
}

# The answers of the service to all posts, as mail. `status` of the arrivals: 200 is done.
served : TestPen, U32 -> TestMail
served = |pen, status| pen.posts.fold(
	{ records: [], bytes: [] },
	|mail, (port, stamp, message)| {
		answer = Lane.new({}, make_cell).step(message).1
		at = mail.bytes.len()
		{
			records: mail.records.append({ tag: port, stamp, frame: 1, status, at, len: answer.len().to_u32_wrap() }),
			bytes: mail.bytes.concat(answer),
		}
	},
)

lanes_conf : Cells.Config
lanes_conf = { ..plain, lanes: [4, 6] }

# `ask` posts up to `in_flight` jobs over the lanes, and `take` reads their answers from the mail.
expect {
	(asked, pen) = cache(lanes_conf).look(at_x(5), still, 0).ask(TestPen.{ posts: [] }, 7)
	(taken, pieces) = asked.take(served(pen, 200), [], |l, piece, mail| l.append((piece.cell, mail.u32_at(piece.mesh.at), piece.mesh.len)))
	(again, nothing) = taken.take(served(pen, 200), 0.U64, |n, _, _| n + 1)
	pen.posts.map(|p| p.0) == [6, 4, 6, 4] and pieces.len() == 4 and pieces.first() == Ok((cell_x(0), 9, 1)) and taken.in_flight() == 0 and taken.here(cell_x(0))
		and nothing == 0 and again.in_flight() == 0
}

# A lost answer, mail of another port and a lost lane.
expect {
	(asked, pen) = cache(lanes_conf).look(at_x(5), still, 0).ask(TestPen.{ posts: [] }, 7)
	count = |cells, mail| cells.take(mail, 0.U64, |n, _, _| n + 1)
	(lost, none) = count(asked, served(pen, 11))
	(other, ignored) = count(asked.ports([9]), served(pen, 200))
	none == 0 and lost.in_flight() == 0 and lost.trouble().retrying == 4 and ignored == 0 and other.in_flight() == 0 and other.trouble().retrying == 4
}

# `lost` takes one port away: only its jobs fail, and the other lane still answers.
expect {
	(asked, pen) = cache(lanes_conf).look(at_x(5), still, 0).ask(TestPen.{ posts: [] }, 7)
	left = asked.lost(4)
	(_, pieces) = left.take(served(pen, 200), 0.U64, |n, _, _| n + 1)
	left.lane_ports() == [6] and left.in_flight() == 2 and left.trouble().retrying == 2 and pieces == 2
}

# The loss of a port that is no lane changes nothing, and that of the last lane fails every job.
expect {
	(asked, _) = cache(lanes_conf).look(at_x(5), still, 0).ask(TestPen.{ posts: [] }, 7)
	other = asked.lost(9)
	none = asked.lost(4).lost(6)
	other.lane_ports() == [4, 6] and other.in_flight() == 4 and other.trouble().retrying == 0
		and none.lane_ports() == [] and none.in_flight() == 0 and none.trouble().retrying == 4
}

# ------------------------------------------------------------ one world, whenever the cells arrive

Trip : { zone : Zone, spots : List(Zone.Spot), seen : U64 }

Ev := [Changed(Zone.Change)]

Note := [Quiet].{
	index : Note -> U64
	index = |_| 0
}

trip_zone : Game.Lens(Trip, Zone, b, c)
trip_zone = |w, b, f| {
	(a, c) = f(w.zone, b)
	({ ..w, zone: a }, c)
}

mix : U64, U64 -> U64
mix = |hash, v| hash.times_wrap(0x0000_0100_0000_01B3).bitwise_xor(v)

# What a step can see of a cell. A `Pending` cell would make the result depend on the arrival.
seen_of : Cells, Grid.Cell -> U64
seen_of = |cells, cell|
	match cells.word(cell, 0) {
		Ok(v) => v.to_u64() + 0x1_0000 * (cells.word(cell, 1) ?? 0).to_u64() + 2
		Err(Empty) => 1
		Err(Pending) => 0
	}

# Two focus points, one of them jumps back and forth.
move : Trip, U64 -> Trip
move = |w, tick| {
	ahead = tick.to_f32() * 2.5
	{ ..w, spots: [{ x: ahead, z: 5 }, { x: if (tick % 16 < 8) 200 else 225, z: ahead }] }
}

read_cells : Trip, Cells -> U64
read_cells = |w, cells|
	w.spots.fold(
		w.seen,
		|hash, spot| {
			at = Grid.cell_at(10, 0, { x: spot.x, y: 0, z: spot.z })
			[-1, 0, 1].fold(
				hash,
				|h, dx| {
					cell = { ..at, x: at.x + dx }
					if w.zone.live(cell) mix(h, seen_of(cells, cell)) else mix(h, 3)
				},
			)
		},
	)

trip_spec : Game.Spec(Trip, {}, Ev, Note, Cells)
trip_spec = {
	step_ns: 10_000_000,
	max_steps: 1,
	events: 64,
	cues: { room: 0, window: 0 },
	stores: [],
	phases: [
		Zone.phase("cells", trip_zone, |w| w.zone, |w| w.spots, |cells, cell| cells.here(cell), |change| Changed(change)),
		Game.run("move", |g, ctx| g.edit(|w| move(w, ctx.tick))),
		Game.run_with("read", |g, cells, _| (g.edit(|w| { ..w, seen: read_cells(w, cells) }), cells)),
		Game.on("changes", |g, _, Changed(change)| g.edit(|w| { ..w, seen: mix(w.seen, match change {
			Enter(c) => Grid.key(c) * 2
			Leave(c) => Grid.key(c) * 2 + 1
		}) })),
	],
	huds: [],
	merge: |_, b| b,
}

trip_cells : Cells.Config
trip_cells = { ..plain, radii: [25], capacity: 160, in_flight: 6 }

# How the loads of a run arrive. `spread`: frames of delay that differ between loads.
# `retry_every`: each load with such a stamp fails once. `backwards`: the last load first.
Net : { spread : U64, retry_every : U64, backwards : Bool, seed : U64 }

Load : { want : Cells.Want, due : U64 }

Run : { game : Game.State(Trip, {}, Ev, Note), cells : Cells, loads : List(Load), frame : U64, log : List(U64) }

# The pack index has nothing at these cells.
missing : Grid.Cell -> Bool
missing = |c| (c.x + c.z) % 5 == 0

ask_all : Run, Net -> Run
ask_all = |run, net|
	match run.cells.next() {
		(cells, Want(want)) => {
			due = run.frame + (want.stamp * 7919) % (net.spread + 1)
			ask_all({ ..run, cells, loads: run.loads.append({ want, due }) }, net)
		}
		(cells, Nothing) => { ..run, cells }
	}

arrive : Cells, Net, Load -> Cells
arrive = |cells, net, { want, .. }|
	if net.retry_every > 0 and want.stamp % net.retry_every == 0 {
		cells.failed(want.stamp, Retry)
	} else if missing(want.cell) {
		cells.failed(want.stamp, Missing)
	} else {
		cells.deliver(want.stamp, answer_to(want, net.seed))
	}

# One frame: the cache looks and asks, the due loads arrive, and one step runs if it may.
frame : Run, Net -> Run
frame = |run, net| {
	spot = run.game.user.spots.first() ?? { x: 0, z: 0 }
	cells = run.cells.look({ x: spot.x, y: 0, z: spot.z }, run.game.user.zone, run.frame * 300_000_000)
	asked = ask_all({ ..run, cells }, net)
	due = asked.loads.keep_if(|l| l.due <= asked.frame)
	ordered = if (net.backwards) due.fold([], |l, x| [x].concat(l)) else due
	arrived = ordered.fold(asked.cells, |c, l| arrive(c, net, l))
	(game, after) = Game.one(trip_spec, asked.game, {}, arrived)
	log = if (Game.held(game)) asked.log else asked.log.append(game.user.seen)
	{ game, cells: after, loads: asked.loads.keep_if(|l| l.due > asked.frame), frame: asked.frame + 1, log }
}

new_run : {} -> Run
new_run = |_| {
	zone = Zone.new({ edge: 10, radius: 12, keep: 3, delay: 2, per_step: 5, window: 8 })
	{ game: Game.start(trip_spec, move({ zone, spots: [], seen: 0 }, 0)), cells: cache(trip_cells), loads: [], frame: 0, log: [] }
}

# Frames until `ticks` steps ran, or a thousand frames passed.
play : Run, Net, U64 -> Run
play = |run, net, ticks| if (run.log.len() >= ticks or run.frame >= 1000) run else play(frame(run, net), net, ticks)

fast : Net
fast = { spread: 0, retry_every: 0, backwards: False, seed: 7 }

# 60 steps see the same cells and the same changes with fast, slow, unordered and failing loads.
expect {
	want = play(new_run({}), fast, 60)
	slow = play(new_run({}), { ..fast, spread: 9 }, 60)
	unordered = play(new_run({}), { ..fast, spread: 4, backwards: True }, 60)
	failing = play(new_run({}), { ..fast, spread: 2, retry_every: 3 }, 60)
	want.log.len() == 60 and want.game.user.seen != 0 and slow.log == want.log and unordered.log == want.log and failing.log == want.log
		and slow.frame > want.frame and failing.frame > want.frame
}

# A step 6 steps back runs again with no wait, and gives the same world.
expect {
	saved = play(new_run({}), fast, 30)
	on = play(saved, fast, 36)
	again = play({ ..on, game: saved.game, log: saved.log, loads: [] }, { ..fast, spread: 50 }, 36)
	again.log == on.log and again.frame == on.frame + 6
}

# A world that was saved goes on with an empty cache: it waits for its live cells first.
expect {
	saved = play(new_run({}), fast, 30)
	on = play(saved, fast, 50)
	loaded = play({ ..new_run({}), game: saved.game, log: saved.log }, { ..fast, spread: 6 }, 50)
	loaded.log == on.log and loaded.frame > 20
}

# ------------------------------------------------------------ a new world

# Every order of a list.
orders : List(a) -> List(List(a))
orders = |items|
	if items.len() <= 1 {
		[items]
	} else {
		var $out = []
		var $i = 0.U64
		for item in items {
			rest = items.take_first($i).concat(items.drop_first($i + 1))
			$out = $out.concat(orders(rest).map(|o| [item].concat(o)))
			$i = $i + 1
		}
		$out
	}

mail_of : List((U32, U64, List(U8))) -> TestMail
mail_of = |posts| served(TestPen.{ posts }, 200)

posts_of : Cells, U64 -> (Cells, List((U32, U64, List(U8))))
posts_of = |cells, seed| {
	(asked, pen) = cells.ask(TestPen.{ posts: [] }, seed)
	(asked, pen.posts)
}

new_world : {} -> Cells
new_world = |_| cache({ ..trip_cells, lanes: [4], in_flight: 2 })

# The cells in the zone and view of the first turn of `new_run`.
looked : Cells -> Cells
looked = |cells| {
	start = new_run({}).game.user
	cells.look({ x: 0, y: 0, z: 5 }, stepped(start.zone, start.spots), 0)
}

# Take the answers one at a time.
take_each : Cells, List((U32, U64, List(U8))) -> Cells
take_each = |cells, posts| posts.fold(cells, |c, post| c.take(mail_of([post]), {}, |u, _, _| u).0)

# The log of a world of seed 2 that starts with this cache.
log_with : Cells -> List(U64)
log_with = |cells| play({ ..new_run({}), cells }, { ..fast, seed: 2 }, 40).log

# Two jobs of the old seed are in flight at the restart. Their answers and those of the new seed
# arrive in every order, before and after `restart`, `ask` with the new seed, or in a new cache
# whose stamps are the same: the world is that of a fresh cache.
expect {
	(old, old_posts) = posts_of(looked(new_world({})), 1)
	restarted = looked(old.restart(2))
	(again, new_posts) = posts_of(restarted, 2)
	# `ask` restarts, and the jobs go out after the next look.
	(by_ask, ask_posts) = posts_of(looked(posts_of(old, 2).0), 2)
	(fresh, fresh_posts) = posts_of(looked(new_world({})), 2)
	want = log_with(new_world({}))
	good = |cells, posts| orders(old_posts.concat(posts)).all(|order| {
		taken = take_each(cells, order)
		taken.in_flight() == 0 and posts.all(|post| Lane.read_job(post.2).map_ok(|job| taken.word(job.cell, 1) == Ok(2)) == Ok(True))
	})
	early = take_each(old.restart(2), old_posts)
	new_posts.len() == 2 and ask_posts.len() == 2 and good(again, new_posts) and good(by_ask, ask_posts) and good(fresh, fresh_posts) and early.progress().here == 0
		and want.len() == 40 and orders(old_posts.concat(new_posts)).all(|order| log_with(take_each(again, order)) == want)
		and log_with(looked(old.restart(2))) == want
}

# A restart in the middle of a run: loads of the old world that end later change nothing.
expect {
	midway = play(new_run({}), { ..fast, spread: 6 }, 20)
	late = midway.loads.fold(midway.cells.restart(2), |c, l| c.deliver(l.want.stamp, answer_to(l.want, 7)))
	lost = midway.loads.fold(late, |c, l| c.failed(l.want.stamp, Missing))
	!midway.loads.is_empty() and lost.progress().wanted == 0 and log_with(lost) == log_with(new_world({}))
}

# A failure of the old world does not reach a load of the new one: their stamps differ.
expect {
	(cells, before) = cache(plain).look(at_x(5), still, 0).next()
	(after, now) = cells.restart(2).look(at_x(5), still, 0).next()
	match (before, now) {
		(Want(old), Want(new)) => {
			told = after.failed(old.stamp, Missing)
			told.in_flight() == 1 and !told.here(new.cell)
		}
		_ => False
	}
}

# A file of an authored cell belongs to no seed.
expect {
	(cells, want) = cache(plain).restart(9).look(at_x(5), still, 0).next()
	match want {
		Want(w) => {
			file = answer_to(w, 7).set(28, 0) ?? []
			cells.deliver(w.stamp, answer_to(w, 7)).in_flight() == 1 and cells.deliver(w.stamp, file).here(w.cell)
		}
		Nothing => False
	}
}
# The cells of `renew` keep their bytes and stay in the picture until their new answers, and an answer to
# a job of before is dropped.
expect {
	(full, loaded) = load_all(cache(plain).renew(7).look(at_x(5), still, 0), [])
	(renewed, want) = full.renew(8).next()
	drawn = |c| c.fold_shown(0.U64, |n, _, _| n + 1)
	match want {
		Want(w) => {
			between = renewed.look(at_x(5), still, 0).renew(8)
			(twice, again) = between.renew(9).next()
			fresh = between.deliver(w.stamp, answer_to(w, 8))
			late = twice.deliver(w.stamp, answer_to(w, 8))
			same_cell = match again {
				Want(second) => second.cell == w.cell
				Nothing => False
			}
			w.cell == cell_x(0) and between.in_flight() == 1 and drawn(between) == loaded.len() and between.here(w.cell) and between.word(w.cell, 1) == Ok(7)
				and fresh.word(w.cell, 1) == Ok(8) and fresh.word(cell_x(1), 1) == Ok(7) and fresh.in_flight() == 0
				and same_cell and twice.in_flight() == 1 and late.in_flight() == 1 and late.word(w.cell, 1) == Ok(7)
		}
		Nothing => False
	}
}

# `renew_in` asks only the cells at the boxes again, and they keep their bytes until then. A job of before
# is dropped and leaves its place free. The margin is a share of the edge of 10 m.
expect {
	(full, loaded) = load_all(cache({ ..plain, in_flight: 1 }).look(at_x(5), still, 0), [])
	box = |x0, x1| { min: { x: x0, z: 4 }, max: { x: x1, z: 5 } }
	again = |boxes, margin| load_all(full.renew_in(boxes, margin), []).1
	(flown, first) = full.renew_in([box(4, 5)], 0).next()
	twice = flown.renew_in([box(4, 5)], 0)
	stamp = match first {
		Want(w) => w.stamp
		Nothing => 0
	}
	again([box(4, 5)], 0) == [cell_x(0)] and again([box(4, 9)], 0.2).len() == 2 and again([box(4, 5), box(3, 12)], 0).len() == 2 and again([], 0) == [] and again([box(-900, 900)], 1).len() < loaded.len() + 1
		and full.renew_in([box(4, 5)], 0).here(cell_x(0)) and flown.in_flight() == 1 and twice.in_flight() == 0 and twice.has_next() and !flown.has_next()
		and twice.deliver(stamp, []).has_next()
}

# A renewed cell whose load fails keeps its bytes, one that is now missing has none, and a restart
# after `renew` leaves none of the old cells.
expect {
	(full, _) = load_all(cache(plain).renew(7).look(at_x(5), still, 0), [])
	(renewed, want) = full.renew(8).next()
	drawn = |c| c.fold_shown(0.U64, |n, _, _| n + 1)
	match want {
		Want(w) => {
			torn = renewed.failed(w.stamp, Retry)
			gone = renewed.failed(w.stamp, Missing)
			torn.word(w.cell, 1) == Ok(7) and torn.trouble().retrying == 1 and gone.word(w.cell, 1) == Err(Empty) and drawn(gone) + 1 == drawn(torn)
				and drawn(renewed.restart(9)) == 0
		}
		Nothing => False
	}
}

# A walk away from a renewed cell frees its place, and it is not drawn there.
expect {
	(full, loaded) = load_all(cache({ ..plain, only: These([Grid.key(cell_x(0))]) }).renew(7).look(at_x(5), still, 0), [])
	drawn = |c| c.fold_shown(0.U64, |n, _, _| n + 1)
	loaded.len() == 1 and drawn(full.renew(8)) == 1 and drawn(full.renew(8).look(at_x(905), still, 0)) == 0
}

# `ask` after `renew` posts the jobs with the new seed, and all cells get their new bytes.
expect {
	(asked, pen) = cache(lanes_conf).look(at_x(5), still, 0).ask(TestPen.{ posts: [] }, 7)
	(first, _) = asked.take(served(pen, 200), 0.U64, |n, _, _| n + 1)
	(again, pen2) = first.renew(8).ask(TestPen.{ posts: [] }, 8)
	(late, dropped) = again.take(served(pen, 200), 0.U64, |n, _, _| n + 1)
	(done, pieces) = late.take(served(pen2, 200), 0.U64, |n, _, _| n + 1)
	dropped == 0 and pieces == 4 and late.word(cell_x(0), 1) == Ok(7) and done.word(cell_x(0), 1) == Ok(8)
}


# `has_next` says what `next` gives, and `has_only` whether the config lists the cells.
expect {
	config : Cells.Config
	config = { dims: Flat, edge: 32, radii: [40], keep: 1, capacity: 64, in_flight: 2, data_bytes: 4, solid_bytes: 0, lanes: [], only: All }
	match Cells.new(config) {
		Ok(cells) => {
			near = cells.look({ x: 1, y: 0, z: 1 }, Zone.new({ edge: 32, radius: 1, keep: 1, delay: 1, per_step: 1, window: 1 }), 0)
			(one, _) = near.next()
			(two, _) = one.next()
			[cells, near, one, two].map(|c| c.has_next()) == [False, True, True, False] and !cells.has_only() and cells.edge().to_bits() == F32.to_bits(32)
		}
		Err(Refused(_)) => False
	}
}
