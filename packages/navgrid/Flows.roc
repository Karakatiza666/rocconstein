import Grid

## The flow fields of the goals that units walk to. A field has, for each cell of a `Grid`, the
## integer distance to the goal and the step that leads there. A step costs 5 straight and 7
## diagonal times the cost of the cell that it leaves; a diagonal step needs both cells beside it
## open. `crowd.Field` has the same rules on the GPU.
##
##     (flows2, route) = flows.want(grid, { goal: at, reach: 0 })   # in each step that follows it
##     flows3 = flows2.work(grid, 8192)                              # one share of the work
##     match flows3.way(grid, route, { x, z }) { Go(dir) => .. }
##
## `work` computes at most the given number of cells, the fields that no unit can follow yet
## first, and goes on in the next call. The result does not depend on the limit. A number of
## cells is the limit, never a time, so all machines of a lockstep game do the same work.
Flows :: {
	width : U64,
	height : U64,
	dist : List(U32),
	dirs : List(U8),
	heads : List(U32),
	next : List(U32),
	prev : List(U32),
	slots : List(Flows.Slot),
	current : U64,
	at : U32,
	queued : U64,
	round : U64,
	made : U64,
	serial : U32,
	seen : U64,
	popped : U64,
}.{
	## A field in use. It is plain data: keep it in an entity.
	Route : { slot : U32, serial : U32 }

	## A route to nothing: `way` says `Gone`.
	no_route : Flows.Route
	no_route = { slot: 0, serial: 0 }

	## What a unit at a point does:
	##
	## | Answer | Meaning |
	## | --- | --- |
	## | `Go(dir)` | walk along the unit vector |
	## | `Near` | the cell is a goal cell: walk straight to the own point |
	## | `Wait` | the field has not reached the cell yet, or a new wall is ahead |
	## | `Blocked` | no path leads from the cell to the goal |
	## | `Gone` | the route has no field (any more): call `want` again |
	Way : [Go(Grid.Point), Near, Wait, Blocked, Gone]

	Slot : { state : U8, old : Bool, goal : U64, reach2 : U32, key : U64, island : U32, serial : U32, used : U64, order : U64 }

	## A `Flows` for a save: the goals, the progress of the work and the directions that the
	## grid cannot give again. It is plain data.
	Saved : {
		width : U64,
		height : U64,
		slots : List({ state : U8, goal : U64, reach2 : U32, serial : U32, used : U64, order : U64, dirs : List(U8) }),
		current : U64,
		popped : U64,
		round : U64,
		made : U64,
		serial : U32,
	}

	## The state for a save. A field that is complete or in work is computed again by
	## `restored`, so only a field that is computed again after a stamp keeps its directions: a
	## byte for each cell. Stamps that no `work` has read yet are read here, on a copy: the game
	## that goes on is not changed, so a machine can save alone.
	saved : Flows, Grid -> Flows.Saved
	saved = |unread, nav| {
		flows = sync(unread, nav)
		n = flows.width * flows.height
		var $slots = List.with_capacity(flows.slots.len())
		var $i = 0.U64
		while $i < flows.slots.len() {
			s = flows.slots.get($i) ?? crash "Flows.saved: no slot"
			kept = if (s.old) flows.dirs.sublist({ start: $i * n, len: n }) else []
			dirs = if (s.state == again) forget_unreached(kept, flows.dist.sublist({ start: $i * n, len: n }), 0, n) else kept
			$slots = $slots.append({ state: s.state, goal: s.goal, reach2: s.reach2, serial: s.serial, used: s.used, order: s.order, dirs })
			$i = $i + 1
		}
		{ width: flows.width, height: flows.height, slots: $slots, current: flows.current, popped: flows.popped, round: flows.round, made: flows.made, serial: flows.serial }
	}

	## The `Flows` of a save, over the grid with the same costs and walls as at the save. It
	## answers as the saved one does in every later step. It computes the complete fields at
	## once. `BadSave`: the data does not fit the grid.
	restored : Grid, Flows.Saved -> Try(Flows, [BadSave])
	restored = |nav, data| {
		count = data.slots.len()
		if count == 0 or count > 0xFFFF or data.current > count {
			return Err(BadSave)
		}
		empty = Flows.new(nav, { slots: count.to_u32_wrap() })
		if empty.width != data.width or empty.height != data.height {
			return Err(BadSave)
		}
		n = empty.width * empty.height
		var $slots = empty.slots
		var $i = 0.U64
		while $i < count {
			s = data.slots.get($i) ?? return Err(BadSave)
			if s.state > complete or s.goal >= n or (!s.dirs.is_empty() and s.dirs.len() != n) or ((s.state == working) != ($i == data.current)) {
				return Err(BadSave)
			}
			costs = nav.cell_costs()
			slot = {
				state: s.state,
				old: !s.dirs.is_empty(),
				goal: s.goal,
				reach2: s.reach2,
				key: if (s.state == free) 0 else key_of(costs, empty.width, empty.height, s.goal, s.reach2),
				island: if (s.state == free) Grid.no_island else island_of(nav, empty.width, empty.height, s.goal, s.reach2),
				serial: s.serial,
				used: s.used,
				order: s.order,
			}
			$slots = $slots.set($i, slot) ?? []
			$i = $i + 1
		}
		var $f = { ..empty, slots: $slots, round: data.round, made: data.made, serial: data.serial }
		# The complete fields first: they share the queue with the one in work, which is last.
		var $k = 0.U64
		while $k < count {
			s = data.slots.get($k) ?? return Err(BadSave)
			if s.state == complete {
				$f = start($f, nav, $k)
				$f = expand($f, nav, n).flows
			} else if s.state == again {
				$f = reset($f, nav, $k)
				$f = load_dirs($f, $k, s.dirs)
				$f = reach_dirs($f, $k)
			}
			$k = $k + 1
		}
		if data.current < count {
			s = data.slots.get(data.current) ?? return Err(BadSave)
			$f = start($f, nav, data.current)
			$f = load_dirs($f, data.current, s.dirs)
			$f = expand($f, nav, data.popped).flows
			# The work of a saved field never ends it: a field with an empty queue is complete.
			if $f.current != data.current {
				return Err(BadSave)
			}
		}
		Ok($f)
	}

	## Room for `slots` fields over a grid of the size of `navgrid`. A field takes 5 bytes for each
	## cell, and the queue of the work 8 more bytes for each cell.
	new : Grid, { slots : U32 } -> Flows
	new = |nav, { slots }| {
		if slots == 0 {
			crash "Flows.new: `slots` must be above 0"
		}
		{ width, height, cell: _ } = nav.size()
		n = width.to_u64() * height.to_u64()
		s = slots.to_u64()
		{
			width: width.to_u64(),
			height: height.to_u64(),
			dist: List.repeat(unreached, n * s),
			dirs: List.repeat(0, n * s),
			heads: List.repeat(none, buckets),
			next: List.repeat(none, n),
			prev: List.repeat(none, n),
			slots: List.repeat({ state: free, old: Bool.False, goal: 0, reach2: 0, key: 0, island: Grid.no_island, serial: 0, used: 0, order: 0 }, s),
			current: s,
			at: 0,
			queued: 0,
			round: 1,
			made: 0,
			serial: 0,
			seen: nav.version(),
			popped: 0,
		}
	}

	## The route to `goal`, and the mark that it is in use. Call it in each step in which a unit
	## follows the route: the same goal gives the same route, and a stamp or an eviction is
	## mended by the next call.
	##
	## With `reach` below the side of a cell the goal cells are those of the block of 4 by 4
	## cells around `goal` that are joined to its cell inside the block, so units with goals
	## close to each other share one field. With a larger `reach` they are all open cells whose
	## middle is at most `reach` from the middle of the goal cell, up to 64 cells; the goal may
	## then be in a wall, such as a building that is the target.
	##
	## A new goal takes a free slot, or the one whose route was asked for longest ago. When every
	## slot was asked for since the call of `work` before the last one, the route has no field:
	## `way` says `Gone` until a slot is free.
	want : Flows, Grid, { goal : Grid.Point, reach : F32 } -> (Flows, Flows.Route)
	want = |flows, nav, { goal, reach }| {
		cells = (reach / nav.size().cell).min(64)
		reach2 = if (cells >= 1) (cells * cells).floor_to_i32_try().map_ok(|v| v.to_u32_wrap()) ?? 0 else 0
		routed(flows, nav, goal, reach2)
	}

	## The route to the one cell `cell`, which `want` widens to a block: for a unit that moves
	## in turns, give its own cell and read `reached` and `path`.
	want_cell : Flows, Grid, Grid.Cell -> (Flows, Flows.Route)
	want_cell = |flows, nav, cell| routed(flows, nav, nav.middle(cell), one_cell)

	## The way of one unit to its own goal. `Near` when the line to the goal is open: walk
	## straight, and no field is asked for. Else the field of the goal: `want` and `way` in
	## one, `Wait` also when every slot is taken. So a goal behind a corner cannot be
	## forgotten, as it is when a game walks straight to all near goals.
	##
	##     (flows2, way) = flows.lead(grid, at, { goal: unit.to, reach: 3 })
	##     next = Ranks.steer(grid, { at, to: unit.to, push, way, speed, dt })
	lead : Flows, Grid, Grid.Point, { goal : Grid.Point, reach : F32 } -> (Flows, Flows.Way)
	lead = |flows, nav, at, asked|
		if nav.open(at, asked.goal) {
			(flows, Near)
		} else {
			(wanted, route) = flows.want(nav, asked)
			said = match wanted.way(nav, route, at) {
				Gone => Wait
				other => other
			}
			(wanted, said)
		}

	## A limit for `work` in a step that fits most games: 0.6 ms of wasm on a loaded machine of
	## 2026, and at most 1 ms in the steps in which a field starts. A field over 256 x 256 cells
	## is complete after 9 steps, and a unit has its way as soon as the field reaches its cell.
	step_limit : U64
	step_limit = 8192

	## At most `limit` cells of the fields that are not complete, and no start of one more field
	## after those of `limit * 16` cells have been cleared.
	work : Flows, Grid, U64 -> Flows
	work = |flows, nav, limit| {
		synced = sync(flows, nav)
		var $f = { ..synced, round: synced.round + 1 }
		var $left = limit
		# Clearing a field before its start takes about the time of one sixteenth of its cells.
		# Where many fields are complete at once, this keeps the call near the time of its limit.
		var $cleared = 0.U64
		var $more = Bool.True
		while $more and $left > 0 {
			if $f.current == $f.slots.len() {
				match waiting($f.slots) {
					Ok(i) if $cleared < limit => {
						$f = start($f, nav, i)
						$cleared = $cleared + $f.width * $f.height // 16
					}
					_ => {
						$more = Bool.False
					}
				}
			} else {
				before = $left
				done = expand($f, nav, before)
				$left = before - done.cells
				$f = done.flows
			}
		}
		$f
	}

	## What a unit at `from` does to follow `route`.
	way : Flows, Grid, Flows.Route, Grid.Point -> Flows.Way
	way = |flows, nav, route, from| {
		s = route.slot.to_u64()
		slot = match flows.slots.get(s) {
			Ok(x) => x
			Err(_) => return Gone
		}
		if slot.state == free or slot.serial != route.serial {
			return Gone
		}
		n = flows.width * flows.height
		i = nav.index(from)
		costs = nav.cell_costs()
		if (costs.get(i) ?? 255) == 255 {
			# A unit that was pushed into a wall walks out on the side with the shortest path.
			return escape(flows, costs, s * n, i, slot, nav.directions())
		}
		# The islands have new numbers until `sync` has read a change.
		if flows.seen == nav.version() and slot.island != mixed and (nav.islands().get(i) ?? Grid.no_island) != slot.island {
			return Blocked
		}
		if slot.state == fresh {
			return Wait
		}
		d = flows.dist.get(s * n + i) ?? unreached
		if slot.state == complete and d == unreached {
			return Blocked
		}
		# A field that waits to be computed again keeps the distances of before until then. A
		# cell that it had not reached has the step of a field before, which no unit may follow.
		waits = slot.state == again
		code = if (waits and d == unreached) 0 else flows.dirs.get(s * n + i) ?? 0
		if code == 0 {
			if (if (waits) goal_cell(flows, costs, slot, i) else d == 0) Near else Wait
		} else {
			step = code.to_u64() - 1
			if (costs.get(neighbour(i, step, flows.width)) ?? 255) == 255 {
				Wait
			} else {
				Go(vector(step))
			}
		}
	}

	## The distance from `from` to the goal of `route`: 5 for each straight step over cells of
	## cost 1. `Unreached` while the field is not there, and where no path is.
	distance : Flows, Grid, Flows.Route, Grid.Point -> Try(U32, [Unreached, Gone])
	distance = |flows, nav, route, from| {
		s = route.slot.to_u64()
		match flows.slots.get(s) {
			Ok(slot) => if slot.state == free or slot.serial != route.serial {
				Err(Gone)
			} else if slot.state == fresh {
				Err(Unreached)
			} else if slot.state == again {
				if (goal_cell(flows, nav.cell_costs(), slot, nav.index(from))) Ok(0) else Err(Unreached)
			} else {
				d = flows.dist.get(s * flows.width * flows.height + nav.index(from)) ?? unreached
				if (d == unreached) Err(Unreached) else Ok(d)
			}
			Err(_) => Err(Gone)
		}
	}

	## The cells with a distance of at most `budget` from the goal of `route`, with their
	## distances, row by row. For a unit that moves in turns: give its
	## cell as the goal (`want_cell`), `work` the field to the end, and each distance is what
	## the cells cost that the unit enters on the way there, 5 for each straight step on land of
	## cost 1 and 7 for a diagonal one. Empty while the field is not complete.
	reached : Flows, Grid, Flows.Route, U32 -> List({ cell : Grid.Cell, cost : U32 })
	reached = |flows, grid, route, budget| {
		s = route.slot.to_u64()
		var $out = []
		match flows.slots.get(s) {
			Ok(slot) if slot.state == complete and slot.serial == route.serial => {
				n = flows.width * flows.height
				var $i = 0.U64
				while $i < n {
					d = flows.dist.get(s * n + $i) ?? unreached
					if d != unreached and d <= budget {
						$out = $out.append({ cell: grid.cell_at(grid.center($i)), cost: d })
					}
					$i = $i + 1
				}
			}
			_ => {}
		}
		$out
	}

	## The cells of the way from the goal of `route` to `to`, both ends among them: the path that a unit of a turn game walks (`reached`). `Unreached` while the field
	## is not complete, and where no path is.
	path : Flows, Grid, Flows.Route, Grid.Cell -> Try(List(Grid.Cell), [Unreached, Gone])
	path = |flows, grid, route, to| {
		s = route.slot.to_u64()
		slot = match flows.slots.get(s) {
			Ok(x) => x
			Err(_) => return Err(Gone)
		}
		if slot.state == free or slot.serial != route.serial {
			return Err(Gone)
		}
		base = s * flows.width * flows.height
		var $i = grid.index(grid.middle(to))
		if slot.state != complete or (flows.dist.get(base + $i) ?? unreached) == unreached {
			return Err(Unreached)
		}
		var $back = [to]
		var $code = flows.dirs.get(base + $i) ?? 0
		while $code != 0 {
			$i = neighbour($i, $code.to_u64() - 1, flows.width)
			$back = $back.append(grid.cell_at(grid.center($i)))
			$code = flows.dirs.get(base + $i) ?? 0
		}
		Ok($back.fold_rev([], |at, out| out.append(at)))
	}

	## Whether no field has work left.
	idle : Flows -> Bool
	idle = |flows| flows.current == flows.slots.len() and waiting(flows.slots).is_err()
}

unreached : U32
unreached = 0xFFFF_FFFF

none : U32
none = 0xFFFF_FFFF

# The states of a slot: no goal; never computed; to be computed again, with the old field in
# use; in work; complete.
free : U8
free = 0

fresh : U8
fresh = 1

again : U8
again = 2

working : U8
working = 3

complete : U8
complete = 4

# The island of a goal in more than one island.
mixed : U32
mixed = 0xFFFF_FFFE

# The queue is a ring of buckets by distance. No step costs more than 7 * 254, so the distances
# in the queue differ by less than the number of buckets.
buckets : U64
buckets = 2048

# The `reach2` of a goal of one cell, above that of every disc.
one_cell : U32
one_cell = 0xFFFF_FFFF

routed : Flows, Grid, Grid.Point, U32 -> (Flows, Flows.Route)
routed = |flows, nav, goal, reach2| {
	f = sync(flows, nav)
	cell = nav.index(goal)
	costs = nav.cell_costs()
	key = key_of(costs, f.width, f.height, cell, reach2)
	match find(f.slots, key, reach2) {
		Ok(i) => {
			slot = f.slots.get(i) ?? crash "Flows.want: no slot"
			used = { ..slot, used: f.round }
			({ ..f, slots: f.slots.set(i, used) ?? [] }, { slot: i.to_u32_wrap(), serial: slot.serial })
		}
		Err(_) => match oldest(f.slots, f.round) {
			Ok(i) => take(f, nav, i, { goal: cell, reach2, key })
			Err(_) => (f, Flows.no_route)
		}
	}
}

# The side of a block of goal cells.
block : U64
block = 4

# The cell beside cell `i`: straight steps 0 to 3, diagonal steps 4 to 7, as `crowd.Field` numbers
# them. Only for a step that stays in the grid.
neighbour : U64, U64, U64 -> U64
neighbour = |i, step, width|
	match step {
		0 => i.plus_wrap(1)
		1 => i.minus_wrap(1)
		2 => i.plus_wrap(width)
		3 => i.minus_wrap(width)
		4 => i.plus_wrap(width).plus_wrap(1)
		5 => i.plus_wrap(width).minus_wrap(1)
		6 => i.minus_wrap(width).plus_wrap(1)
		_ => i.minus_wrap(width).minus_wrap(1)
	}

vector : U64 -> Grid.Point
vector = |step| {
	d = 0.70710677.F32
	n = -0.70710677.F32
	match step {
		0 => { x: 1, z: 0 }
		1 => { x: -1, z: 0 }
		2 => { x: 0, z: 1 }
		3 => { x: 0, z: -1 }
		4 => { x: d, z: d }
		5 => { x: n, z: d }
		6 => { x: d, z: n }
		_ => { x: n, z: n }
	}
}

# ------------------------------------------------------------ goals

# The square that holds the goal cells of a goal, and for a block the bits of those cells.
Area : { x0 : U64, z0 : U64, x1 : U64, z1 : U64, x : U64, z : U64, reach2 : U32, mask : U64 }

area_of : List(U8), U64, U64, U64, U32 -> Area
area_of = |costs, width, height, goal, reach2| {
	x = goal % width
	z = goal // width
	if reach2 == one_cell {
		{ x0: x, z0: z, x1: x + 1, z1: z + 1, x, z, reach2, mask: 0 }
	} else if reach2 == 0 {
		x0 = x - x % block
		z0 = z - z % block
		x1 = (x0 + block).min(width)
		z1 = (z0 + block).min(height)
		{ x0, z0, x1, z1, x, z, reach2, mask: block_mask(costs, width, { x0, z0, x1, z1 }, (z - z0) * block + (x - x0)) }
	} else {
		var $r = 0.U64
		while ($r + 1) * ($r + 1) <= reach2.to_u64() {
			$r = $r + 1
		}
		{ x0: x - x.min($r), z0: z - z.min($r), x1: (x + $r + 1).min(width), z1: (z + $r + 1).min(height), x, z, reach2, mask: 0 }
	}
}

# The open cells of a block that are joined to the cell of bit `at` inside the block; all its
# open cells when that cell is a wall. Bit `4 * dz + dx` is a cell.
block_mask : List(U8), U64, { x0 : U64, z0 : U64, x1 : U64, z1 : U64 }, U64 -> U64
block_mask = |costs, width, { x0, z0, x1, z1 }, at| {
	var $open = 0.U64
	var $z = z0
	while $z < z1 {
		var $x = x0
		while $x < x1 {
			if (costs.get($z * width + $x) ?? 255) != 255 {
				$open = $open.bitwise_or((1.U64).shl_wrap((($z - z0) * block + ($x - x0)).to_u8_wrap()))
			}
			$x = $x + 1
		}
		$z = $z + 1
	}
	var $m = (1.U64).shl_wrap(at.to_u8_wrap()).bitwise_and($open)
	if $m == 0 {
		return $open
	}
	var $grows = Bool.True
	while $grows {
		grown = $m
			.bitwise_or($m.bitwise_and(0xEEEE).shr_zf_wrap(1))
			.bitwise_or($m.bitwise_and(0x7777).shl_wrap(1))
			.bitwise_or($m.shr_zf_wrap(4))
			.bitwise_or($m.shl_wrap(4))
			.bitwise_and($open)
		$grows = grown != $m
		$m = grown
	}
	$m
}

is_goal : Area, List(U8), U64, U64, U64 -> Bool
is_goal = |a, costs, width, x, z|
	if a.reach2 == 0 {
		a.mask.bitwise_and((1.U64).shl_wrap(((z - a.z0) * block + (x - a.x0)).to_u8_wrap())) != 0
	} else {
		dx = if (x > a.x) x - a.x else a.x - x
		dz = if (z > a.z) z - a.z else a.z - z
		dx * dx + dz * dz <= a.reach2.to_u64() and (costs.get(z * width + x) ?? 255) != 255
	}

# Goals with the same cells have the same key, for a block; a larger reach is its own goal.
key_of : List(U8), U64, U64, U64, U32 -> U64
key_of = |costs, width, height, goal, reach2|
	if reach2 == 0 {
		a = area_of(costs, width, height, goal, reach2)
		(a.z0 * width + a.x0).shl_wrap(32).bitwise_or(a.mask)
	} else {
		goal
	}

# The island of the goal cells: `no_island` when there is none, `mixed` for more than one.
island_of : Grid, U64, U64, U64, U32 -> U32
island_of = |nav, width, height, goal, reach2| {
	costs = nav.cell_costs()
	labels = nav.islands()
	a = area_of(costs, width, height, goal, reach2)
	var $island = Grid.no_island
	var $z = a.z0
	while $z < a.z1 {
		var $x = a.x0
		while $x < a.x1 {
			if is_goal(a, costs, width, $x, $z) {
				l = labels.get($z * width + $x) ?? Grid.no_island
				$island = if ($island == Grid.no_island or $island == l) l else mixed
			}
			$x = $x + 1
		}
		$z = $z + 1
	}
	$island
}

# ------------------------------------------------------------ slots

find : List(Flows.Slot), U64, U32 -> Try(U64, [NotFound])
find = |slots, key, reach2| {
	var $i = 0.U64
	n = slots.len()
	while $i < n {
		match slots.get($i) {
			Ok(s) => if s.state != free and s.key == key and s.reach2 == reach2 {
				return Ok($i)
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	Err(NotFound)
}

# A free slot, or the one that was asked for longest ago and not since the `work` before the last.
# Of equals the older field.
oldest : List(Flows.Slot), U64 -> Try(U64, [Full])
oldest = |slots, round| {
	var $best = slots.len()
	var $used = 0.U64
	var $order = 0.U64
	var $i = 0.U64
	n = slots.len()
	while $i < n {
		match slots.get($i) {
			Ok(s) => {
				if s.state == free {
					return Ok($i)
				}
				if s.used + 1 < round and ($best == n or s.used < $used or (s.used == $used and s.order < $order)) {
					$best = $i
					$used = s.used
					$order = s.order
				}
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	if ($best == n) Err(Full) else Ok($best)
}

# The next field to compute: one that no unit can follow yet, then one that was stamped on, each
# the oldest first.
waiting : List(Flows.Slot) -> Try(U64, [NotFound])
waiting = |slots| {
	var $best = slots.len()
	var $state = again + 1
	var $order = 0.U64
	var $i = 0.U64
	n = slots.len()
	while $i < n {
		match slots.get($i) {
			Ok(s) => if (s.state == fresh or s.state == again) and (s.state < $state or (s.state == $state and s.order < $order)) {
				$best = $i
				$state = s.state
				$order = s.order
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	if ($best == n) Err(NotFound) else Ok($best)
}

# Give slot `i` to a new goal.
take : Flows, Grid, U64, { goal : U64, reach2 : U32, key : U64 } -> (Flows, Flows.Route)
take = |flows, nav, i, { goal, reach2, key }| {
	{ width, height, dist, dirs, heads, next, prev, slots, current, at, queued, round, made, serial, seen, popped } = flows
	new_serial = serial + 1
	slot = { state: fresh, old: Bool.False, goal, reach2, key, island: island_of(nav, width, height, goal, reach2), serial: new_serial, used: round, order: made }
	# The field in work stops when its slot is taken.
	stops = current == i
	(
		{
			width,
			height,
			dist,
			dirs,
			heads: if (stops) emptied(heads) else heads,
			next,
			prev,
			slots: slots.set(i, slot) ?? [],
			current: if (stops) slots.len() else current,
			at,
			queued: if (stops) 0 else queued,
			round,
			made: made + 1,
			serial: new_serial,
			seen,
			popped: if (stops) 0 else popped,
		},
		{ slot: i.to_u32_wrap(), serial: new_serial },
	)
}

emptied : List(U32) -> List(U32)
emptied = |heads| {
	var $h = heads
	var $i = 0.U64
	while $i < buckets {
		$h = $h.set($i, none) ?? []
		$i = $i + 1
	}
	$h
}

# The way out of a wall: the step to the open cell beside `i` with the shortest path, or the
# first open one while the field has reached none.
escape : Flows, List(U8), U64, U64, Flows.Slot, U64 -> Flows.Way
escape = |flows, costs, base, i, slot, open_ways| {
	width = flows.width
	height = flows.height
	x = i % width
	z = i // width
	var $best = unreached
	var $step = 0.U64
	var $found = Bool.False
	var $k = 0.U64
	while $k < open_ways {
		east = $k == 0 or $k == 4 or $k == 6
		west = $k == 1 or $k == 5 or $k == 7
		south = $k == 2 or $k == 4 or $k == 5
		north = $k == 3 or $k == 6 or $k == 7
		inside = (!east or x + 1 < width) and (!west or x > 0) and (!south or z + 1 < height) and (!north or z > 0)
		if inside {
			to = neighbour(i, $k, width)
			# A fresh slot has the distances of the goal that had it before.
			d =
				if slot.state == fresh {
					unreached
				} else if slot.state == again {
					if (goal_cell(flows, costs, slot, to)) 0 else unreached
				} else {
					flows.dist.get(base + to) ?? unreached
				}
			if (costs.get(to) ?? 255) != 255 and (d < $best or !$found) {
				$found = Bool.True
				$best = d
				$step = $k
			}
		}
		$k = $k + 1
	}
	if ($found) Go(vector($step)) else Blocked
}

# ------------------------------------------------------------ changes of the grid

# Read the stamps since the last call: a field whose work has read a stamped cell starts again.
sync : Flows, Grid -> Flows
sync = |flows, nav| {
	version = nav.version()
	seen = flows.seen
	if version == seen {
		return flows
	}
	size = nav.size()
	if size.width.to_u64() != flows.width or size.height.to_u64() != flows.height {
		crash "Flows: the grid has another size than that of `Flows.new`"
	}
	var $f = { ..flows, seen: version }
	var $i = 0.U64
	count = flows.slots.len()
	while $i < count {
		$f = sync_slot($f, nav, seen, $i)
		$i = $i + 1
	}
	$f
}

sync_slot : Flows, Grid, U64, U64 -> Flows
sync_slot = |flows, nav, seen, i| {
	slot = flows.slots.get(i) ?? crash "Flows: no slot"
	if slot.state == free {
		return flows
	}
	restarts = slot.state != fresh and slot.state != again and stamped(nav, flows.dist, i * flows.width * flows.height, slot, flows.width, flows.height, seen)
	# The goal cells may have changed, and the islands have new numbers.
	costs = nav.cell_costs()
	key = key_of(costs, flows.width, flows.height, slot.goal, slot.reach2)
	island = island_of(nav, flows.width, flows.height, slot.goal, slot.reach2)
	{ width, height, dist, dirs, heads, next, prev, slots, current, at, queued, round, made, serial, seen: now, popped } = flows
	stops = restarts and current == i
	# No cell is written here, so that a stamp costs a step little however many fields it
	# restarts. `start` clears the field when its turn comes.
	{
		width,
		height,
		dist,
		dirs,
		heads: if (stops) emptied(heads) else heads,
		next,
		prev,
		slots: slots.set(i, { ..slot, state: if (restarts) again else slot.state, old: slot.old or restarts, key, island }) ?? [],
		current: if (stops) slots.len() else current,
		at,
		queued: if (stops) 0 else queued,
		round,
		made,
		serial,
		seen: now,
		popped: if (stops) 0 else popped,
	}
}

# A step of a cell without a distance can be one of a field before the last: no answer reads it
# while the field is complete, and a field that is computed again must not show it.
forget_unreached : List(U8), List(U32), U64, U64 -> List(U8)
forget_unreached = |dirs, dist, base, n| {
	var $dirs = dirs
	var $i = 0.U64
	while $i < n {
		if (dist.get(base + $i) ?? unreached) == unreached {
			$dirs = $dirs.set(base + $i, 0) ?? []
		}
		$i = $i + 1
	}
	$dirs
}

# `forget_unreached` for the field of slot `s`.
forget : Flows, U64 -> Flows
forget = |flows, s| {
	{ width, height, dist, dirs, heads, next, prev, slots, current, at, queued, round, made, serial, seen, popped } = flows
	n = width * height
	{ width, height, dist, dirs: forget_unreached(dirs, dist, s * n, n), heads, next, prev, slots, current, at, queued, round, made, serial, seen, popped }
}

# Give each cell of slot `s` with a step a distance, as a field that waits has, so that its
# steps are followed and kept. `load_dirs` alone leaves them without one.
reach_dirs : Flows, U64 -> Flows
reach_dirs = |flows, s| {
	{ width, height, dist, dirs, heads, next, prev, slots, current, at, queued, round, made, serial, seen, popped } = flows
	base = s * width * height
	var $dist = dist
	var $i = 0.U64
	while $i < width * height {
		if (dirs.get(base + $i) ?? 0) != 0 {
			$dist = $dist.set(base + $i, 0) ?? []
		}
		$i = $i + 1
	}
	{ width, height, dist: $dist, dirs, heads, next, prev, slots, current, at, queued, round, made, serial, seen, popped }
}

# Whether cell `i` is a goal cell of the field of `slot`, by the grid of today.
goal_cell : Flows, List(U8), Flows.Slot, U64 -> Bool
goal_cell = |flows, costs, slot, i| {
	a = area_of(costs, flows.width, flows.height, slot.goal, slot.reach2)
	x = i % flows.width
	z = i // flows.width
	x >= a.x0 and x < a.x1 and z >= a.z0 and z < a.z1 and is_goal(a, costs, flows.width, x, z)
}

load_dirs : Flows, U64, List(U8) -> Flows
load_dirs = |flows, s, saved| {
	{ width, height, dist, dirs, heads, next, prev, slots, current, at, queued, round, made, serial, seen, popped } = flows
	base = s * width * height
	var $dirs = dirs
	var $i = 0.U64
	while $i < saved.len() {
		$dirs = $dirs.set(base + $i, saved.get($i) ?? 0) ?? []
		$i = $i + 1
	}
	{ width, height, dist, dirs: $dirs, heads, next, prev, slots, current, at, queued, round, made, serial, seen, popped }
}

# Whether a change after `seen` touched what the field of `slot` has read: a cell with a distance
# at most one cell from the change, or the goal.
stamped : Grid, List(U32), U64, Flows.Slot, U64, U64, U64 -> Bool
stamped = |nav, dist, base, slot, width, height, seen| {
	costs = nav.cell_costs()
	a = area_of(costs, width, height, slot.goal, slot.reach2)
	var $v = seen + 1
	while $v <= nav.version() {
		match nav.change($v) {
			Err(_) => return Bool.True
			Ok(r) => {
				x0 = r.x.to_u64() - r.x.to_u64().min(1)
				z0 = r.z.to_u64() - r.z.to_u64().min(1)
				x1 = (r.x.to_u64() + r.width.to_u64() + 1).min(width)
				z1 = (r.z.to_u64() + r.height.to_u64() + 1).min(height)
				if x0 < a.x1 and a.x0 < x1 and z0 < a.z1 and a.z0 < z1 {
					return Bool.True
				}
				var $z = z0
				while $z < z1 {
					var $x = x0
					while $x < x1 {
						if (dist.get(base + $z * width + $x) ?? unreached) != unreached {
							return Bool.True
						}
						$x = $x + 1
					}
					$z = $z + 1
				}
			}
		}
		$v = $v + 1
	}
	Bool.False
}

# ------------------------------------------------------------ the work

# No distances in the field of slot `s` but 0 at its goal cells, which have no direction.
reset : Flows, Grid, U64 -> Flows
reset = |flows, nav, s| {
	{ width, height, dist, dirs, heads, next, prev, slots, current, at, queued, round, made, serial, seen, popped } = flows
	slot = slots.get(s) ?? crash "Flows: no slot"
	costs = nav.cell_costs()
	n = width * height
	base = s * n
	var $dist = dist
	var $dirs = dirs
	var $i = 0.U64
	while $i < n {
		$dist = $dist.set(base + $i, unreached) ?? []
		$i = $i + 1
	}
	a = area_of(costs, width, height, slot.goal, slot.reach2)
	var $z = a.z0
	while $z < a.z1 {
		var $x = a.x0
		while $x < a.x1 {
			if is_goal(a, costs, width, $x, $z) {
				c = $z * width + $x
				$dist = $dist.set(base + c, 0) ?? []
				$dirs = $dirs.set(base + c, 0) ?? []
			}
			$x = $x + 1
		}
		$z = $z + 1
	}
	{ width, height, dist: $dist, dirs: $dirs, heads, next, prev, slots, current, at, queued, round, made, serial, seen, popped }
}

# Start the work on the field of slot `s`, with its goal cells in the queue. A new goal has no
# directions; a field that is computed again keeps the old ones until the work writes new ones.
start : Flows, Grid, U64 -> Flows
start = |flows, nav, s| {
	state = (flows.slots.get(s) ?? crash "Flows: no slot").state
	cleared = if (state == again) forget(flows, s) else flows
	{ width, height, dist, dirs, heads, next, prev, slots, current: _, at: _, queued: _, round, made, serial, seen, popped: _ } = reset(cleared, nav, s)
	slot = slots.get(s) ?? crash "Flows: no slot"
	costs = nav.cell_costs()
	n = width * height
	base = s * n
	var $dirs = dirs
	if slot.state == fresh {
		var $k = 0.U64
		while $k < n {
			$dirs = $dirs.set(base + $k, 0) ?? []
			$k = $k + 1
		}
	}
	var $heads = heads
	var $next = next
	var $prev = prev
	var $queued = 0.U64
	a = area_of(costs, width, height, slot.goal, slot.reach2)
	var $z = a.z0
	while $z < a.z1 {
		var $x = a.x0
		while $x < a.x1 {
			if is_goal(a, costs, width, $x, $z) {
				c = $z * width + $x
				head = $heads.get(0) ?? none
				$next = $next.set(c, head) ?? []
				$prev = $prev.set(c, none) ?? []
				if head != none {
					$prev = $prev.set(head.to_u64(), c.to_u32_wrap()) ?? []
				}
				$heads = $heads.set(0, c.to_u32_wrap()) ?? []
				$queued = $queued + 1
			}
			$x = $x + 1
		}
		$z = $z + 1
	}
	{
		width,
		height,
		dist,
		dirs: $dirs,
		heads: $heads,
		next: $next,
		prev: $prev,
		slots: slots.set(s, { ..slot, state: working }) ?? [],
		current: s,
		at: 0,
		queued: $queued,
		round,
		made,
		serial,
		seen,
		popped: 0,
	}
}

# Dijkstra with buckets: take at most `limit` cells with the least distance from the queue. A
# cell that leaves the queue has its final distance: it gets its step, the first neighbour that
# is on a shortest path, and its neighbours get shorter distances through it.
expand : Flows, Grid, U64 -> { flows : Flows, cells : U64 }
expand = |flows, nav, limit| {
	{ width, height, dist, dirs, heads, next, prev, slots, current, at, queued, round, made, serial, seen, popped } = flows
	open_ways = nav.directions()
	costs = nav.cell_costs()
	n = width * height
	base = current * n
	var $dist = dist
	var $dirs = dirs
	var $heads = heads
	var $next = next
	var $prev = prev
	var $at = at
	var $queued = queued
	var $cells = 0.U64
	while $queued > 0 and $cells < limit {
		bucket = $at.to_u64() % buckets
		first = $heads.get(bucket) ?? none
		if first == none {
			$at = $at + 1
		} else {
			i = first.to_u64()
			after = $next.get(i) ?? none
			# The cells of this bucket have their final distance, so nothing reads the back link
			# of the next one again.
			$heads = $heads.set(bucket, after) ?? []
			$queued = $queued - 1
			$cells = $cells + 1
			own = $at
			cost_here = (costs.get(i) ?? 255).to_u32()
			x = i % width
			east = x + 1 < width and (costs.get(i + 1) ?? 255) != 255
			west = x > 0 and (costs.get(i.minus_wrap(1)) ?? 255) != 255
			south = i + width < n and (costs.get(i + width) ?? 255) != 255
			north = i >= width and (costs.get(i.minus_wrap(width)) ?? 255) != 255
			var $code = 0.U8
			var $k = 0.U64
			while $k < open_ways {
				allowed = match $k {
					0 => east
					1 => west
					2 => south
					3 => north
					4 => east and south
					5 => west and south
					6 => east and north
					_ => west and north
				}
				if allowed {
					to = neighbour(i, $k, width)
					cost_there = (costs.get(to) ?? 255).to_u32()
					if cost_there != 255 {
						length = if ($k < 4) 5.U32 else 7
						there = $dist.get(base + to) ?? unreached
						if $code == 0 and there < own and there + length * cost_here == own {
							$code = $k.to_u8_wrap() + 1
						}
						far = own + length * cost_there
						if far < there {
							if there != unreached {
								# Take the cell out of its bucket.
								before = $prev.get(to) ?? none
								behind = $next.get(to) ?? none
								if before == none {
									$heads = $heads.set(there.to_u64() % buckets, behind) ?? []
								} else {
									$next = $next.set(before.to_u64(), behind) ?? []
								}
								if behind != none {
									$prev = $prev.set(behind.to_u64(), before) ?? []
								}
							} else {
								$queued = $queued + 1
							}
							place = far.to_u64() % buckets
							head = $heads.get(place) ?? none
							$next = $next.set(to, head) ?? []
							$prev = $prev.set(to, none) ?? []
							if head != none {
								$prev = $prev.set(head.to_u64(), to.to_u32_wrap()) ?? []
							}
							$heads = $heads.set(place, to.to_u32_wrap()) ?? []
							$dist = $dist.set(base + to, far) ?? []
						}
					}
				}
				$k = $k + 1
			}
			$dirs = $dirs.set(base + i, $code) ?? []
		}
	}
	done = $queued == 0
	slot_done =
		if done {
			slot = slots.get(current) ?? crash "Flows: no slot"
			slots.set(current, { ..slot, state: complete, old: Bool.False }) ?? []
		} else {
			slots
		}
	{
		flows: {
			width,
			height,
			dist: $dist,
			dirs: $dirs,
			heads: $heads,
			next: $next,
			prev: $prev,
			slots: slot_done,
			current: if (done) slot_done.len() else current,
			at: $at,
			queued: $queued,
			round,
			made,
			serial,
			seen,
			popped: if (done) 0 else popped + $cells,
		},
		cells: $cells,
	}
}

# ------------------------------------------------------------ tests

# A grid from text rows: `#` a wall, a digit a cost, else 1. Cells of 1 m, corner at (0, 0).
maze : List(Str) -> Grid
maze = |rows| {
	bytes = rows.map(|r| r.to_utf8())
	width = (bytes.get(0) ?? []).len().to_u32_wrap()
	Grid.square({ width, height: rows.len().to_u32_wrap(), cell: 1, x: 0, z: 0 }).costs(
		|x, z| {
			ch = (bytes.get(z.to_u64()) ?? []).get(x.to_u64()) ?? '.'
			if ch == '#' {
				255
			} else if ch >= '1' and ch <= '9' {
				(ch - '0').to_u32()
			} else {
				1
			}
		},
	)
}

# A grid without order: about 1 cell in 7 a wall, costs 1 to `high`.
scattered : U32, U32, U32, U32 -> Grid
scattered = |width, height, high, seed|
	Grid.square({ width, height, cell: 1, x: 0, z: 0 }).costs(
		|x, z| {
			a = x.times_wrap(1664525).plus_wrap(z.times_wrap(22695477)).plus_wrap(seed.times_wrap(1013904223))
			b = a.bitwise_xor(a.shr_zf_wrap(13)).times_wrap(1274126177)
			h = b.bitwise_xor(b.shr_zf_wrap(16))
			if h % 7 == 0 255 else (h.shr_zf_wrap(8) % high) + 1
		},
	)

middle : Grid, U32, U32 -> Grid.Point
middle = |nav, x, z| nav.center(z.to_u64() * nav.size().width.to_u64() + x.to_u64())

cell_count : Grid -> U64
cell_count = |nav| nav.cell_costs().len()

settle : Flows, Grid, U64 -> Flows
settle = |flows, nav, limit| {
	var $f = flows
	var $calls = 0.U64
	while !$f.idle() and $calls < 1000000 {
		$f = $f.work(nav, limit)
		$calls = $calls + 1
	}
	$f
}

distances : Flows, Grid, Flows.Route -> List(U32)
distances = |flows, nav, route| {
	var $out = []
	var $i = 0.U64
	while $i < cell_count(nav) {
		$out = $out.append(flows.distance(nav, route, nav.center($i)) ?? unreached)
		$i = $i + 1
	}
	$out
}

ways : Flows, Grid, Flows.Route -> List(Flows.Way)
ways = |flows, nav, route| {
	var $out = []
	var $i = 0.U64
	while $i < cell_count(nav) {
		$out = $out.append(flows.way(nav, route, nav.center($i)))
		$i = $i + 1
	}
	$out
}

# Independent of the queue of `expand`: an ordinary Dijkstra from the cells of `goals`, over a
# list of the open cells.
oracle : Grid, List(U64) -> List(U32)
oracle = |nav, goals| {
	costs = nav.cell_costs()
	w = nav.size().width.to_u64()
	h = nav.size().height.to_u64()
	free_at = |x, z| x < w and z < h and (costs.get(z * w + x) ?? 255) != 255
	var $dist = List.repeat(unreached, w * h)
	var $open = []
	for g in goals {
		$dist = poke($dist, g, 0)
		$open = $open.append(g)
	}
	while !$open.is_empty() {
		var $best = 0.U64
		var $j = 1.U64
		while $j < $open.len() {
			if ($dist.get($open.get($j) ?? 0) ?? 0) < ($dist.get($open.get($best) ?? 0) ?? 0) {
				$best = $j
			}
			$j = $j + 1
		}
		u = $open.get($best) ?? 0
		$open = $open.drop_at($best)
		ux = u % w
		uz = u // w
		for (dx, dz, length) in [(2, 1, 5), (0, 1, 5), (1, 2, 5), (1, 0, 5), (2, 2, 7), (0, 2, 7), (2, 0, 7), (0, 0, 7)] {
			# `dx` and `dz` are offsets plus 1.
			vx = ux + dx
			vz = uz + dz
			if vx >= 1 and vz >= 1 {
				x = vx - 1
				z = vz - 1
				if free_at(x, z) and free_at(x, uz) and free_at(ux, z) {
					v = z * w + x
					through = ($dist.get(u) ?? 0) + length * (costs.get(v) ?? 1).to_u32()
					if through < ($dist.get(v) ?? 0) {
						$dist = poke($dist, v, through)
						$open = $open.append(v)
					}
				}
			}
		}
	}
	$dist
}

poke : List(a), U64, a -> List(a)
poke = |list, i, v| if (i < list.len()) list.set(i, v) ?? [] else list

# The cells with distance 0: the goal cells of a field.
zeros : List(U32) -> List(U64)
zeros = |dist| {
	var $out = []
	var $i = 0.U64
	while $i < dist.len() {
		if (dist.get($i) ?? 1) == 0 {
			$out = $out.append($i)
		}
		$i = $i + 1
	}
	$out
}

# Every `Go` leads to a cell that is nearer by exactly the cost of the step, `Near` is at the
# goals and only there, and a cell without a distance has no step.
downhill : Grid, List(U32), List(Flows.Way) -> Bool
downhill = |nav, dist, w| {
	costs = nav.cell_costs()
	width = nav.size().width.to_u64()
	var $ok = Bool.True
	var $i = 0.U64
	while $i < dist.len() {
		own = dist.get($i) ?? unreached
		if (costs.get($i) ?? 255) != 255 {
			match w.get($i) ?? Gone {
				Go(dir) => {
					sign = |v| if (v > 0) 1.U64 else if (v < 0) 0xFFFF_FFFF_FFFF_FFFF else 0
					to = $i.plus_wrap(sign(dir.x)).plus_wrap(sign(dir.z).times_wrap(width))
					length = if (dir.x != 0 and dir.z != 0) 7 else 5
					$ok = $ok and own != unreached and (dist.get(to) ?? unreached) + length * (costs.get($i) ?? 0).to_u32() == own
				}
				Near => {
					$ok = $ok and own == 0
				}
				Blocked => {
					$ok = $ok and own == unreached
				}
				_ => {
					$ok = Bool.False
				}
			}
		}
		$i = $i + 1
	}
	$ok
}

# A field of one goal, complete.
field : Grid, U32, U32, F32 -> { flows : Flows, route : Flows.Route }
field = |nav, x, z, reach| {
	(wanted, route) = Flows.new(nav, { slots: 2 }).want(nav, { goal: middle(nav, x, z), reach })
	{ flows: settle(wanted, nav, 1000000), route }
}

# The distances of Dijkstra on grids without order, of blocks and of discs.
expect {
	[(31, 23, 1, 1), (24, 33, 9, 2), (17, 17, 254, 3), (40, 9, 3, 4), (1, 30, 2, 5), (30, 1, 2, 6)].all(
		|(w, h, high, seed)| {
			nav = scattered(w, h, high, seed)
			[0, 3].all(
				|reach| {
					f = field(nav, w / 2, h / 2, reach)
					d = distances(f.flows, nav, f.route)
					d == oracle(nav, zeros(d)) and downhill(nav, d, ways(f.flows, nav, f.route))
				},
			)
		},
	)
}

# A unit of a turn game at the middle of the cell (1, 1) of open land of cost 1: with 12 points
# it enters two cells straight or one diagonal and one straight, and the path to a cell goes
# from the unit to it.
expect {
	grid = Grid.square({ width: 4, height: 3, cell: 2, x: 0, z: 0 })
	unit = { x: 3, z: 3 }
	(wanted, route) = Flows.new(grid, { slots: 1 }).want_cell(grid, grid.cell_at(unit))
	flows = settle(wanted, grid, 1000)
	near = flows.reached(grid, route, 12)
	at = |x, z| grid.cell_at(middle(grid, x, z))
	near.map(|c| c.cost) == [7, 5, 7, 12, 5, 0, 5, 10, 7, 5, 7, 12]
		and near.map(|c| c.cell).first() == Ok(at(0, 0))
			and flows.reached(grid, route, 4) == [{ cell: at(1, 1), cost: 0 }]
				and flows.path(grid, route, at(3, 1)) == Ok([at(1, 1), at(2, 1), at(3, 1)])
					and flows.path(grid, route, at(1, 1)) == Ok([at(1, 1)])
						and wanted.reached(grid, route, 100) == [] and wanted.path(grid, route, at(1, 1)) == Err(Unreached)
							and wanted.work(grid, 3).reached(grid, route, 100) == []
}

# No path to a cell behind a wall, and none for a route whose slot has another goal now.
expect {
	grid = Grid.square({ width: 3, height: 1, cell: 1, x: 0, z: 0 }).stamp({ x: 1, z: 0, width: 1, height: 1 }, Wall)
	(wanted, route) = Flows.new(grid, { slots: 1 }).want_cell(grid, grid.cell_at(middle(grid, 0, 0)))
	flows = settle(wanted, grid, 1000)
	(other, _) = flows.work(grid, 1).work(grid, 1).want_cell(grid, grid.cell_at(middle(grid, 2, 0)))
	flows.path(grid, route, grid.cell_at(middle(grid, 2, 0))) == Err(Unreached) and flows.reached(grid, route, 100).len() == 1
		and other.path(grid, route, grid.cell_at(middle(grid, 0, 0))) == Err(Gone) and settle(other, grid, 1000).reached(grid, route, 100) == []
}

# A board of a tactics game, one metre a cell: walls, a swamp that costs double, and a unit
# with 4 points of movement that steps over sides only. README "Games in turns" shows it.
board : List(Str)
board = ["........", "..#~~...", "..#~~...", "..#.....", "........"]

expect {
	mark = |x, z| (board.get(z.to_u64()) ?? "").to_utf8().get(x.to_u64()) ?? '#'
	grid = Grid.square({ width: 8, height: 5, cell: 1, x: 0, z: 0 })
		.four_ways()
		.costs(|x, z| if (mark(x, z) == '#') Grid.wall else if (mark(x, z) == '~') 2 else 1)
	at = |x, z| grid.cell_at(middle(grid, x, z))
	(wanted, route) = Flows.new(grid, { slots: 1 }).want_cell(grid, at(1, 2))
	done = wanted.work(grid, 8 * 5)
	near = done.reached(grid, route, 5 * 4).map(|c| c.cell)
	near.len() == 14 and near.contains(at(3, 0)) and near.contains(at(3, 4)) and !near.contains(at(3, 2))
		and done.path(grid, route, at(3, 2)) == Ok([at(1, 2), at(1, 3), at(1, 4), at(2, 4), at(3, 4), at(3, 3), at(3, 2)])
			and done.distance(grid, route, grid.middle(at(3, 2))) == Ok(5 * 7) and done.distance(grid, route, grid.middle(at(0, 1))) == Ok(5 * 2)
				and done.path(grid, route, at(2, 2)) == Err(Unreached)
}

# The same field, whatever the limit of cells, and also with two fields in work.
expect {
	nav = scattered(37, 29, 5, 11)
	(one, a) = Flows.new(nav, { slots: 4 }).want(nav, { goal: middle(nav, 3, 3), reach: 0 })
	(two, b) = one.want(nav, { goal: middle(nav, 33, 25), reach: 0 })
	whole = settle(two, nav, 1000000)
	[1, 7, 64, 1000].all(
		|limit| {
			parts = settle(two, nav, limit)
			distances(parts, nav, a) == distances(whole, nav, a) and ways(parts, nav, a) == ways(whole, nav, a)
				and distances(parts, nav, b) == distances(whole, nav, b) and ways(parts, nav, b) == ways(whole, nav, b)
		},
	)
}

# The order of the steps is that of `crowd.Field`: a tie goes to the first neighbour, east before
# west; a diagonal costs 7; the cost is that of the cell that the step leaves.
expect {
	nav = maze(["g3.#"])
	f = field(nav, 0, 0, 1)
	g = field(maze(["...", "...", "..."]), 0, 0, 1)
	distances(f.flows, nav, f.route) == [0, 0, 5, unreached] and distances(g.flows, maze(["...", "...", "..."]), g.route) == [0, 0, 5, 0, 5, 7, 5, 7, 12]
}

# No unit cuts the corner of a wall.
expect {
	nav = maze(["....", "#...", "...."])
	f = field(nav, 0, 0, 1)
	distances(f.flows, nav, f.route).get(8) == Ok(15) and f.flows.way(nav, f.route, middle(nav, 0, 2)) == Go({ x: 1, z: 0 })
}

# The block of a goal: the cells of it that are joined to the goal inside the block.
expect {
	nav = maze(["..#....", "..#....", "..#....", "..#....", ".......", "......."])
	f = field(nav, 0, 0, 0)
	zeros(distances(f.flows, nav, f.route)) == [0, 1, 7, 8, 14, 15, 21, 22]
}

# Goals in one block share a route; goals on two sides of a wall in a block do not.
expect {
	nav = maze(["..#....", "..#....", "..#....", "..#....", ".......", "......."])
	(f1, a) = Flows.new(nav, { slots: 4 }).want(nav, { goal: middle(nav, 0, 0), reach: 0 })
	(f2, b) = f1.want(nav, { goal: middle(nav, 1, 3), reach: 0 })
	(f3, c) = f2.want(nav, { goal: middle(nav, 3, 0), reach: 0 })
	(f4, d) = f3.want(nav, { goal: middle(nav, 1, 3), reach: 2 })
	(_, e) = f4.want(nav, { goal: middle(nav, 0, 3), reach: 2 })
	a == b and a != c and d != a and e != d
}

# A wall goal: with a reach the open cells around it, without one the open cells of its block.
expect {
	nav = maze([".....", ".###.", ".###.", ".###.", "....."])
	near = field(nav, 2, 2, 2)
	blocked = field(nav, 2, 2, 0)
	far = field(maze(["#####", "#####", "#####", "#####", "....."]), 1, 1, 0)
	zeros(distances(near.flows, nav, near.route)) == [2, 10, 14, 22]
		and zeros(distances(blocked.flows, nav, blocked.route)) == [0, 1, 2, 3, 5, 10, 15]
		and far.flows.way(maze(["#####", "#####", "#####", "#####", "....."]), far.route, { x: 0.5, z: 4.5 }) == Blocked
}

# Another island is `Blocked` before any work, the own island waits for the field.
expect {
	nav = maze(["..#..", "..#..", "..#.."])
	(flows, route) = Flows.new(nav, { slots: 1 }).want(nav, { goal: middle(nav, 0, 0), reach: 0 })
	flows.way(nav, route, middle(nav, 4, 2)) == Blocked and flows.way(nav, route, middle(nav, 1, 2)) == Wait
		and !nav.reaches(middle(nav, 0, 0), middle(nav, 4, 0)) and nav.reaches(middle(nav, 0, 0), middle(nav, 1, 2))
		and !nav.reaches(middle(nav, 2, 0), middle(nav, 2, 1))
}

# The field reaches the cells near the goal first.
expect {
	nav = maze(["................"])
	(flows, route) = Flows.new(nav, { slots: 1 }).want(nav, { goal: middle(nav, 0, 0), reach: 0 })
	part = flows.work(nav, 8)
	part.way(nav, route, middle(nav, 6, 0)) == Go({ x: -1, z: 0 }) and part.way(nav, route, middle(nav, 12, 0)) == Wait and part.way(nav, route, middle(nav, 1, 0)) == Near and !part.idle()
}

# A wall built across the way: the old steps stay until the new field is there, no step leads
# into the wall, and the new field is that of the new grid.
expect {
	nav = maze(["................", "................", "................"])
	f = field(nav, 0, 0, 0)
	built = nav.stamp({ x: 8, z: 0, width: 1, height: 2 }, Wall)
	(flows, route) = f.flows.want(built, { goal: middle(built, 0, 0), reach: 0 })
	before = [flows.way(built, route, middle(built, 14, 0)), flows.way(built, route, middle(built, 9, 0)), flows.way(built, route, middle(built, 8, 1))]
	after = settle(flows, built, 5)
	d = distances(after, built, route)
	part = flows.work(built, 4)
	route == f.route
		and part.way(built, route, middle(built, 14, 0)) == Go({ x: -1, z: 0 }) and built.reaches(middle(built, 14, 0), middle(built, 0, 0))
		and before == [Go({ x: -1, z: 0 }), Wait, Go({ x: 1, z: 0 })]
		and d == oracle(built, zeros(d)) and downhill(built, d, ways(after, built, route))
}

# A stamp that a field has not read leaves it alone.
expect {
	nav = maze(["......#.....", "......#....."])
	f = field(nav, 0, 0, 0)
	built = nav.stamp({ x: 9, z: 0, width: 2, height: 1 }, Wall)
	(flows, _) = f.flows.want(built, { goal: middle(built, 0, 0), reach: 0 })
	flows.idle() and f.flows.work(built, 0).idle()
}

# The wall taken away again, and a changed cost.
expect {
	nav = maze(["....#...", "....#...", "........"])
	f = field(nav, 0, 0, 0)
	open_wall = nav.stamp({ x: 4, z: 0, width: 1, height: 2 }, Cost(3))
	g = settle(f.flows.work(open_wall, 3), open_wall, 3)
	d = distances(g, open_wall, f.route)
	d == oracle(open_wall, zeros(d)) and open_wall.cost(middle(open_wall, 4, 0)) == 3 and open_wall.stamp({ x: 0, z: 0, width: 99, height: 99 }, Land).cost(middle(nav, 4, 0)) == 255
}

# Many changes, more than the grid keeps, restart every field.
expect {
	nav = scattered(20, 20, 3, 8)
	f = field(nav, 10, 10, 0)
	var $nav = nav
	var $i = 0.U32
	while $i < 70 {
		$nav = $nav.stamp({ x: $i % 20, z: $i / 20, width: 1, height: 1 }, Cost(7))
		$i = $i + 1
	}
	g = settle(f.flows.work($nav, 1), $nav, 50)
	d = distances(g, $nav, f.route)
	d == oracle($nav, zeros(d))
}

# Until it is computed again, a field that a stamp restarted has the goal cells of the new grid:
# a wall cuts two columns off the block of the goal.
expect {
	nav = maze(List.repeat("........", 6))
	f = field(nav, 0, 0, 0)
	cut = nav.stamp({ x: 2, z: 0, width: 1, height: 4 }, Wall)
	waits = f.flows.work(cut, 0)
	near = |x| middle(cut, x, 0)
	waits.way(cut, f.route, near(0)) == Near and waits.way(cut, f.route, near(3)) == Wait
		and waits.distance(cut, f.route, near(0)) == Ok(0) and waits.distance(cut, f.route, near(3)) == Err(Unreached)
}

# Fields of one cell each are complete after one cell, but one call starts no more than its
# limit pays the clearing of: 64 of 32 x 32.
expect {
	nav = maze(List.repeat("#.##.##.##.##.##.##.##.##.##.##.", 32)).stamp({ x: 0, z: 1, width: 32, height: 31 }, Wall)
	(one, a) = Flows.new(nav, { slots: 3 }).want(nav, { goal: middle(nav, 1, 0), reach: 0 })
	(two, b) = one.want(nav, { goal: middle(nav, 4, 0), reach: 0 })
	(three, c) = two.want(nav, { goal: middle(nav, 7, 0), reach: 0 })
	at = |f, route, x| f.distance(nav, route, middle(nav, x, 0))
	few = three.work(nav, 65)
	all = three.work(nav, 129)
	at(few, a, 1) == Ok(0) and at(few, b, 4) == Ok(0) and at(few, c, 7) == Err(Unreached) and at(all, c, 7) == Ok(0)
}

# `lead` walks straight along an open line, without a field, and round a corner with one.
expect {
	nav = maze(["....#...", "....#...", "........"])
	empty = Flows.new(nav, { slots: 1 })
	at = middle(nav, 3, 0)
	(same, straight) = empty.lead(nav, at, { goal: middle(nav, 0, 2), reach: 0 })
	(asked, first) = empty.lead(nav, at, { goal: middle(nav, 5, 0), reach: 0 })
	(_, then) = asked.work(nav, 100).lead(nav, at, { goal: middle(nav, 5, 0), reach: 0 })
	straight == Near and same.idle() and first == Wait and !asked.idle() and then == Go({ x: 0, z: 1 })
}

# With no free slot it says to wait.
expect {
	nav = maze(["....#...", "....#...", "........"])
	(taken, _) = Flows.new(nav, { slots: 1 }).want(nav, { goal: middle(nav, 1, 2), reach: 0 })
	(_, way) = taken.lead(nav, middle(nav, 3, 0), { goal: middle(nav, 5, 0), reach: 0 })
	way == Wait
}

# A stamp during the work of a field: the field starts again and is that of the new grid.
expect {
	nav = scattered(30, 30, 2, 21)
	(flows, route) = Flows.new(nav, { slots: 1 }).want(nav, { goal: middle(nav, 2, 2), reach: 0 })
	part = flows.work(nav, 200)
	built = nav.stamp({ x: 10, z: 0, width: 1, height: 25 }, Wall)
	g = settle(part, built, 13)
	d = distances(g, built, route)
	d == oracle(built, zeros(d)) and downhill(built, d, ways(g, built, route))
}

# A unit inside of a wall walks out to the side with the shorter path.
expect {
	nav = maze(["...", ".#.", "..."])
	f = field(nav, 0, 1, 1)
	f.flows.way(nav, f.route, middle(nav, 1, 1)) == Go({ x: -1, z: 0 })
}

# The oldest route loses its slot, not one that was asked for in this step or the step before,
# and its holder learns it.
expect {
	nav = maze(["................"])
	goal = |x| { goal: middle(nav, x, 0), reach: 0 }
	(f1, a) = Flows.new(nav, { slots: 2 }).want(nav, goal(0))
	(f2, b) = f1.work(nav, 100).want(nav, goal(4))
	(f3, b2) = f2.work(nav, 100).want(nav, goal(4))
	(f4, c) = f3.want(nav, goal(8))
	(f5, d) = f4.want(nav, goal(12))
	(f6, e) = f5.work(nav, 100).work(nav, 100).want(nav, goal(12))
	b == b2 and c.slot == a.slot and f4.way(nav, a, middle(nav, 3, 0)) == Gone
		and d == Flows.no_route and f5.way(nav, d, middle(nav, 3, 0)) == Gone
		and e.slot == b.slot and f6.way(nav, b, middle(nav, 3, 0)) == Gone
}

# A field that is taken while it is in work leaves no cells in the queue.
expect {
	nav = scattered(20, 20, 3, 4)
	(f1, _) = Flows.new(nav, { slots: 1 }).want(nav, { goal: middle(nav, 1, 1), reach: 0 })
	part = f1.work(nav, 30).work(nav, 30).work(nav, 0)
	(f2, b) = part.want(nav, { goal: middle(nav, 18, 18), reach: 0 })
	d = distances(settle(f2, nav, 17), nav, b)
	d == oracle(nav, zeros(d))
}

# A tie between two ways goes to the earlier step: east before west.
expect {
	nav = maze(["...", "...", "...", "...", ".#.", ".#.", "..."])
	f = field(nav, 1, 0, 0)
	f.flows.way(nav, f.route, middle(nav, 1, 6)) == Go({ x: 1, z: 0 })
}

# A new goal in a used slot has none of the old steps.
expect {
	nav = maze(["................"])
	(f1, _) = Flows.new(nav, { slots: 1 }).want(nav, { goal: middle(nav, 15, 0), reach: 0 })
	(f2, b) = settle(f1, nav, 100).work(nav, 0).want(nav, { goal: middle(nav, 0, 0), reach: 0 })
	f2.work(nav, 6).way(nav, b, middle(nav, 8, 0)) == Wait
}

# A route that is asked for again is not the one that goes.
expect {
	nav = maze(["................"])
	goal = |x| { goal: middle(nav, x, 0), reach: 0 }
	(f1, a) = Flows.new(nav, { slots: 2 }).want(nav, goal(0))
	(f2, b) = f1.want(nav, goal(4))
	(f3, _) = f2.work(nav, 100).want(nav, goal(0))
	(_, c) = f3.work(nav, 100).work(nav, 100).want(nav, goal(8))
	c.slot == b.slot and c.slot != a.slot
}

# A wall opened beside the reached cells: the field goes on behind it.
expect {
	nav = maze(["........#..."])
	f = field(nav, 0, 0, 0)
	built = nav.stamp({ x: 8, z: 0, width: 1, height: 1 }, Cost(1))
	g = settle(f.flows.work(built, 0), built, 100)
	g.distance(built, f.route, middle(built, 11, 0)) == Ok(40)
}

# A goal whose cells were all walls starts when one of them is opened.
expect {
	nav = maze(["#####", "#####", "#####", "#####", "....."])
	f = field(nav, 1, 1, 0)
	built = nav.stamp({ x: 1, z: 1, width: 1, height: 1 }, Cost(1))
	g = settle(f.flows.work(built, 0), built, 100)
	g.distance(built, f.route, middle(built, 1, 1)) == Ok(0)
}

# More changes than the grid keeps: the first one is not lost.
expect {
	nav = maze(["........#....", "........#....", "........#...."])
	f = field(nav, 0, 0, 0)
	var $nav = nav.stamp({ x: 6, z: 0, width: 1, height: 1 }, Cost(9))
	var $i = 0.U32
	while $i < 64 {
		$nav = $nav.stamp({ x: 11, z: 1, width: 1, height: 1 }, Cost(2 + $i % 2))
		$i = $i + 1
	}
	g = settle(f.flows.work($nav, 0), $nav, 100)
	d = distances(g, $nav, f.route)
	d == oracle($nav, zeros(d)) and $nav.change(1) == Err(All) and $nav.change($nav.version()) == Ok({ x: 11, z: 1, width: 1, height: 1 })
}

# A wall that splits the grid makes two islands, and taking it away makes one again.
expect {
	nav = maze(["....", "....", "...."])
	f = field(nav, 0, 0, 0)
	split = nav.stamp({ x: 2, z: 0, width: 1, height: 3 }, Wall)
	a = middle(nav, 0, 0)
	b = middle(nav, 3, 2)
	(flows, _) = f.flows.want(split, { goal: a, reach: 0 })
	nav.reaches(a, b) and !split.reaches(a, b) and flows.way(split, f.route, b) == Blocked and split.stamp({ x: 2, z: 1, width: 1, height: 1 }, Land).reaches(a, b)
}

# A step of the game of the next test: a building comes and goes, goals change, a share of work.
game_step : { nav : Grid, flows : Flows, routes : List(Flows.Route) }, U64, U64 -> { nav : Grid, flows : Flows, routes : List(Flows.Route) }
game_step = |{ nav, flows, routes: _ }, step, limit| {
	built = match step {
		3 => nav.stamp({ x: 8, z: 0, width: 1, height: 14 }, Wall)
		6 => nav.stamp({ x: 4, z: 8, width: 8, height: 1 }, Cost(9))
		7 => nav.stamp({ x: 0, z: 0, width: 4, height: 4 }, Wall)
		9 => nav.stamp({ x: 0, z: 0, width: 24, height: 24 }, Land)
		_ => nav
	}
	var $flows = flows
	var $routes = []
	for x in [1, 20, if (step < 5) 12 else 22] {
		(next, route) = $flows.want(built, { goal: middle(built, x, 1), reach: if (x == 20) 2 else 0 })
		$flows = next
		$routes = $routes.append(route)
	}
	{ nav: built, flows: $flows.work(built, limit), routes: $routes }
}

# A loaded `Flows` answers as the one that went on, from a save in any step, also with a field
# that a stamp restarted and one in the middle of its work.
expect {
	grid = scattered(24, 24, 3, 17)
	[90, 310, 2000].all(
		|limit| {
			var $game = { nav: grid, flows: Flows.new(grid, { slots: 3 }), routes: [] }
			var $loaded = $game
			var $step = 0.U64
			var $equal = Bool.True
			while $step < 14 {
				$game = game_step($game, $step, limit)
				$loaded = game_step($loaded, $step, limit)
				loaded = $loaded
				game = $game
				$equal = $equal and loaded.routes == game.routes and game.routes.all(
					|route| ways(loaded.flows, loaded.nav, route) == ways(game.flows, game.nav, route)
						and distances(loaded.flows, loaded.nav, route) == distances(game.flows, game.nav, route),
				)
				# Save and load at every step.
				data = $loaded.flows.saved($loaded.nav)
				$loaded = { ..$loaded, flows: Flows.restored($loaded.nav, data) ?? crash "restored" }
				$step = $step + 1
			}
			$equal
		},
	)
}

# The saves of the game above have fields in every state.
expect {
	grid = scattered(24, 24, 3, 17)
	var $game = { nav: grid, flows: Flows.new(grid, { slots: 3 }), routes: [] }
	var $seen = []
	var $step = 0.U64
	while $step < 14 {
		$game = game_step($game, $step, 310)
		data = $game.flows.saved($game.nav)
		for s in data.slots {
			$seen = $seen.append({ state: s.state, old: !s.dirs.is_empty() })
		}
		$step = $step + 1
	}
	seen = $seen
	[{ state: again, old: Bool.True }, { state: working, old: Bool.True }, { state: working, old: Bool.False }, { state: complete, old: Bool.False }].all(|want| seen.contains(want))
}

# No load of data that does not fit.
expect {
	nav = maze(["....", "...."])
	f = field(nav, 0, 0, 0)
	data = f.flows.saved(nav)
	Flows.restored(maze(["."]), data).is_err()
		and Flows.restored(nav, { ..data, current: 0 }).is_err()
		and Flows.restored(nav, { ..data, slots: [] }).is_err()
}

# A save with stamps that `work` has not read, as after a hook that runs after the step: the loaded
# `Flows` answers in every later step as the one that went on.
expect {
	grid = scattered(24, 24, 3, 17)
	[90, 310, 2000].all(
		|limit| {
			var $game = { nav: grid, flows: Flows.new(grid, { slots: 3 }), routes: [] }
			var $loaded = $game
			var $step = 0.U64
			var $equal = Bool.True
			while $step < 14 {
				$game = hooked(game_step($game, $step, limit), $step)
				$loaded = hooked(game_step($loaded, $step, limit), $step)
				loaded = $loaded
				game = $game
				$equal = $equal and loaded.routes == game.routes and game.routes.all(
					|route| ways(loaded.flows, loaded.nav, route) == ways(game.flows, game.nav, route)
						and distances(loaded.flows, loaded.nav, route) == distances(game.flows, game.nav, route),
				) or $step == 4 or $step == 8
				data = $loaded.flows.saved($loaded.nav)
				$loaded = { ..$loaded, flows: Flows.restored($loaded.nav, data) ?? crash "restored" }
				$step = $step + 1
			}
			$equal
		},
	)
}

# A stamp after the `work` of a step.
hooked : { nav : Grid, flows : Flows, routes : List(Flows.Route) }, U64 -> { nav : Grid, flows : Flows, routes : List(Flows.Route) }
hooked = |game, step| {
	nav = match step {
		4 => game.nav.stamp({ x: 14, z: 6, width: 1, height: 12 }, Wall)
		8 => game.nav.stamp({ x: 14, z: 6, width: 1, height: 12 }, Land)
		_ => game.nav
	}
	{ ..game, nav }
}

# The straight line.
expect {
	nav = maze([".....", "..#..", ".....", "#...."])
	open_line = |ax, az, bx, bz| nav.open({ x: ax, z: az }, { x: bx, z: bz })
	open_line(0.5, 0.5, 4.5, 0.5) and !open_line(0.5, 1.5, 4.5, 1.5) and !open_line(2.5, 0.5, 2.5, 2.5)
		and open_line(0.5, 0.5, 1.5, 2.5) and !open_line(1.5, 0.5, 3.5, 2.5) and !open_line(1.5, 1.5, 2.5, 0.5)
		and !open_line(0.5, 2.5, 0.5, 3.5) and !open_line(0.5, 0.5, 5.5, 0.5) and !open_line(-0.5, 0.5, 0.5, 0.5)
		and open_line(4.5, 3.5, 0.5, 2.5) and open_line(1.5, 1.5, 1.5, 1.5) and !open_line(0.5, 0.5, 3e10, 0.5)
}

# Cells of 2 m with another origin: the points, the reach in metres and the edge.
expect {
	nav = Grid.square({ width: 8, height: 8, cell: 2, x: -8, z: -8 })
	(flows, route) = Flows.new(nav, { slots: 1 }).want(nav, { goal: { x: -7, z: -7 }, reach: 4 })
	d = distances(settle(flows, nav, 100), nav, route)
	nav.index({ x: -100, z: 100 }) == 56 and nav.center(9) == { x: -5, z: -5 } and zeros(d) == [0, 1, 2, 8, 9, 16]
}
