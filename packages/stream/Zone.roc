import core.Out
import core.Game
import core.Store
import math.Vec3
import Grid

## The cells of a flat world where the simulation runs: cells of level 0 around the focus points.
## It is part of the world record of a game, and a function of the focus points of the past steps
## only. A wanted cell gets the step at which it takes effect. That step does not run until the
## cache holds the bytes of the cell, so the time at which they arrive changes no result.
Zone :: {
	edge : F32,
	radius : F32,
	keep : F32,
	delay : U64,
	per_step : U64,
	window : U64,
	# In the order of the keys.
	cells : List(Zone.Slot),
	# The last step.
	tick : U64,
	# Scratch list of a step: the cells that it adds.
	fresh : List(Zone.Fresh),
	# The latest step that a cell waits for, and the number of cells that wait for it.
	last_due : U64,
	last_count : U64,
}.{

	## `edge`: of a cell. A cell is wanted when a focus point is at most `radius` from it, and it
	## leaves when all are more than `radius + keep` from it. `delay`: steps from the want to the
	## entry, at least 1. `per_step`: at most this many cells enter in one step. `window`: the
	## steps for which the cache keeps the bytes of a cell that the zone no longer holds. Make it
	## the deepest rollback and the most steps of one turn.
	Config : { edge : F32, radius : F32, keep : F32, delay : U64, per_step : U64, window : U64 }

	## A focus point, such as a player.
	Spot : { x : F32, z : F32 }

	## All `Leave` of a step come before its `Enter`, and each group is in the order of the keys.
	Change : [Enter(Grid.Cell), Leave(Grid.Cell)]

	## Engine.
	Slot : { key : U64, due : U64, live : Bool }

	## Engine.
	Fresh : { key : U64, far : F32 }

	## What a save keeps of a zone: its cells and their steps. The lengths and times of the config
	## are not in it, so a game can change them and load an older save.
	Saved : { tick : U64, last_due : U64, last_count : U64, cells : List(Zone.Slot) }

	new : Zone.Config -> Zone
	new = |{ edge, radius, keep, delay, per_step, window }| {
		if !(edge > 0) or per_step == 0 {
			crash "Zone.new: `edge` and `per_step` must be above 0"
		}
		# Room for the cells of four focus points that are apart.
		side = 2 * ((radius + keep) / edge).floor_to_u32_try().map_ok(|n| n.to_u64()).ok_or(0) + 4
		room = 4 * side * side
		{ edge, radius, keep, delay, per_step, window, tick: 0, cells: List.with_capacity(room), fresh: List.with_capacity(side * side), last_due: 0, last_count: 0 }
	}

	saved : Zone -> Zone.Saved
	saved = |{ tick, last_due, last_count, cells, .. }| { tick, last_due, last_count, cells }

	## `zone` with the cells of a save, in its own lists. `BadZone`: the cells are not in the order
	## of their keys, or a step is out of range, as in a damaged file. Call `Cells.restart` with it.
	restore : Zone, Zone.Saved -> Try(Zone, [BadZone])
	restore = |{ edge, radius, keep, delay, per_step, window, cells, fresh, .. }, kept| {
		if kept.tick > max_step or kept.last_due > max_step or !fits(kept.cells, kept, 0) {
			return Err(BadZone)
		}
		Ok(
			{
				edge,
				radius,
				keep,
				delay,
				per_step,
				window,
				tick: kept.tick,
				cells: kept.cells.fold(cells.clear(), |l, s| l.append(s)),
				fresh: fresh.clear(),
				last_due: kept.last_due,
				last_count: kept.last_count,
			},
		)
	}

	## The phase of the zone. Put it first. `lens` and `get`: the zone in the world record.
	## `spots`: the focus points, a list that the world record holds. `here`: whether the cache
	## has the bytes of a cell, or knows that there are none (`Cells.here`). `to_event`: the event
	## of the game for a change.
	phase : Str, Game.Lens(w, Zone, Store.Both(List(Zone.Spot), Out(ev, c)), Out(ev, c)), (w -> Zone), (w -> List(Zone.Spot)), (x, Grid.Cell -> Bool), (Zone.Change -> ev) -> Game.Phase(w, i, ev, c, x)
	phase = |name, lens, get, spots, here, to_event| Game.custom(
		{
			name,
			turn: |w, x| (w, x),
			ready: |w, x, tick| (w, x, get(w).ready(tick, x, here)),
			run: |g, x, ctx| (g.through_out(lens, spots, |zone, at, out| zone.step(ctx.tick, at, out, to_event)), x),
		},
	)

	## Engine: True when every cell that is in effect in step `tick` has its bytes. It also asks
	## for the cells that are live: after a rollback or a load the cache may not hold them.
	ready : Zone, U64, x, (x, Grid.Cell -> Bool) -> Bool
	ready = |zone, tick, x, here| ready_from(zone.cells, 0, tick, x, here)

	## Engine: one step.
	step : Zone, U64, List(Zone.Spot), Out(ev, c), (Zone.Change -> ev) -> (Zone, Out(ev, c))
	step = |{ edge, radius, keep, delay, per_step, window, tick: _, cells, fresh, last_due, last_count }, tick, spots, out, to_event| {
		reach = radius + keep
		left = leave({ cells, out }, { edge, reach_sq: reach * reach }, spots, to_event, 0, 0)
		entered = enter(left.cells, left.out, tick, to_event, 0)
		found = find(fresh.clear(), entered.cells, spots, edge, radius, 0)
		# `found` must not be used after this: a second use makes the sort copy the list.
		ordered = order(found, 1)
		added = add(entered.cells, ordered, { earliest: tick + delay, per_step, last_due, last_count }, 0)
		(
			{ edge, radius, keep, delay, per_step, window, tick, cells: added.cells, fresh: ordered.clear(), last_due: added.last_due, last_count: added.last_count },
			entered.out,
		)
	}

	## True when the cell is in the simulation. Only for such a cell may a step read the cache.
	live : Zone, Grid.Cell -> Bool
	live = |zone, cell|
		match zone.cells.get(lower_bound(zone.cells, Grid.key(cell), 0, zone.cells.len())) {
			Ok(s) => s.live and s.key == Grid.key(cell)
			Err(_) => False
		}

	## `live` for the cell at a point of the ground plane.
	live_at : Zone, F32, F32 -> Bool
	live_at = |zone, x, z| zone.live(Grid.cell_at(zone.edge, 0, { x, y: 0, z }))

	## The edge of a cell.
	edge_of : Zone -> F32
	edge_of = |zone| zone.edge

	## Engine: the cells whose bytes the cache must hold, each with the step that needs it.
	fold_cells : Zone, a, (a, Grid.Cell, U64 -> a) -> a
	fold_cells = |zone, init, f| zone.cells.fold(init, |acc, s| f(acc, Grid.from_key(s.key), s.due))

	## Engine: the last step, and `window` of the config.
	history : Zone -> { tick : U64, window : U64 }
	history = |zone| { tick: zone.tick, window: zone.window }

	## `into` with the content of `src`, in its own lists, for the copy function of `Rewind`.
	copy_from : Zone, Zone -> Zone
	copy_from = |{ cells, fresh, .. }, src| {
		edge: src.edge,
		radius: src.radius,
		keep: src.keep,
		delay: src.delay,
		per_step: src.per_step,
		window: src.window,
		tick: src.tick,
		cells: src.cells.fold(cells.clear(), |l, s| l.append(s)),
		fresh,
		last_due: src.last_due,
		last_count: src.last_count,
	}
}

# The highest step of a save, so that the steps after a load cannot overflow.
max_step : U64
max_step = 0x20_0000_0000_0000

# The keys go up, no cell waits longer than the last one, and a live cell has had its step.
fits : List(Zone.Slot), Zone.Saved, U64 -> Bool
fits = |cells, kept, i|
	match cells.get(i) {
		Ok(s) => {
			after = i == 0 or (cells.get(i - 1).map_ok(|before| before.key < s.key) ?? False)
			after and s.due <= kept.last_due and (!s.live or s.due <= kept.tick) and fits(cells, kept, i + 1)
		}
		Err(_) => True
	}

ready_from : List(Zone.Slot), U64, U64, x, (x, Grid.Cell -> Bool) -> Bool
ready_from = |cells, i, tick, x, here|
	match cells.get(i) {
		Ok(s) => (s.due > tick or here(x, Grid.from_key(s.key))) and ready_from(cells, i + 1, tick, x, here)
		Err(_) => True
	}

# The list with its first `n` items.
shorten : List(a), U64 -> List(a)
shorten = |l, n| {
	len = l.len()
	if (n >= len) l else if (n == 0) l.clear() else l.drop_last(len - n)
}

# The square of the distance from a focus point to a cell.
far_sq : Grid.Cell, F32, Zone.Spot -> F32
far_sq = |cell, edge, spot| {
	gap = |at, v| {
		lo = at.to_f32() * edge
		if (v < lo) lo - v else if (v > lo + edge) v - lo - edge else 0
	}
	dx = gap(cell.x, spot.x)
	dz = gap(cell.z, spot.z)
	dx * dx + dz * dz
}

# Without the cells that all focus points left. `to` is where the next cell that stays goes.
leave : { cells : List(Zone.Slot), out : Out(ev, c) }, { edge : F32, reach_sq : F32 }, List(Zone.Spot), (Zone.Change -> ev), U64, U64 -> { cells : List(Zone.Slot), out : Out(ev, c) }
leave = |{ cells, out }, at, spots, to_event, i, to|
	match cells.get(i) {
		Ok(s) => {
			cell = Grid.from_key(s.key)
			if spots.all(|p| far_sq(cell, at.edge, p) > at.reach_sq) {
				told = if (s.live) out.emit(to_event(Leave(cell))) else out
				leave({ cells, out: told }, at, spots, to_event, i + 1, to)
			} else {
				leave({ cells: cells.set(to, s) ?? [], out }, at, spots, to_event, i + 1, to + 1)
			}
		}
		Err(_) => { cells: shorten(cells, to), out }
	}

# The cells whose step has come enter.
enter : List(Zone.Slot), Out(ev, c), U64, (Zone.Change -> ev), U64 -> { cells : List(Zone.Slot), out : Out(ev, c) }
enter = |cells, out, tick, to_event, i|
	match cells.get(i) {
		Ok(s) =>
			if !s.live and s.due <= tick {
				enter(cells.set(i, { ..s, live: True }) ?? [], out.emit(to_event(Enter(Grid.from_key(s.key)))), tick, to_event, i + 1)
			} else {
				enter(cells, out, tick, to_event, i + 1)
			}
		Err(_) => { cells, out }
	}

# The index of the first cell with a key of `key` or more.
lower_bound : List(Zone.Slot), U64, U64, U64 -> U64
lower_bound = |cells, key, lo, hi|
	if lo >= hi {
		lo
	} else {
		mid = (lo + hi) // 2
		match cells.get(mid) {
			Ok(s) => if (s.key < key) lower_bound(cells, key, mid + 1, hi) else lower_bound(cells, key, lo, mid)
			Err(_) => lo
		}
	}

# The wanted cells that are not in the zone, each once, with the distance to the nearest point.
find : List(Zone.Fresh), List(Zone.Slot), List(Zone.Spot), F32, F32, U64 -> List(Zone.Fresh)
find = |fresh, cells, spots, edge, radius, i|
	match spots.get(i) {
		Ok(p) => {
			centre = Grid.cell_at(edge, 0, { x: p.x, y: 0, z: p.z })
			around = Grid.cell_at(edge, 0, { x: radius, y: 0, z: 0 }).x + 1
			find(find_around(fresh, cells, p, { edge, radius, centre, around }, -around, -around), cells, spots, edge, radius, i + 1)
		}
		Err(_) => fresh
	}

find_around : List(Zone.Fresh), List(Zone.Slot), Zone.Spot, { edge : F32, radius : F32, centre : Grid.Cell, around : I32 }, I32, I32 -> List(Zone.Fresh)
find_around = |fresh, cells, spot, at, dx, dz|
	if dx > at.around {
		fresh
	} else if dz > at.around {
		find_around(fresh, cells, spot, at, dx + 1, -at.around)
	} else {
		cell = { x: at.centre.x + dx, y: 0, z: at.centre.z + dz, level: 0 }
		far = far_sq(cell, at.edge, spot)
		next = if far <= at.radius * at.radius {
			key = Grid.key(cell)
			is_there = match cells.get(lower_bound(cells, key, 0, cells.len())) {
				Ok(s) => s.key == key
				Err(_) => False
			}
			if (is_there) fresh else note(fresh, key, far, 0)
		} else {
			fresh
		}
		find_around(next, cells, spot, at, dx, dz + 1)
	}

# Add a cell, or keep the lesser distance of one that another focus point found.
note : List(Zone.Fresh), U64, F32, U64 -> List(Zone.Fresh)
note = |fresh, key, far, i|
	match fresh.get(i) {
		Ok(f) =>
			if f.key == key {
				if (far < f.far) fresh.set(i, { key, far }) ?? [] else fresh
			} else {
				note(fresh, key, far, i + 1)
			}
		Err(_) => fresh.append({ key, far })
	}

# Nearest first, and by key for equal distances, so that the order of the focus points does not
# matter. An insertion sort: it allocates nothing.
order : List(Zone.Fresh), U64 -> List(Zone.Fresh)
order = |fresh, i| if (i >= fresh.len()) fresh else order(sink(fresh, i), i + 1)

sink : List(Zone.Fresh), U64 -> List(Zone.Fresh)
sink = |fresh, i|
	if i == 0 {
		fresh
	} else {
		match (fresh.get(i - 1), fresh.get(i)) {
			(Ok(a), Ok(b)) =>
				if b.far < a.far or (b.far == a.far and b.key < a.key) {
					sink(fresh.swap(i - 1, i) ?? [], i - 1)
				} else {
					fresh
				}
			_ => fresh
		}
	}

# Give each new cell its step and put it in its place.
add : List(Zone.Slot), List(Zone.Fresh), { earliest : U64, per_step : U64, last_due : U64, last_count : U64 }, U64 -> { cells : List(Zone.Slot), last_due : U64, last_count : U64 }
add = |cells, fresh, at, i|
	match fresh.get(i) {
		Ok(f) => {
			(due, count) = if at.earliest > at.last_due {
				(at.earliest, 1)
			} else if at.last_count < at.per_step {
				(at.last_due, at.last_count + 1)
			} else {
				(at.last_due + 1, 1)
			}
			place = lower_bound(cells, f.key, 0, cells.len())
			placed = move_down(cells.append({ key: f.key, due, live: False }), cells.len(), place)
			add(placed, fresh, { ..at, last_due: due, last_count: count }, i + 1)
		}
		Err(_) => { cells, last_due: at.last_due, last_count: at.last_count }
	}

move_down : List(Zone.Slot), U64, U64 -> List(Zone.Slot)
move_down = |cells, from, to| if (from <= to) cells else move_down(cells.swap(from - 1, from) ?? [], from - 1, to)

# ------------------------------------------------------------ tests

Said : [Came(Grid.Cell), Went(Grid.Cell)]

said : Zone.Change -> Said
said = |change|
	match change {
		Enter(c) => Came(c)
		Leave(c) => Went(c)
	}

conf : Zone.Config
conf = { edge: 10, radius: 4, keep: 2, delay: 3, per_step: 2, window: 4 }

# Steps `from` to `to` with the same focus points: the zone and the changes of each step.
steps : Zone, U64, U64, List(Zone.Spot) -> (Zone, List((U64, List(Str))))
steps = |zone, from, to, spots|
	if from > to {
		(zone, [])
	} else {
		out : Out(Said, {})
		out = Out.new({ events: 0, cues: { room: 0, window: 0 } })
		(next, told) = zone.step(from, spots, out, said)
		(last, rest) = steps(next, from + 1, to, spots)
		(last, [(from, names(told, 0))].concat(rest))
	}

names : Out(Said, {}), U64 -> List(Str)
names = |out, i| {
	{ events, .. } = out
	match events.at(i) {
		Ok(Came(c)) => ["+${c.x.to_str()},${c.z.to_str()}"].concat(names(out, i + 1))
		Ok(Went(c)) => ["-${c.x.to_str()},${c.z.to_str()}"].concat(names(out, i + 1))
		Err(_) => []
	}
}

changes : Zone, U64, U64, List(Zone.Spot) -> List((U64, List(Str)))
changes = |zone, from, to, spots| steps(zone, from, to, spots).1.keep_if(|t| !t.1.is_empty())

# At (5, 5) with radius 4 one cell is in reach. At (9, 9) it is that cell and three more, and the
# diagonal one is the farthest, so it enters last.
expect changes(Zone.new(conf), 1, 9, [{ x: 5, z: 5 }]) == [(4, ["+0,0"])]
expect changes(Zone.new(conf), 1, 9, [{ x: 9, z: 9 }]) == [(4, ["+0,0", "+1,0"]), (5, ["+0,1", "+1,1"])]

# The order of the focus points does not matter.
expect {
	a = { x: 5, z: 5 }
	b = { x: 105, z: 5 }
	c = { x: 55, z: 35 }
	changes(Zone.new(conf), 1, 9, [a, b, c]) == changes(Zone.new(conf), 1, 9, [c, b, a])
}

# `Leave` comes before `Enter`, and a cell stays until it is `radius + keep` away.
expect {
	(zone, _) = steps(Zone.new({ ..conf, delay: 1 }), 1, 3, [{ x: 5, z: 5 }])
	(near, kept) = steps(zone, 4, 5, [{ x: 15.9, z: 5 }])
	(_, moved) = steps(near, 6, 7, [{ x: 16.1, z: 5 }])
	kept == [(4, []), (5, ["+1,0"])] and moved == [(6, ["-0,0"]), (7, ["+2,0"])]
}

# In one step, the cells that leave come first.
expect {
	(zone, _) = steps(Zone.new({ ..conf, delay: 1 }), 1, 2, [{ x: 5, z: 5 }])
	(waiting, _) = steps(zone, 3, 3, [{ x: 5, z: 5 }, { x: 205, z: 5 }])
	(_, both) = steps(waiting, 4, 4, [{ x: 205, z: 5 }])
	both == [(4, ["-0,0", "+20,0"])]
}

# A cell that goes out of reach before its step leaves without a change.
expect {
	(zone, _) = steps(Zone.new(conf), 1, 1, [{ x: 5, z: 5 }])
	changes(zone, 2, 9, []) == []
}

# `ready` asks for the cells that wait for this step and for the live ones, and for no others.
expect {
	(zone, _) = steps(Zone.new(conf), 1, 1, [{ x: 5, z: 5 }])
	none = |_, _| False
	(after, _) = steps(zone, 2, 5, [{ x: 5, z: 5 }])
	zone.ready(3, {}, none) and !zone.ready(4, {}, none) and zone.ready(4, {}, |_, _| True) and !after.ready(9, {}, none)
}

expect {
	(zone, _) = steps(Zone.new(conf), 1, 4, [{ x: 5, z: 5 }])
	zone.live_at(9.9, 0) and !zone.live_at(10.1, 0) and zone.live({ x: 0, y: 0, z: 0, level: 0 }) and !Zone.new(conf).live_at(5, 5)
}

# The cells that wait for their step keep their places, also after a copy.
expect {
	near = [{ x: 9, z: 9 }]
	both = [{ x: 9, z: 9 }, { x: 205, z: 5 }]
	(zone, _) = steps(Zone.new({ ..conf, per_step: 1 }), 1, 2, near)
	copy = Zone.new({ ..conf, per_step: 1 }).copy_from(zone)
	changes(copy, 3, 9, both) == changes(zone, 3, 9, both) and changes(zone, 3, 9, both).len() == 5
}

# A copy has the content of its source and goes on as it would.
expect {
	spots = [{ x: 9, z: 9 }]
	(zone, _) = steps(Zone.new(conf), 1, 4, spots)
	(other, _) = steps(Zone.new(conf), 1, 2, [{ x: 500, z: 0 }])
	copy = other.copy_from(zone)
	changes(copy, 5, 9, spots) == changes(zone, 5, 9, spots) and changes(copy, 5, 9, []) == changes(zone, 5, 9, [])
}

# A saved zone goes on as the zone that was saved, also from a zone with other cells.
expect {
	spots = [{ x: 9, z: 9 }]
	(zone, _) = steps(Zone.new(conf), 1, 4, spots)
	(other, _) = steps(Zone.new(conf), 1, 2, [{ x: 500, z: 0 }])
	match other.restore(zone.saved()) {
		Ok(back) => changes(back, 5, 9, spots) == changes(zone, 5, 9, spots) and changes(back, 5, 9, []) == changes(zone, 5, 9, [])
		Err(_) => False
	}
}

# `restore` refuses cells out of order or twice, a live cell before its step, a cell that waits
# longer than the last one, and steps that are too high.
expect {
	zone = Zone.new(conf)
	cell = |key, due, live| { key, due, live }
	good = { tick: 5, last_due: 7, last_count: 1, cells: [cell(1, 5, True), cell(2, 7, False)] }
	bad = [
		{ ..good, cells: [cell(2, 5, True), cell(1, 7, False)] },
		{ ..good, cells: [cell(1, 5, True), cell(1, 7, False)] },
		{ ..good, cells: [cell(1, 6, True)] },
		{ ..good, cells: [cell(1, 8, False)] },
		{ ..good, tick: 0x20_0000_0000_0001 },
		{ ..good, last_due: 0x20_0000_0000_0001 },
	]
	zone.restore(good).is_ok() and bad.all(|kept| zone.restore(kept).is_err())
}

# The cells that waited at the save keep their place in the queue after a load.
expect {
	near = [{ x: 9, z: 9 }]
	both = [{ x: 9, z: 9 }, { x: 205, z: 5 }]
	(zone, _) = steps(Zone.new({ ..conf, per_step: 1 }), 1, 2, near)
	match Zone.new({ ..conf, per_step: 1 }).restore(zone.saved()) {
		Ok(back) => changes(back, 3, 9, both) == changes(zone, 3, 9, both)
		Err(_) => False
	}
}
