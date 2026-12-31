import Exact
import Field
import Ground
import Mesh
import Net
import Tris

## Fields of ways over a `Ground`: one for each goal and class of unit in use, computed a share in each
## step, and mended when the ground changes.
Ways :: {
	slots : List(Slot),
	# How often `work` was called.
	clock : U64,
	serial : U32,
}.{

	## A field in use. It is plain data: keep it in an entity.
	Route : { slot : U32, serial : U32 }

	## A route to nothing: `follow` says `Gone`.
	no_route : Ways.Route
	no_route = { slot: 0xFFFF_FFFF, serial: 0 }

	## What a unit does:
	##
	## | Answer | Meaning |
	## | --- | --- |
	## | `Go(dir)` | walk along the unit vector |
	## | `Near` | the goal is in a straight line ahead, or the wall in which it lies is reached: walk straight to the own point |
	## | `Wait` | the field is not complete yet |
	## | `Blocked` | no way leads from here to the goal |
	## | `Gone` | the route has no field (any more): call `want` again |
	Way : [Go({ x : F32, z : F32 }), Near, Wait, Blocked, Gone]

	## A `Ways` for a save: the goals in use. It is plain data.
	Saved : { goals : List({ slot : U32, goal : Ground.Point, class : U32, used : U64, serial : U32 }), slots : U32, clock : U64, serial : U32 }

	## Room for `slots` fields. A field takes about 60 bytes for each corner of the mesh.
	new : { slots : U32 } -> Ways
	new = |{ slots }| { slots: List.repeat(empty, slots.to_u64()), clock: 1, serial: 0 }

	## The route to `goal` for a class of units, and the mark that it is in use. Call it in each step in
	## which a unit follows the route: the same goal gives the same route.
	##
	## Goals share a field when they are at most `reach` apart with an open line between them. The goal
	## can lie in a wall, such as a building that is the target: the field then leads to its outline.
	##
	## A new goal takes a free slot, or the one whose route was asked for longest ago. When every slot
	## was asked for since the call of `work` before the last one, the route has no field: `way`
	## says `Gone` until a slot is free.
	want : Ways, Ground, { goal : Ground.Point, reach : F32, class : U32 } -> (Ways, Ways.Route)
	want = |{ slots, clock, serial }, ground, { goal, reach, class }| {
		var $found = slots.len()
		var $oldest = 0.U64
		var $i = 0.U64
		while $i < slots.len() {
			match slots.get($i) {
				Ok(s) => {
					if s.class == class and s.used > 0 and (s.goal == goal or (away(s.goal, goal) <= reach and ground.open(s.spot, s.goal, goal, class))) {
						$found = $i
						$i = slots.len()
					} else if s.used < (slots.get($oldest).map_ok(|o| o.used) ?? 0) {
						$oldest = $i
					}
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		if $found < slots.len() {
			(slot, rest) = taken(slots, $found)
			({ slots: rest.set($found, { ..slot, used: clock }) ?? [], clock, serial }, { slot: $found.to_u32_wrap(), serial: slot.serial })
		} else {
			(slot, rest) = taken(slots, $oldest)
			if slots_full(slot, clock) {
				({ slots: rest.set($oldest, slot) ?? [], clock, serial }, Ways.no_route)
			} else {
				fresh = { goal, class, spot: ground.spot(Ground.nowhere, goal), wall: no_wall, seeds: [], field: slot.field, used: clock, serial: serial + 1, seen: 0, left: 0, shown: field_of(serial + 1), state: Asked }
				({ slots: rest.set($oldest, fresh) ?? [], clock, serial: serial + 1 }, { slot: $oldest.to_u32_wrap(), serial: serial + 1 })
			}
		}
	}

	## The way of one unit to its own goal. `Near` when the line to the goal is open: walk straight, and no
	## field is asked for. Else `want` and `way` in one.
	lead : Ways, Ground, Ground.Spot, Ground.Point, { goal : Ground.Point, reach : F32, class : U32 } -> (Ways, Ways.Way)
	lead = |ways, ground, spot, at, { goal, reach, class }| if ground.open(spot, at, goal, class) {
		(ways, Near)
	} else {
		(ways2, route) = ways.want(ground, { goal, reach, class })
		if (route == Ways.no_route) (ways2, Wait) else (ways2, ways2.way(ground, route, spot, at))
	}

	## A limit for `work` in a step that fits most games.
	step_limit : U64
	step_limit = 2000

	## At most `limit` corners of the fields that are not complete. The fields that a change of the ground
	## made wrong in a part come first. Units see a field only when it is complete, and the step in which
	## that is does not depend on the machine.
	work : Ways, Ground, U64 -> Ways
	work = |{ slots, clock, serial }, ground, limit| {
		var $slots = slots
		var $i = 0.U64
		# See the changes of the ground.
		while $i < $slots.len() {
			if $slots.get($i).map_ok(|s| s.used > 0 and s.seen != ground.version()) ?? False {
				(slot, rest) = taken($slots, $i)
				$slots = rest.set($i, informed(slot, ground)) ?? []
			}
			$i = $i + 1
		}
		var $limit = limit
		for turn in [Mending, Computing] {
			$i = 0
			while $i < $slots.len() and $limit > 0 {
				if $slots.get($i).map_ok(|s| s.state == turn) ?? False {
					(slot, rest) = taken($slots, $i)
					used = $limit.min(slot.left)
					$slots = rest.set($i, advanced(slot, ground, used)) ?? []
					$limit = $limit - used
				}
				$i = $i + 1
			}
		}
		{ slots: $slots, clock: clock + 1, serial }
	}

	## The direction and the time at each corner of the triangles, for a debug picture. A point between two
	## walls has more than one.
	arrows : Ways, Ground, Ways.Route -> List({ at : Ground.Point, dir : { x : F32, z : F32 }, time : F32 })
	arrows = |{ slots, .. }, ground, route| match slots.get(route.slot.to_u64()) {
		Ok(slot) if slot.serial == route.serial and slot.used > 0 => match ground.net(slot.class) {
			Ok(net) => {
				shown = slot.field.shown()
				net.first()
					.map_with_index(|first, i| { first, i })
					.keep_if(|c| c.first >= 0 and sign_of(shown, c.i.to_i32_wrap()).time < Field.never)
					.map(
						|{ i, .. }| {
							s = sign_of(shown, i.to_i32_wrap())
							at_corner = { x: (net.xz().get(i * 2) ?? 0).to_f32_wrap(), z: (net.xz().get(i * 2 + 1) ?? 0).to_f32_wrap() }
							{ at: at_corner, dir: { x: s.x / long(s), z: s.z / long(s) }, time: s.time }
						},
					)
			}
			Err(_) => []
		}
		_ => []
	}

	## Whether no field has work left on this ground.
	idle : Ways, Ground -> Bool
	idle = |ways, ground| ways.slots.all(|s| s.used == 0 or (s.state == Done and s.seen == ground.version()))

	## The place to which a unit walks, for `follow`, or the direction in the open. Keep one in each unit, begin with `no_aim`, and take
	## `no_aim` again after a load.
	Aim : { at : Ground.Point, dir : { x : F32, z : F32 }, spot : Ground.Spot, field : U64, far : F32, calls : U32 }

	no_aim : Ways.Aim
	no_aim = { at: { x: 0, z: 0 }, dir: { x: 0, z: 0 }, spot: -1, field: 0, far: 0, calls: 0 }

	## What a unit of the class of the route does in this step, and the place that it keeps for the next one. It
	## keeps a place until it is there, comes to another triangle, gets no nearer in 8 calls, or the field
	## changes. In the open it keeps a direction for 8 calls, so a crowd does not run together.
	follow : Ways, Ground, Ways.Route, Ways.Aim, Ground.Spot, Ground.Point -> (Ways.Way, Ways.Aim)
	follow = |{ slots, .. }, ground, route, aim, spot, at| match slots.get(route.slot.to_u64()) {
		Ok(slot) if slot.serial == route.serial and slot.used > 0 => {
			(x, z) = (aim.at.x - at.x, aim.at.z - at.z)
			far = (x * x + z * z).sqrt()
			looks = aim.calls.bitwise_and(7) == 7
			same = aim.spot == spot and aim.field == slot.shown
			if same and aim.far == 0 and !looks {
				(Go(aim.dir), { ..aim, calls: aim.calls + 1 })
			} else if same and aim.far > 0 and far > 0.3 and (!looks or far < aim.far - 0.01) {
				(Go({ x: x / far, z: z / far }), { ..aim, calls: aim.calls.plus_wrap(1), far: if (looks) far else aim.far })
			} else {
				match ground.net(slot.class) {
					Ok(net) => match along(slot, ground, net, spot, at) {
						To(p) => (unit(p), { at: { x: at.x + p.x, z: at.z + p.z }, dir: { x: 0, z: 0 }, spot, field: slot.shown, far: long(p), calls: 0 })
						Along(dir) => (Go(dir), { at, dir, spot, field: slot.shown, far: 0, calls: 0 })
						Near => (Near, Ways.no_aim)
						Wait => (Wait, Ways.no_aim)
						Blocked => (Blocked, Ways.no_aim)
					}
					Err(_) => (Gone, Ways.no_aim)
				}
			}
		}
		_ => (Gone, Ways.no_aim)
	}

	## `follow` for one question, such as an arrow on a map or a check: the answer for a point, with nothing kept.
	## It searches the way through the triangles ahead each time, about 20 times the cost of `follow`.
	way : Ways, Ground, Ways.Route, Ground.Spot, Ground.Point -> Ways.Way
	way = |{ slots, .. }, ground, route, spot, at| match slots.get(route.slot.to_u64()) {
		Ok(slot) if slot.serial == route.serial and slot.used > 0 => match ground.net(slot.class) {
			Ok(net) => match along(slot, ground, net, spot, at) {
				To(p) => unit(p)
				Along(dir) => Go(dir)
				Near => Near
				Wait => Wait
				Blocked => Blocked
			}
			Err(_) => Gone
		}
		_ => Gone
	}

	## The time from a point to the goal of a route, in metres of full pace: 100 on a road of 125 % are 80.
	## For a goal that the class cannot reach, such as one in the water, each metre that is left at the
	## end of the way counts 64, so the number is only good to compare units.
	distance : Ways, Ground, Ways.Route, Ground.Spot, Ground.Point -> Try(F32, [Unreached, Gone])
	distance = |{ slots, .. }, ground, route, spot, at| match slots.get(route.slot.to_u64()) {
		Ok(slot) if slot.serial == route.serial and slot.used > 0 => match ground.net(slot.class) {
			Ok(net) => {
				t = ground.cut().tris().living(spot)
				best = best_corner(slot.field.shown(), net, ground.cut().tris(), t, at)
				# See `beyond`.
				if (best.time >= Field.never) Err(Unreached) else if (best.time >= beyond) Ok(best.time - beyond) else Ok(best.time)
			}
			Err(_) => Err(Gone)
		}
		_ => Err(Gone)
	}

	## The way of one unit from a point to a goal, as few points with straight lines between them and its time
	## in metres of full pace. It finds the times up to the unit and keeps nothing, so it is for a unit that
	## walks alone. For many units, or a goal that is asked for again, use `want`. `NoWay`: no way leads
	## there.
	path : Ground, { from : Ground.Point, goal : Ground.Point, class : U32 } -> Try({ points : List(Ground.Point), time : F32 }, [NoWay])
	path = |ground, { from, goal, class }| match ground.net(class) {
		Err(_) => Err(NoWay)
		Ok(net) => {
			start = ground.spot(Ground.nowhere, from)
			asked = { ..empty, goal, class, used: 1, spot: ground.spot(Ground.nowhere, goal), state: Asked }
			{ field, spot, wall, .. } = informed(asked, ground)
			tri_words = ground.cut().tris().all_words()
			corners = [0.I32, 1, 2].map(|k| at(net.words(), start * 4 + k)).keep_if(|v| v >= 0)
			var $field = field
			while !$field.settled(corners) {
				$field = $field.work(net, tri_words, 200)
			}
			slot = { goal, class, spot, wall, seeds: [], field: $field.aimed(net, tri_words, place64(goal)), used: 1, serial: 0, seen: 0, left: 0, shown: 0, state: Done }
			walked(slot, ground, net, start, from)
		}
	}

	## The state for a save, and the ways with which the game goes on: their fields are complete, and each unit
	## chooses its next place anew, as after a load. `ground`: the one that `Ground.saved` gives. A game in
	## lockstep does this in the same step on every machine.
	saved : Ways, Ground -> (Ways, Ways.Saved)
	saved = |{ slots, clock, serial }, ground| {
		done = Ways.work({ slots, clock, serial }, ground, Ways.all)
		goals = done.slots
			.map_with_index(|s, i| { slot: i.to_u32_wrap(), goal: s.goal, class: s.class, used: s.used, serial: s.serial })
			.keep_if(|s| s.used > 0)
		state = { goals, slots: done.slots.len().to_u32_wrap(), clock, serial }
		({ slots: done.slots.map(|s| { ..s, shown: s.shown + 1 }), clock, serial }, state)
	}

	## The `Ways` of a save, over the ground as it was at the save. It computes all fields at once and then
	## answers as the saved one. The numbers of the triangles are others: give each unit a new spot with
	## `ground.spot(Ground.nowhere, at)`.
	restored : Ground, Ways.Saved -> Ways
	restored = |ground, { goals, slots, clock, serial }| {
		filled = goals.fold(
			List.repeat(empty, slots.to_u64()),
			|list, g| {
				slot = { ..empty, goal: g.goal, class: g.class, used: g.used, serial: g.serial, spot: ground.spot(Ground.nowhere, g.goal), shown: field_of(g.serial), state: Asked }
				list.set(g.slot.to_u64(), slot) ?? []
			},
		)
		done = Ways.work({ slots: filled, clock, serial }, ground, Ways.all)
		{ slots: done.slots, clock, serial }
	}

	## The limit for `work` that completes every field.
	all : U64
	all = 0xFFFF_FFFF_FFFF
}

Slot : {
	goal : Ground.Point,
	class : U32,
	spot : I32,
	wall : Wall,
	seeds : List(Seed),
	field : Field,
	# The clock of the last `want`, 0 for a free slot.
	used : U64,
	serial : U32,
	# The version of the ground that the field follows.
	seen : U64,
	# How much of the limit of `work` the field still takes until units see it.
	left : U64,
	# The serial of the goal, and how many times units got a new field for it.
	shown : U64,
	state : [Asked, Computing, Mending, Done],
}

# A corner from which a unit walks straight to the goal, and the time from there.
Seed : { corner : I32, time : F32 }

# Whether the goal lies where the class does not go, and the triangles of the house around it.
Wall : { closed : Bool, house : List(I32) }

no_wall : Wall
no_wall = { closed: False, house: [] }

# What a way costs more that does not end at the house of the goal, but at the walls around it or at the
# border of ground such as water, in metres. It is longer than each real way, so units go there only
# when no way leads to the house itself.
beyond : F32
beyond = 100000

# There a metre between the end of the way and the goal counts as this many metres to walk, so the way ends
# near the goal.
apart : F32
apart = 64

field_of : U32 -> U64
field_of = |serial| serial.to_u64().shl_wrap(32)

empty : Slot
empty = { goal: { x: 0, z: 0 }, class: 0, spot: 0, wall: no_wall, seeds: [], field: Field.new, used: 0, serial: 0, seen: 0, left: 0, shown: 0, state: Done }

taken : List(Slot), U64 -> (Slot, List(Slot))
taken = |slots, i| {
	slot = slots.get(i) ?? empty
	(slot, slots.set(i, empty) ?? [])
}

slots_full : Slot, U64 -> Bool
slots_full = |oldest, clock| oldest.used + 1 >= clock and oldest.used > 0

away : Ground.Point, Ground.Point -> F32
away = |a, b| ((a.x - b.x) * (a.x - b.x) + (a.z - b.z) * (a.z - b.z)).sqrt()

place64 : Ground.Point -> { x : F64, z : F64 }
place64 = |p| { x: p.x.to_f64(), z: p.z.to_f64() }

# Begin or mend the field for the ground as it is now.
informed : Slot, Ground -> Slot
informed = |{ goal, class, spot, wall, seeds, field, used, serial, seen, left, shown, state }, ground| match ground.net(class) {
	Err(_) => { goal, class, spot, wall, seeds, field, used, serial, seen: ground.version(), left: 0, shown, state: Done }
	Ok(net) => {
		count = net.first().len()
		now = ground.version()
		spot2 = ground.spot(spot, goal)
		around = seeds_at(ground, net, class, spot2, goal)
		touched = if state == Asked {
			Err(Old)
		} else {
			var $all = Ok([])
			var $n = seen
			while $n < now {
				$all = match ($all, ground.change($n, class)) {
					(Ok(list), Ok(more)) => Ok(list.concat(more))
					_ => Err(Old)
				}
				$n = $n + 1
			}
			$all
		}
		whole = count + count // 4
		match touched {
			Ok(changed) if changed.len() < count => {
				tri_words = ground.cut().tris().all_words()
				# A change elsewhere can move the border at which the ways end.
				list = changed.concat(dropped(seeds, around.seeds, count))
				mended = field.mend(net, tri_words, list, around.seeds)
				more = left + 4 * list.len()
				{ goal, class, spot: spot2, wall: around.wall, seeds: around.seeds, field: mended, used, serial, seen: now, left: more.min(whole), shown, state: if (state == Computing) Computing else Mending }
			}
			_ => {
				# A new goal shows nothing until it is complete, an old one its last field.
				cleared = if (state == Asked) field.hidden() else field
				{ goal, class, spot: spot2, wall: around.wall, seeds: around.seeds, field: cleared.start(net, around.seeds), used, serial, seen: now, left: whole, shown, state: Computing }
			}
		}
	}
}

# The corners of the old seeds that are no seeds now, or have another time.
dropped : List(Seed), List(Seed), U64 -> List(I32)
dropped = |old, new, count| if old == new {
	[]
} else {
	var $times = List.repeat(Field.never, count)
	for s in new {
		i = s.corner.to_u64_wrap()
		$times = $times.set(i, ($times.get(i) ?? Field.never).min(s.time)) ?? []
	}
	times = $times
	old.keep_if(|s| s.time > (times.get(s.corner.to_u64_wrap()) ?? Field.never) or s.time < (times.get(s.corner.to_u64_wrap()) ?? Field.never)).map(|s| s.corner)
}

# Use a part of the limit. When it is used up, the rest of the field is done and shown.
advanced : Slot, Ground, U64 -> Slot
advanced = |{ goal, class, spot, wall, seeds, field, used, serial, seen, left, shown, state }, ground, share| match ground.net(class) {
	Err(_) => { goal, class, spot, wall, seeds, field, used, serial, seen, left: 0, shown, state: Done }
	Ok(net) => {
		tri_words = ground.cut().tris().all_words()
		if share < left {
			{ goal, class, spot, wall, seeds, field: field.work(net, tri_words, share), used, serial, seen, left: left - share, shown, state }
		} else {
			done = field.work(net, tri_words, 0xFFFF_FFFF_FFFF).aimed(net, tri_words, place64(goal))
			{ goal, class, spot, wall, seeds, field: done, used, serial, seen, left: 0, shown: shown + 1, state: Done }
		}
	}
}

# The seeds of a goal. For a goal in a house these are the corners around it, for one on ground where the class
# does not go all corners. For one on open ground without room for the class, such as a narrow bay for a
# ship, they are also the corners of the ground that joins it.
seeds_at : Ground, Net, U32, I32, Ground.Point -> { seeds : List(Seed), wall : Wall }
seeds_at = |ground, net, class, spot, goal| {
	words = net.words()
	goal64 = place64(goal)
	from_corner = |list, v, cost, more| {
		if v < 0 {
			list
		} else {
			x = (net.xz().get(v.to_u64_wrap() * 2) ?? 0) - goal64.x
			z = (net.xz().get(v.to_u64_wrap() * 2 + 1) ?? 0) - goal64.z
			list.append({ corner: v, time: (cost * (x * x + z * z).sqrt()).to_f32_wrap() + more })
		}
	}
	seed = |list, place, cost, more| {
		from_corner(list, at(words, place), cost, more)
	}

	if net.cost(spot) > 0 {
		cost = net.cost(spot).to_f64() / 256
		near = [] |> seed(spot * 4, cost, 0) |> seed(spot * 4 + 1, cost, 0) |> seed(spot * 4 + 2, cost, 0)
		if ground.crowded(spot, goal, class) {
			{ seeds: open_around(ground, net, spot).fold(near, |list, p| seed(list, p, apart.to_f64(), beyond)), wall: no_wall }
		} else {
			{ seeds: near, wall: no_wall }
		}
	} else if ground.house(spot).is_err() {
		# Each corner on which the class goes: the way ends where no other is nearer to the goal.
		count = net.first().len()
		var $seeds = List.with_capacity(count)
		var $v = 0.U64
		while $v < count {
			$seeds = if ((net.first().get($v) ?? -1) < 0) $seeds else from_corner($seeds, $v.to_i32_wrap(), apart.to_f64(), beyond)
			$v = $v + 1
		}
		{ seeds: $seeds, wall: { closed: True, house: [] } }
	} else {
		house = wall_around(ground, net, spot, True)
		all = wall_around(ground, net, spot, False)
		near = house.places.fold([], |list, p| seed(list, p, 1, 0))
		seeds = if (all.wall.len() == house.wall.len()) near else all.places.fold(near, |list, p| seed(list, p, apart.to_f64(), beyond))
		{ seeds, wall: { closed: True, house: house.wall } }
	}
}

# The places 4 t + k of the corners of all ground that joins a triangle, also through gaps that are too narrow
# for the class.
open_around : Ground, Net, I32 -> List(I32)
open_around = |ground, net, spot| {
	tris = ground.cut().tris()
	var $seen = List.repeat(0.U8, tris.len().to_u64_wrap()).set(spot.to_u64_wrap(), 1) ?? []
	var $open = [spot]
	var $places = []
	var $i = 0.U64
	while $i < $open.len() {
		t = $open.get($i) ?? 0
		$i = $i + 1
		$places = $places.append(t * 4).append(t * 4 + 1).append(t * 4 + 2)
		for k in [0.I32, 1, 2] {
			next = tris.next(t, k)
			if next >= 0 and net.cost(next) > 0 and ($seen.get(next.to_u64_wrap()) ?? 1) == 0 {
				$seen = $seen.set(next.to_u64_wrap(), 1) ?? []
				$open = $open.append(next)
			}
		}
	}
	$places
}

# The triangles of a wall, and the places 4 t + k of the corners of the open ground at its sides.
wall_around : Ground, Net, I32, Bool -> { places : List(I32), wall : List(I32) }
wall_around = |ground, net, spot, one_house| {
	tris = ground.cut().tris()
	tri_words = tris.all_words()
	houses = ground.cut().house_at()
	number = at(houses, spot)
	var $seen = List.repeat(0.U8, tris.len().to_u64_wrap()).set(spot.to_u64_wrap(), 1) ?? []
	var $wall = [spot]
	var $places = []
	var $i = 0.U64
	while $i < $wall.len() {
		t = $wall.get($i) ?? 0
		$i = $i + 1
		for k in [0.I32, 1, 2] {
			next = at(tri_words, t * 10 + 3 + k)
			if next >= 0 and net.cost(next) > 0 {
				# The two corners at the side to the wall.
				j = if (at(tri_words, next * 10 + 3) == t) 0.I32 else if (at(tri_words, next * 10 + 4) == t) 1 else 2
				$places = $places.append(next * 4 + (j + 1) % 3).append(next * 4 + (j + 2) % 3)
			} else if next >= 0 and ($seen.get(next.to_u64_wrap()) ?? 1) == 0 and tris.inside(next, ground.width()) and (!one_house or at(houses, next) == number) {
				$seen = $seen.set(next.to_u64_wrap(), 1) ?? []
				$wall = $wall.append(next)
			}
		}
	}
	{ places: $places, wall: $wall }
}

at : List(I32), I32 -> I32
at = |l, i| l.get(i.to_u64_wrap()) ?? -1

# The way at a point, as the place to which the unit walks straight, given from the unit: the directions of the three corners, each by its share of the triangle. The direction at a
# corner of a wall already leads around that wall, and would lead a unit beside the wall into it. So a
# triangle with such a corner takes `chain`.
along : Slot, Ground, Net, I32, Ground.Point -> [To(Point), Along(Point), Near, Wait, Blocked]
along = |slot, ground, net, last, from| {
	tris = ground.cut().tris()
	shown = slot.field.shown()
	words = net.words()
	t = tris.living(last)
	cost = Net.cost_at(words, t)
	if cost == 0 {
		if (slot.state == Asked or shown.is_empty()) Wait else outward(tris, words, shown, t, from, slot)
	} else if near_goal(ground, net, slot, t, from) {
		Near
	} else {
		(pa, pb, pc) = tris.corners(t)
		place = |p| { x: p.x.to_f32() / 16 - from.x, z: p.z.to_f32() / 16 - from.z }
		(a, b, c) = (place(pa), place(pb), place(pc))
		wa = (b.x * c.z - b.z * c.x).max(0)
		wb = (c.x * a.z - c.z * a.x).max(0)
		wc = (a.x * b.z - a.z * b.x).max(0)
		(va, vb, vc) = (at(words, t * 4), at(words, t * 4 + 1), at(words, t * 4 + 2))
		(sa, sb, sc) = (sign_of(shown, va), sign_of(shown, vb), sign_of(shown, vc))
		weight = tris.sum(t, if (sa.time < Field.never) wa else 0, if (sb.time < Field.never) wb else 0, if (sc.time < Field.never) wc else 0)
		# The vectors of the corners have other lengths, so each share is divided by its length.
		(ua, ub, uc) = (wa / length_of(sa), wb / length_of(sb), wc / length_of(sc))
		x = tris.sum(t, ua * sa.x, ub * sb.x, uc * sc.x)
		z = tris.sum(t, ua * sa.z, ub * sb.z, uc * sc.z)
		length = (x * x + z * z).sqrt()
		if sa.time == Field.never and sb.time == Field.never and sc.time == Field.never {
			if (slot.state == Done) Blocked else Wait
		} else {
			mixed = { x: x / length, z: z / length }
			if !Net.beside_wall(words, t) and !Net.split(words, t) and length >= 0.2 * weight and weight > 0 and !beside_slow(tris, words, t, cost) and onward(tris, words, shown, t, a, b, c, mixed, slot) {
				Along(mixed)
			} else {
				# A corner of this triangle lies at a wall, or the corners lead apart or back, or slow ground is
				# beside it.
				k = pivot_at(ground, net, shown, t, from)
				if k >= 0 {
					To(chain(ground, words, shown, t, k, from, slot, 30))
				} else if slot.state == Done {
					Blocked
				} else {
					Wait
				}
			}
		}
	}
}

# Whether a direction leaves the triangle to one that is nearer to the goal in the order of `after`, so that
# a unit that comes there does not come back. That one has no corner at a wall, which would push the unit off its way.
onward : Tris, List(I32), List(F32), I32, Point, Point, Point, Point, Slot -> Bool
onward = |tris, words, shown, t, a, b, c, dir, slot| {
	(sa, sb, sc) = (turns(dir, a), turns(dir, b), turns(dir, c))
	# The side with its first corner on the right and its second one on the left.
	k = if (sa <= 0 and sb > 0) 2.I32 else if (sb <= 0 and sc > 0) 0 else 1
	next = tris.next(t, k)
	low = |s| [0.I32, 1, 2].fold(Field.never, |l, i| l.min(sign_of(shown, at(words, s * 4 + i)).time))
	(here, there) = (low(t), low(next))
	!Net.beside_wall(words, next) and (there < here or (there == here and after(tris, words, shown, t, earlier(tris, words, shown, t, earlier(tris, words, shown, t, 0, 1), 2), slot) == Side(k)))
}

# What a corner shows: the vector to the next place on its way, the time to the goal and to that place.
Sign : { x : F32, z : F32, time : F32, leg : F32 }

length_of : Sign -> F32
length_of = |s| (s.x * s.x + s.z * s.z).sqrt().max(0.0001)

sign_of : List(F32), I32 -> Sign
sign_of = |shown, v| if (v < 0) { x: 0, z: 0, time: Field.never, leg: 0 } else {
	i = v.to_u64_wrap() * 4
	{ x: shown.get(i) ?? 0, z: shown.get(i + 1) ?? 0, time: shown.get(i + 2) ?? Field.never, leg: shown.get(i + 3) ?? 0 }
}

Point : { x : F32, z : F32 }

# Through the triangles that `after` gives one after the other. No triangle comes twice, so a unit does not
# go around in them. The unit walks straight to the first corner at which this chain bends, with its own
# room beside walls. The answer is that place, given from the unit. `depth`: how many times a unit that stands
# there may look on.
chain : Ground, List(I32), List(F32), I32, I32, Ground.Point, Slot, U64 -> Point
chain = |ground, words, shown, start, pivot, from, slot, depth| {
	tris = ground.cut().tris()
	space = ground.radius(slot.class)
	place = |t, k| {
		(pa, pb, pc) = tris.corners(t)
		q = if (k == 0) pa else if (k == 1) pb else pc
		{ x: q.x.to_f32() / 16 - from.x, z: q.z.to_f32() / 16 - from.z }
	}
	goal = { x: slot.goal.x - from.x, z: slot.goal.z - from.z }
	var $t = start
	var $pivot = pivot
	# The triangle in which the unit is for the view: it can stand on a side of the first one.
	var $here = start
	var $n = 0.U64
	# The part of the view that is still open, between a place on the right and one on the left, each with the
	# triangle behind it.
	var $right = { p: { x: 0, z: 0 }, t: start, k: pivot }
	var $left = $right
	var $aim = { p: goal, t: start, k: pivot }
	var $go = True
	var $last = False
	while $go {
		t = $t
		cost = Net.cost_at(words, $here)
		match after(tris, words, shown, t, $pivot, slot) {
			Side(k) => {
				next = tris.next(t, k)
				$pivot = lesser(tris, words, shown, next, place_at(tris, t, $pivot, next).bitwise_and(3))
				behind = $pivot
				(i, j) = ((k + 1) % 3, (k + 2) % 3)
				(u, v) = (place(t, i), place(t, j))
				(dx, dz) = (v.x - u.x, v.z - u.z)
				l = (dx * dx + dz * dz).sqrt()
				# How much of the side the unit keeps free at an end.
				room = |corner| {
					here = t * 4 + corner
					there = place_at(tris, t, corner, next)
					if (Net.at_house(words, here) or Net.at_house(words, there)) (space + 0.05).max(0.3) / l else if (Net.at_edge(words, here) or Net.at_edge(words, there)) 0.3 / l else 0
				}
				(least, rest) = (room(i), room(j))
				(low, high) = if (least + rest > 1) (least / (least + rest), least / (least + rest)) else (least, 1 - rest)
				at_part = |f| { p: { x: u.x + dx * f, z: u.z + dz * f }, t: next, k: behind }
				(r, m) = (at_part(low), at_part(high))
				(right, left) = ($right, $left)
				# The unit stands on this side, or at an end of it around which the way turns.
				if $n == 0 and (long(u) <= 0.05 or long(v) <= 0.05 or ($here == start and turns(u, v).abs() < 0.05 * l)) {
					$here = next
					$t = next
				} else if $n > 0 and turns(left.p, r.p) > 0 {
					$aim = left
					$go = False
				} else if $n > 0 and turns(right.p, m.p) < 0 {
					$aim = right
					$go = False
				} else {
					$right = if ($n == 0 or turns(right.p, r.p) >= 0) r else right
					$left = if ($n == 0 or turns(left.p, m.p) <= 0) m else left
					$n = $n + 1
					$t = next
					other = Net.cost_at(words, next)
					if (other - cost).abs() * 8 > cost or $n == 8 {
						# On other ground the times at the ends say where to cross.
						times = |corner| sign_of(shown, at(words, t * 4 + corner)).time
						f = best_part(u, v, times(i), times(j), cost.to_f32() / 256).max(low).min(high)
						$aim = held(at_part(f), $right, $left)
						$go = False
					}
				}
			}
			End(k) => {
				end = if (t == slot.spot) goal else place(t, k)
				$aim = if ($n == 0) { p: end, t, k } else held({ p: end, t, k }, $right, $left)
				# To the wall in which the goal lies, as near as the unit gets.
				$last = $aim.p.x == end.x and $aim.p.z == end.z
				$go = False
			}
		}
	}
	# Another wall can keep the unit away from that place.
	aim = $aim
	at_aim = |p| { x: from.x + p.x, z: from.z + p.z }
	# A unit walks past a place that it was pushed to, so it counts as reached from a step away.
	(there, reach) = if $last or !ground.crowded(aim.t, at_aim(aim.p), slot.class) {
		(aim.p, 0.05)
	} else {
		q = ground.step(aim.t, at_aim(aim.p), at_aim(aim.p), slot.class)
		({ x: q.at.x - from.x, z: q.at.z - from.z }, 0.3)
	}
	if depth == 0 or aim.t == start {
		there
	} else if long(there) <= reach {
		chain(ground, words, shown, aim.t, aim.k, from, slot, depth - 1)
	} else if long(there) <= (if (reach > 0.1) 2 * space else 0.3) {
		# Also when the unit already sees the place after it. Else it would turn back to this one, or step over it
		# to and fro.
		next = chain(ground, words, shown, aim.t, aim.k, from, slot, depth.min(3) - 1)
		if (long(next) > 0.05 and ground.open(start, from, at_aim(next), slot.class)) next else there
	} else {
		there
	}
}

# Above 0 when q lies to the left of the way to p.
turns : Point, Point -> F32
turns = |p, q| p.x * q.z - p.z * q.x

# A place, the triangle behind it, and the corner k around which the way turns there.
Seen : { p : Point, t : I32, k : I32 }

# A place, or the end of the open part of the view on its side. A place at which the unit already is has no side.
held : Seen, Seen, Seen -> Seen
held = |aim, right, left| if (long(aim.p) <= 0.05) aim else if (turns(right.p, aim.p) < 0) right else if (turns(left.p, aim.p) > 0) left else aim

# The place 4 t + k in triangle `next` of a corner of t.
place_at : Tris, I32, I32, I32 -> I32
place_at = |tris, t, corner, next| {
	point = |s, k| at(tris.all_words(), s * 10 + k)
	v = point(t, corner)
	next * 4 + (if (point(next, 0) == v) 0 else if (point(next, 1) == v) 1 else 2)
}

# Where a way crosses the line from a to b, given from the unit, by the times at both ends: a part of the line.
# At the nearest place when an end has no time.
best_part : Point, Point, F32, F32, F32 -> F32
best_part = |a, b, ta, tb, c| {
	(dx, dz) = (b.x - a.x, b.z - a.z)
	l = (dx * dx + dz * dz).sqrt()
	m = 0 - (a.x * dx + a.z * dz) / l
	h = ((a.x * dz - a.z * dx) / l).abs()
	g = (tb - ta) / l
	r = c * c - g * g
	if (ta >= Field.never or tb >= Field.never) (m / l).max(0).min(1) else if (r > 0) ((m - h * g / r.sqrt()) / l).max(0).min(1) else if (g > 0) 0 else 1
}

# The corner around which the way from a point turns first: the one with the least time in the triangle, over
# those on the side of the unit where the triangle has a narrow place. -1: no way.
pivot_at : Ground, Net, List(F32), I32, Ground.Point -> I32
pivot_at = |ground, net, shown, t, from| {
	tris = ground.cut().tris()
	words = net.words()
	gaps = if (Net.split(words, t)) net.gaps(tris, t) else []
	(pa, pb, pc) = tris.corners(t)
	u = { x: from.x.to_f64(), z: from.z.to_f64() }
	turn = |a, b, c| (b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x)
	on_side = |k| {
		q = if (k == 0) pa else if (k == 1) pb else pc
		c = { x: q.x.to_f64() / 16, z: q.z.to_f64() / 16 }
		!gaps.any(
			|g| {
				(one, two) = (turn(g.a, g.b, u), turn(g.a, g.b, c))
				(c.x == g.a.x and c.z == g.a.z) or ((one > 0) != (two > 0) and (turn(u, c, g.a) > 0) != (turn(u, c, g.b) > 0))
			},
		)
	}
	[0.I32, 1, 2].fold(-1, |best, k| if (sign_of(shown, at(words, t * 4 + k)).time < Field.never and on_side(k)) earlier(tris, words, shown, t, best, k) else best)
}

# Of two corners of a triangle the one with the lesser time, and of equal ones the one that comes first by place.
earlier : Tris, List(I32), List(F32), I32, I32, I32 -> I32
earlier = |tris, words, shown, t, i, j| if i < 0 {
	j
} else {
	(ti, tj) = (sign_of(shown, at(words, t * 4 + i)).time, sign_of(shown, at(words, t * 4 + j)).time)
	(a, b, c) = tris.corners(t)
	place = |k| if (k == 0) a else if (k == 1) b else c
	(p, q) = (place(i), place(j))
	if (ti < tj or (ti == tj and (p.x < q.x or (p.x == q.x and p.z <= q.z)))) i else j
}

# From corner k of a triangle to the one with the least time that the unit gets to along the sides.
lesser : Tris, List(I32), List(F32), I32, I32 -> I32
lesser = |tris, words, shown, t, k| {
	one = |from, to| if (Net.barred(words, t, 3 - from - to)) from else earlier(tris, words, shown, t, from, to)
	first = earlier(tris, words, shown, t, one(k, (k + 1) % 3), one(k, (k + 2) % 3))
	if (first == k) k else one(first, 3 - k - first)
}

# The side through which the way leaves a triangle. It turns around corner k until a triangle has a corner with
# a lesser time, to the side on which the triangles in between cost less. So the least time, and then the
# cost of the turn, become less from triangle to triangle. `End(k)`: no corner has a lesser time, the
# goal or the wall in which it lies is there.
after : Tris, List(I32), List(F32), I32, I32, Slot -> [Side(I32), End(I32)]
after = |tris, words, shown, t, k, slot| {
	tri_words = tris.all_words()
	start = t * 4 + k
	sign = sign_of(shown, at(words, start))
	straight = sign.leg >= sign.time
	if straight and (t == slot.spot or slot.wall.closed or sign.time >= beyond or inside(tris, start, sign)) {
		End(k)
	} else {
		# The cost up to the first triangle with a lesser time, or through which the way goes to the goal.
		turned = |next| {
			var $here = next(start)
			var $sum = 0.I32
			var $found = False
			while !$found and $here >= 0 and $here != start {
				here = $here
				(s, i) = (here // 4, here.bitwise_and(3))
				$sum = $sum + Net.cost_at(words, s)
				$found = if (straight) inside(tris, here, sign) else lesser(tris, words, shown, s, i) != i
				$here = next(here)
			}
			if ($found) $sum else 0x7FFFFFFF
		}
		(left, right) = (turned(|here| Net.left_of(words, tri_words, here)), turned(|here| Net.right_of(words, tri_words, here)))
		if (left == 0x7FFFFFFF and right == left) End(k) else if (left <= right) Side((k + 1) % 3) else Side((k + 2) % 3)
	}
}

# Whether the way of a corner begins in the triangle at this place of the corner.
inside : Tris, I32, Sign -> Bool
inside = |tris, place, sign| {
	(pa, pb, pc) = tris.corners(place // 4)
	k = place.bitwise_and(3)
	(v, a, b) = if (k == 0) (pa, pb, pc) else if (k == 1) (pb, pc, pa) else (pc, pa, pb)
	cross = |q| (q.x - v.x).to_f32() * sign.z - (q.z - v.z).to_f32() * sign.x
	cross(a) >= 0 and cross(b) <= 0
}

long : { x : F32, z : F32, .. } -> F32
long = |p| (p.x * p.x + p.z * p.z).sqrt()

unit : Point -> Ways.Way
unit = |p| {
	length = long(p)
	if (length > 0) Go({ x: p.x / length, z: p.z / length }) else Wait
}

# Whether a metre behind one of the sides costs more than one and a half here. There the mixed direction would
# lead a unit off a road into the swamp beside it.
beside_slow : Tris, List(I32), I32, I32 -> Bool
beside_slow = |tris, words, t, cost| {
	slow = |k| 2 * Net.cost_at(words, tris.next(t, k)) > 3 * cost
	slow(0) or slow(1) or slow(2)
}

first_of : Point, Point -> Bool
first_of = |p, q| p.x < q.x or (p.x == q.x and p.z < q.z)

# The least time over the corners of a triangle.
best_corner : List(F32), Net, Tris, I32, Ground.Point -> { time : F32 }
best_corner = |shown, net, tris, t, from| {
	c = net.cost(t).max(1).to_f32() / 256
	(pa, pb, pc) = tris.corners(t)
	time = |p, k| {
		(x, z) = (p.x.to_f32() / 16 - from.x, p.z.to_f32() / 16 - from.z)
		sign_of(shown, at(net.words(), t * 4 + k)).time + c * (x * x + z * z).sqrt()
	}
	{ time: time(pa, 0).min(time(pb, 1)).min(time(pc, 2)) }
}

# Whether the goal, or the wall in which it lies, is at most 16 m away in a straight line, and no other way to
# the goal is faster.
near_goal : Ground, Net, Slot, I32, Ground.Point -> Bool
near_goal = |ground, net, slot, t, from| {
	far = away(from, slot.goal)
	tris = ground.cut().tris()
	words = net.words()
	shown = slot.field.shown()
	space = ground.radius(slot.class)
	best = best_corner(shown, net, tris, t, from).time
	if t == slot.spot {
		True
	} else if best >= beyond and best < Field.never {
		# Here is as good as the end of the way, or that end is in a corner in which the unit has no room.
		reach = 2 * space + 0.6
		k = pivot_at(ground, net, shown, t, from)
		apart * (far - reach) <= best - beyond or (
			k >= 0 and after(tris, words, shown, t, k, slot) == End(k) and (
				match ground.line(t, from, slot.goal, slot.class) {
					Open(_) => True
					Shut(s) => away(from, s.at) < reach
				}
			)
		)
	} else if !slot.wall.closed {
		far <= 16 and (
			match ground.line(t, from, slot.goal, slot.class) {
				Open(o) => o.time <= best * 1.001
				Shut(_) => False
			}
		)
	} else {
		(Net.beside_wall(words, t) and touches(tris, words, t, -1, from, space + 0.6, slot.wall.house, 5)) or (
			far <= 16 and (
				match ground.line(t, from, slot.goal, slot.class) {
					Open(_) => True
					Shut(s) => slot.wall.house.contains(s.wall)
				}
			)
		)
	}
}

# Whether one of these triangles of a wall is nearer than `reach`, also behind a gap in which the unit has no
# room. `came`: the triangle from which the look came.
touches : Tris, List(I32), I32, I32, Ground.Point, F32, List(I32), U64 -> Bool
touches = |tris, words, t, came, from, reach, wall, depth| {
	(a, b, c) = tris.corners(t)
	over = |k, p, q| {
		next = tris.next(t, k)
		if next < 0 or next == came or from_side(from, p, q) >= reach {
			False
		} else if wall.contains(next) {
			True
		} else {
			depth > 0 and !Net.wall_at(words, next) and touches(tris, words, next, t, from, reach, wall, depth - 1)
		}
	}
	over(0, b, c) or over(1, c, a) or over(2, a, b)
}

# The distance from a point to the side from p to q.
from_side : Ground.Point, Exact.Point, Exact.Point -> F32
from_side = |at_point, p, q| {
	(px, pz) = (p.x.to_f32() / 16 - at_point.x, p.z.to_f32() / 16 - at_point.z)
	(dx, dz) = ((q.x - p.x).to_f32() / 16, (q.z - p.z).to_f32() / 16)
	f = ((0 - px * dx - pz * dz) / (dx * dx + dz * dz)).max(0).min(1)
	long({ x: px + f * dx, z: pz + f * dz })
}

# Out of a wall, such as a house that was built upon the unit: to the nearest place at a side to ground with a
# way, and a little past it. The ends of a side are no such places, because another wall can touch them.
outward : Tris, List(I32), List(F32), I32, Ground.Point, Slot -> [To(Point), Along(Point), Near, Wait, Blocked]
outward = |tris, words, shown, start, from, slot| {
	# Between walls that leave too little room, `step` does not go through them.
	in_wall = Net.wall_at(words, start)
	var $seen = [start]
	var $i = 0.U64
	var $best = { x: 0.F32, z: 0.F32 }
	var $far = Field.never
	while $i < $seen.len() and $seen.len() < 200 {
		t = $seen.get($i) ?? 0
		$i = $i + 1
		(a, b, c) = tris.corners(t)
		for (k, p, q) in [(0.I32, b, c), (1, c, a), (2, a, b)] {
			next = tris.next(t, k)
			if next >= 0 and Net.cost_at(words, next) > 0 {
				if [0.I32, 1, 2].any(|j| sign_of(shown, at(words, next * 4 + j)).time < Field.never) {
					(px, pz) = (p.x.to_f32() / 16 - from.x, p.z.to_f32() / 16 - from.z)
					(dx, dz) = ((q.x - p.x).to_f32() / 16, (q.z - p.z).to_f32() / 16)
					l = (dx * dx + dz * dz).sqrt()
					free = (0.3 / l).min(0.5)
					f = ((0 - px * dx - pz * dz) / (l * l)).max(free).min(1 - free)
					# Corners go around a triangle in one sense, so this points out of it.
					place = { x: px + f * dx + dz / l * 0.2, z: pz + f * dz - dx / l * 0.2 }
					far = long(place)
					if far < $far or (far == $far and first_of(place, $best)) {
						$best = place
						$far = far
					}
				}
			} else if next >= 0 and (in_wall or !Net.wall_at(words, next)) and !$seen.contains(next) {
				$seen = $seen.append(next)
			}
		}
	}
	if $far < Field.never {
		To($best)
	} else if slot.state == Done {
		Blocked
	} else {
		Wait
	}
}

# Follow a field in steps of half a metre, then leave out the points between which a straight line is as good.
walked : Slot, Ground, Net, I32, Ground.Point -> Try({ points : List(Ground.Point), time : F32 }, [NoWay])
walked = |slot, ground, net, start, from| {
	most = (ground.width() * 40).to_u64_wrap()
	var $spot = start
	var $at = from
	var $points = [from]
	var $state = On
	while $state == On {
		match along(slot, ground, net, $spot, $at) {
			To(p) | Along(p) => {
				d = match unit(p) {
					Go(ahead) => ahead
					_ => { x: 0, z: 0 }
				}
				next = ground.step($spot, $at, { x: $at.x + d.x * 0.5, z: $at.z + d.z * 0.5 }, slot.class)
				$spot = next.spot
				$at = next.at
				$points = $points.append(next.at)
				$state = if ($points.len() > most) Lost else On
			}
			Near => {
				$state = There
			}
			_ => {
				$state = Lost
			}
		}
	}
	if $state == Lost {
		Err(NoWay)
	} else {
		# In a wall the way ends at its outline.
		end = match ground.line($spot, $at, slot.goal, slot.class) {
			Open(_) => slot.goal
			Shut(s) => s.at
		}
		Ok(pulled(ground, start, $points.append(end), slot.class))
	}
}

pulled : Ground, I32, List(Ground.Point), U32 -> { points : List(Ground.Point), time : F32 }
pulled = |ground, start, points, class| {
	place = |i| points.get(i) ?? { x: 0, z: 0 }
	var $out = [place(0)]
	var $time = 0.F32
	var $spot = start
	var $i = 0.U64
	while $i + 1 < points.len() {
		# The time over all points so far against that of the straight line, for lines that get longer.
		spot = $spot
		from = place($i)
		var $sum = 0.F32
		var $last = spot
		var $best = { i: $i + 1, time: away(from, place($i + 1)), spot }
		var $k = $i + 1
		end = ($i + 80).min(points.len() - 1)
		while $k <= end {
			(p, q) = (place($k - 1), place($k))
			match ground.line($last, p, q, class) {
				Open(o) => {
					$sum = $sum + o.time
					$last = o.spot
				}
				Shut(s) => {
					$sum = $sum + away(p, q)
					$last = s.spot
				}
			}
			$best = match wide_line(ground, spot, from, q, class) {
				Open(o) if o.time <= $sum * 1.0005 => { i: $k, time: o.time, spot: o.spot }
				_ => if ($k == $i + 1) { i: $k, time: $sum, spot: $last } else $best
			}
			$k = $k + 1
		}
		$out = $out.append(place($best.i))
		$time = $time + $best.time
		$spot = $best.spot
		$i = $best.i
	}
	{ points: $out, time: $time }
}

# A straight line with room for the unit on both sides.
wide_line : Ground, I32, Ground.Point, Ground.Point, U32 -> [Open({ spot : I32, time : F32 }), Closed]
wide_line = |ground, spot, from, to, class| {
	space = ground.radius(class) * 0.95
	(dx, dz) = (to.x - from.x, to.z - from.z)
	size = (dx * dx + dz * dz).sqrt().max(0.001)
	(x, z) = (0 - dz / size * space, dx / size * space)
	beside = |s| ground.open(spot, { x: from.x + s * x, z: from.z + s * z }, { x: to.x + s * x, z: to.z + s * z }, class)
	match ground.line(spot, from, to, class) {
		Open(o) if space <= 0 or (beside(1) and beside(-1)) => Open(o)
		_ => Closed
	}
}

# The map of the tests, 64 m: a pond in the middle, a swamp on its right side from top to bottom, and a
# road through the swamp.
sample : Ground
sample = Ground.new(
	sample_mesh,
	{
		radii: [0.3, 1.5],
		paces: |kind| [[100, 100], [0, 0], [50, 20], [125, 125]].get(kind.to_u64()) ?? [],
		houses: [[0, 0], [40, 0]],
	},
)

# The same map with ships on the pond.
sea : Ground
sea = Ground.new(sample_mesh, { radii: [0.3, 2], paces: |kind| if (kind == 1) [0, 100] else [100, 0], houses: [[0, 0]] })
	.layer("ice", [[100, 100], [Ground.only(60), Ground.only(0)]], |_| 0)

sample_mesh : Mesh(U32)
sample_mesh = {
	box = |x0, z0, x1, z1| [(x0, z0), (x1, z0), (x1, z1), (x0, z1)].map(|(x, z)| { x: x * 16, z: z * 16 })
	Mesh.new(
		{
			side: 1024,
			points: box(24, 24, 40, 40).concat(box(46, 0, 56, 64)).concat(box(40, 10, 64, 13)),
			rings: [{ first: 0, count: 4 }, { first: 4, count: 4 }, { first: 8, count: 4 }],
			shapes: [0.U32, 1, 2].map(|i| { ring: i, rings: 1, owner: 0xFFFF_FFFF }),
			kinds: [1.U32, 2, 3],
			below: 0,
		},
		{ side: 16, least: 2 },
	)
}

box_house : F32, F32, F32, F32 -> { corners : List(Ground.Point), kind : U32 }
box_house = |x0, z0, x1, z1| { corners: [{ x: x0, z: z0 }, { x: x1, z: z0 }, { x: x1, z: z1 }, { x: x0, z: z1 }], kind: 0 }

one_field : Ground, Ground.Point, U32 -> (Ways, Ways.Route)
one_field = |ground, goal, class| {
	(ways, route) = Ways.new({ slots: 1 }).want(ground, { goal, reach: 0, class })
	(ways.work(ground, Ways.all), route)
}

# Walk in steps of 0.2 m until `Near`. The answer has the metres, and the least distance to the pond.
walk_to : Ground, Ground.Point, Ground.Point, U32 -> Try({ at : Ground.Point, metres : F32 }, [Stuck(Ground.Point), Other(Ways.Way)])
walk_to = |ground, from, goal, class| {
	(ways, route) = one_field(ground, goal, class)
	var $at = from
	var $spot = ground.spot(Ground.nowhere, from)
	var $aim = Ways.no_aim
	var $steps = 0.U64
	var $answer = Err(Stuck(from))
	while $steps < 1500 {
		$steps = $steps + 1
		(ahead, aim) = ways.follow(ground, route, $aim, $spot, $at)
		$aim = aim
		match ahead {
			Go(d) => {
				next = ground.step($spot, $at, { x: $at.x + d.x * 0.2, z: $at.z + d.z * 0.2 }, class)
				$at = next.at
				$spot = next.spot
				$answer = Err(Stuck(next.at))
			}
			Near => {
				$answer = Ok({ at: $at, metres: $steps.to_f32() * 0.2 })
				$steps = 1500
			}
			other => {
				$answer = Err(Other(other))
				$steps = 1500
			}
		}
	}
	$answer
}

pace_at : Ground, F32, F32, U32 -> F32
pace_at = |ground, x, z, class| ground.pace(ground.spot(Ground.nowhere, { x, z }), { x, z }, class)

# The times of a field at some points, for a look at whether two fields are the same.
times : Ways, Ground, Ways.Route -> List(Try(F32, [Unreached, Gone]))
times = |ways, ground, route| [(5, 5), (5, 60), (50, 30), (60, 60), (30, 20), (30, 45), (42, 30), (10, 31)].map(
	|(x, z)| {
		ways.distance(ground, route, ground.spot(Ground.nowhere, { x, z }), { x, z })
	},
)

costs_at : Ground -> List(U32)
costs_at = |ground| ground.triangles(0).map(|t| t.time).sort_with(|a, b| if (a < b) Before else if (a > b) After else Same)

near_to : F32, F32, F32 -> Bool
near_to = |a, b, by| (a - b).abs() <= by

# The pace is that of the area at the point, and a wall lets a unit out.
expect pace_at(sample, 10, 10, 0) == 1 and pace_at(sample, 50, 30, 0) == 0.5 and pace_at(sample, 50, 30, 1) == 0.2
expect pace_at(sample, 50, 11, 0) == 1.25 and pace_at(sample, 50, 9.9, 0) == 0.5
expect pace_at(sample, 30, 30, 0) == 1 and sample.percent(sample.spot(Ground.nowhere, { x: 30, z: 30 }), 0) == 0

# The time of a line counts the pace of each part.
expect match sample.line(Ground.nowhere, { x: 42, z: 11 }, { x: 62, z: 11 }, 0) {
	Open(o) => near_to(o.time, 16, 0.02)
	Shut(_) => False
}
expect match sample.line(Ground.nowhere, { x: 42, z: 50 }, { x: 60, z: 50 }, 0) {
	Open(o) => near_to(o.time, 28, 0.01)
	Shut(_) => False
}

# A line into the pond ends at its side.
expect match sample.line(Ground.nowhere, { x: 10, z: 30 }, { x: 60, z: 30 }, 0) {
	Open(_) => False
	Shut(s) => near_to(s.at.x, 24, 0.01) and near_to(s.at.z, 30, 0.01) and s.a.x == 24 and s.b.x == 24 and s.a.z < s.b.z
}

# A step stops as far from the wall as the unit is wide, and goes on along it.
expect {
	next = sample.step(Ground.nowhere, { x: 20, z: 30 }, { x: 30, z: 34 }, 1)
	next.at.x < 22.6 and next.at.x > 22.4 and next.at.z > 33.5
}

# A step across the border of the map stays in it.
expect {
	next = sample.step(Ground.nowhere, { x: 5, z: 5 }, { x: -20, z: 5 }, 0)
	next.at.x >= 0 and next.at.x < 0.4
}

# Units walk around the pond, and not much further than the shortest way of about 40.8 m.
expect match walk_to(sample, { x: 12, z: 32 }, { x: 43, z: 32 }, 0) {
	Ok(w) => w.metres < 42
	Err(_) => False
}
expect walk_to(sample, { x: 12, z: 32 }, { x: 43, z: 32 }, 1).is_ok()

# The way through the swamp takes the road when that is faster.
expect match Ways.path(sample, { from: { x: 42, z: 20 }, goal: { x: 60, z: 20 }, class: 1 }) {
	Ok(p) => p.points.any(|v| v.z > 9 and v.z < 14) and p.time < 40
	Err(_) => False
}

# A straight way has two points, and its time is that of the line.
expect match Ways.path(sample, { from: { x: 5, z: 5 }, goal: { x: 20, z: 12 }, class: 0 }) {
	Ok(p) => p.points == [{ x: 5, z: 5 }, { x: 20, z: 12 }] and near_to(p.time, 16.553, 0.01)
	Err(_) => False
}

# The path around the pond keeps the unit out of it, with its width.
expect match Ways.path(sample, { from: { x: 12, z: 31 }, goal: { x: 43, z: 31 }, class: 1 }) {
	Ok(p) => p.points.len() <= 8 and p.time < 43 and p.points.all(|v| long({ x: v.x - v.x.max(24).min(40), z: v.z - v.z.max(24).min(40) }) > 1.45)
	Err(_) => False
}

# Two walls with a gap of 1 m: men pass, carts of 3 m do not.
gap : Ground
gap = sample.build(box_house(0, 44, 30, 46)).0.build(box_house(31, 44, 64, 46)).0

expect walk_to(gap, { x: 10, z: 32 }, { x: 10, z: 58 }, 0).is_ok()
expect walk_to(gap, { x: 10, z: 32 }, { x: 10, z: 58 }, 1) == Err(Other(Blocked))
expect Ways.path(gap, { from: { x: 10, z: 32 }, goal: { x: 10, z: 58 }, class: 1 }) == Err(NoWay)
expect {
	(a, b) = (gap.spot(Ground.nowhere, { x: 10, z: 32 }), gap.spot(Ground.nowhere, { x: 10, z: 58 }))
	gap.reaches(a, b, 0) and !gap.reaches(a, b, 1) and gap.reaches(b, b, 1)
}

# A goal in a house leads to its outline.
expect {
	ground = sample.build(box_house(10, 46, 16, 52)).0
	match walk_to(ground, { x: 50, z: 5 }, { x: 13, z: 49 }, 0) {
		Ok(w) => w.at.x > 9 and w.at.x < 33 and w.at.z > 30 and w.at.z < 53 and match ground.line(Ground.nowhere, w.at, { x: 13, z: 49 }, 0) {
			Shut(s) => ground.house(s.wall) == Ok(0)
			Open(_) => False
		}
		Err(_) => False
	}
}

# A goal in a house with others on all sides leads to the outline of those.
expect {
	around = [box_house(6, 42, 18, 46), box_house(6, 50, 18, 54), box_house(6, 46, 10, 50), box_house(14, 46, 18, 50)]
	ground = around.fold(sample.build(box_house(10, 46, 14, 50)).0, |g, h| g.build(h).0)
	match walk_to(ground, { x: 50, z: 5 }, { x: 12, z: 48 }, 0) {
		Ok(w) => w.metres < 80 and w.at.x > 5 and w.at.x < 28
		Err(_) => False
	}
}

# A unit in a house that was built upon it gets out and away.
expect {
	ground = sample.build(box_house(4, 4, 12, 12)).0
	walk_to(ground, { x: 7, z: 8 }, { x: 20, z: 60 }, 0).is_ok()
}

# A wall across a bridge: units in it come out at its long sides in a few steps and stay out.
expect {
	banks = sample.build(box_house(0, 44, 8, 60)).0.build(box_house(20, 44, 28, 60)).0
	shut = banks.build(box_house(6, 50, 22, 53)).0
	(ways, route) = one_field(shut, { x: 14, z: 62 }, 0)
	[{ x: 8.1, z: 51 }, { x: 8.3, z: 52.8 }, { x: 14, z: 51 }, { x: 19.9, z: 50.2 }, { x: 19.8, z: 52 }].all(
		|from| {
			var $at = from
			var $spot = shut.spot(Ground.nowhere, from)
			var $aim = Ways.no_aim
			var $in = 0.U64
			var $n = 0.U64
			while $n < 60 {
				(ahead, aim) = ways.follow(shut, route, $aim, $spot, $at)
				next = match ahead {
					Go(d) => shut.step($spot, $at, { x: $at.x + d.x * 0.1, z: $at.z + d.z * 0.1 }, 0)
					_ => { spot: $spot, at: $at }
				}
				($aim, $spot, $at, $n) = (aim, next.spot, next.at, $n + 1)
				$in = if (shut.percent($spot, 0) == 0) $n else $in
			}
			$in < 30
		},
	)
}

# The way out of a wall leads to a side, away from its end at the next wall.
expect {
	bank = sample.build(box_house(0, 44, 8, 60)).0
	shut = bank.build(box_house(6, 50, 22, 53)).0
	(ways, route) = one_field(shut, { x: 14, z: 48 }, 0)
	match ways.way(shut, route, shut.spot(Ground.nowhere, { x: 8.05, z: 51 }), { x: 8.05, z: 51 }) {
		Go(d) => d.x > 0.18 and d.z < 0
		_ => False
	}
}

# A wide unit around which walls were built, with too little room for it: no way leads out, and it does not
# push against them.
expect {
	walls = [box_house(6, 46, 14, 49), box_house(6, 51, 14, 54), box_house(6, 49, 9, 51), box_house(11, 49, 14, 51)]
	ground = walls.fold(sample, |g, h| g.build(h).0)
	(ways, route) = one_field(ground, { x: 50, z: 5 }, 1)
	spot = ground.spot(Ground.nowhere, { x: 10, z: 50 })
	ways.way(ground, route, spot, { x: 10, z: 50 }) == Blocked and !ground.reaches(spot, ground.spot(Ground.nowhere, { x: 50, z: 5 }), 1)
}

# A unit that gets no nearer to its place, such as one in a crowd, looks anew in 8 calls.
expect {
	at_start = { x: 22, z: 32 }
	spot = sample.spot(Ground.nowhere, at_start)
	(ways, route) = one_field(sample, { x: 43, z: 32 }, 0)
	(_, first) = ways.follow(sample, route, Ways.no_aim, spot, at_start)
	calls = List.repeat({}, 9).fold(
		{ aim: first, list: [] },
		|c, _| {
			(_, aim) = ways.follow(sample, route, c.aim, spot, at_start)
			{ aim, list: c.list.append(aim.calls) }
		},
	).list
	first.far > 0.3 and calls.contains(7) and calls.contains(0)
}

# A unit looks anew when its field changes, and not before.
expect {
	(at_start, goal) = ({ x: 12, z: 32 }, { x: 43, z: 32 })
	spot = sample.spot(Ground.nowhere, at_start)
	(ways, route) = one_field(sample, goal, 0)
	(_, aim) = ways.follow(sample, route, Ways.no_aim, spot, at_start)
	(_, kept) = ways.follow(sample, route, aim, spot, at_start)
	other = sample.build(box_house(16, 20, 20, 60)).0
	mended = ways.work(other, Ways.all)
	(_, new) = mended.follow(other, route, kept, spot, at_start)
	kept.calls == 1 and new.calls == 0
}

# The places at a house are beside it, in reach, and not all the same.
expect {
	(ground, number) = sample.build(box_house(10, 46, 16, 52))
	from = { spot: ground.spot(Ground.nowhere, { x: 30, z: 60 }), at: { x: 30, z: 60 } }
	places = [0.U32, 1, 2, 3, 4].map(|n| ground.beside(number, from, n, 0) ?? { x: 13, z: 49 })
	outside = |p| p.x < 10 or p.x > 16 or p.z < 46 or p.z > 52
	at_wall = |p| p.x > 9.4 and p.x < 16.6 and p.z > 45.4 and p.z < 52.6
	places.all(|p| outside(p) and at_wall(p)) and places.get(0) != places.get(1) and ground.beside(number, from, 5, 0) == ground.beside(number, from, 0, 0)
}

# A house in a yard without a gate: nobody gets to it.
expect {
	ground = sample.build(box_house(10, 50, 12, 52)).0
	walled = [box_house(6, 46, 7, 56), box_house(15, 46, 16, 56), box_house(6, 46, 16, 47), box_house(6, 55, 16, 56)].fold(ground, |g, h| g.build(h).0)
	from = { spot: walled.spot(Ground.nowhere, { x: 30, z: 60 }), at: { x: 30, z: 60 } }
	walled.beside(0, from, 0, 0) == Err(NoRoom) and walled.beside(1, from, 0, 0).is_ok()
}

# A house that came and went leaves the ground and the field as they were.
expect {
	goal = { x: 8, z: 58 }
	(ways, route) = one_field(sample, goal, 0)
	(ground, number) = sample.build(box_house(4, 40, 20, 44))
	built = ways.work(ground, Ways.all)
	(new_ways, new_route) = one_field(ground, goal, 0)
	back = ground.clear(number)
	cleared = built.work(back, Ways.all)
	times(built, ground, route) == times(new_ways, ground, new_route)
		and times(built, ground, route) != times(ways, sample, route)
		and times(cleared, back, route) == times(ways, sample, route)
		and costs_at(back) == costs_at(sample)
}

# The order of houses that touch, cross and share a side does not count.
expect {
	list = [box_house(4, 44, 10, 50), box_house(10, 44, 16, 50), box_house(8, 48, 12, 60), { corners: [{ x: 16, z: 44 }, { x: 16, z: 50 }, { x: 20.5, z: 47.3 }], kind: 1 }]
	one = list.fold(sample, |g, h| g.build(h).0)
	other = list.fold_rev(sample, |h, g| g.build(h).0)
	goal = { x: 60, z: 60 }
	(w1, r1) = one_field(one, goal, 0)
	(w2, r2) = one_field(other, goal, 0)
	costs_at(one) == costs_at(other) and times(w1, one, r1) == times(w2, other, r2)
}

# Where two houses of one kind lie over each other, the same one counts in both orders.
expect {
	(a, b) = (box_house(4, 44, 10, 50), box_house(6, 46, 12, 52))
	(one, other) = (sample.build(a).0.build(b).0, sample.build(b).0.build(a).0)
	number = |g| g.house(g.spot(Ground.nowhere, { x: 8, z: 48 })) ?? 9
	number(one) + number(other) == 1
}

# A house that crossed a side of the map leaves no point there.
expect {
	(ground, number) = sample.build(box_house(20.3, 27.7, 27.9, 36.2))
	costs_at(ground) != costs_at(sample) and costs_at(ground.clear(number)) == costs_at(sample)
}

# Corners outside of the map, less than three corners, and a number that has no house.
expect {
	(ground, _) = sample.build({ corners: [{ x: -9, z: -9 }, { x: 9, z: -9 }, { x: 9, z: 9 }, { x: -9, z: 9 }], kind: 0 })
	(none, _) = sample.build({ corners: [{ x: 9, z: 9 }, { x: 9, z: 9 }], kind: 0 })
	pace_at(ground, 12, 12, 0) == 1 and ground.percent(ground.spot(Ground.nowhere, { x: 5, z: 5 }), 0) == 0 and costs_at(none) == costs_at(sample) and costs_at(sample.clear(7)) == costs_at(sample)
}

# A yard is slow and not shut. In a place with two houses the higher kind counts.
expect {
	yard = sample.build({ ..box_house(4, 44, 10, 50), kind: 1 }).0
	both = yard.build(box_house(4, 44, 7, 50)).0
	pace_at(yard, 5, 47, 0) == 0.4 and pace_at(both, 5, 47, 0) == 0.4 and pace_at(both, 9, 47, 0) == 0.4
}

# Snow slows at once, the ways follow at `renew`, and it goes at a smaller amount than it came.
snowy : Ground
snowy = sample.amounts("snow", [[100, 100], [50, 50]], [{ from: 3, until: 2 }])

north : Ground.Area
north = { x0: 0, z0: 0, x1: 20, z1: 20 }

expect pace_at(snowy.add("snow", north, 2), 10, 10, 0) == 1 and pace_at(snowy.add("snow", north, 3), 10, 10, 0) == 0.5
expect {
	fallen = snowy.add("snow", north, 3)
	pace_at(fallen.add("snow", north, -1), 10, 10, 0) == 0.5 and pace_at(fallen.add("snow", north, -2), 10, 10, 0) == 1 and pace_at(fallen, 30, 10, 0) == 1
}
expect {
	fallen = snowy.add("snow", north, 3)
	time = |g| match g.line(Ground.nowhere, { x: 2, z: 4 }, { x: 12, z: 4 }, 0) {
		Open(o) => o.time
		Shut(_) => 0
	}
	near_to(time(fallen), 10, 0.01) and near_to(time(fallen.renew()), 20, 0.01) and near_to(time(fallen.renew().add("snow", north, -3).renew()), 10, 0.01)
}

# A small area changes the cell around its middle.
expect {
	trodden = snowy.add("snow", { x0: 10.9, z0: 10.9, x1: 11.1, z1: 11.1 }, 3)
	pace_at(trodden, 11, 11, 0) == 0.5 and pace_at(trodden, 13, 11, 0) == 1
}

# A layer multiplies, `lay_on` changes a part of it, and `explain` says why.
expect {
	hilly = sample.layer("slope", [[100, 100], [80, 50]], |p| if (p.x > 40) 1 else 0)
	laid = hilly.lay_on("slope", { x0: 40, z0: 0, x1: 64, z1: 64 }, 0)
	spot = hilly.spot(Ground.nowhere, { x: 60, z: 30 })
	near_to(pace_at(hilly, 60, 30, 0), 0.8, 0.0001) and pace_at(hilly, 10, 10, 0) == 1 and pace_at(laid, 60, 30, 0) == 1
		and hilly.explain(spot, { x: 60, z: 30 }, 1) == [{ layer: "areas", kind: 0, percent: 100, only: False }, { layer: "slope", kind: 1, percent: 50, only: False }]
}

# The fields follow `lay_on`.
expect {
	hilly = sample.layer("slope", [[100, 100], [50, 50]], |_| 0)
	goal = { x: 8, z: 58 }
	(ways, route) = one_field(hilly, goal, 0)
	laid = hilly.lay_on("slope", { x0: 0, z0: 20, x1: 24, z1: 50 }, 1)
	(anew, new_route) = one_field(laid, goal, 0)
	mended = ways.work(laid, Ways.all)
	times(mended, laid, route) == times(anew, laid, new_route) and times(mended, laid, route) != times(ways, hilly, route)
}

# A share of the work: `Wait` until the field is complete.
expect {
	goal = { x: 8, z: 58 }
	(asked, route) = Ways.new({ slots: 1 }).want(sample, { goal, reach: 0, class: 0 })
	some = asked.work(sample, 5)
	at_start = { x: 60, z: 5 }
	spot = sample.spot(Ground.nowhere, at_start)
	done = some.work(sample, Ways.all)
	asked.way(sample, route, spot, at_start) == Wait and some.way(sample, route, spot, at_start) == Wait and !some.idle(sample) and done.idle(sample) and match done.way(sample, route, spot, at_start) {
		Go(_) => True
		_ => False
	}
}

# Goals with an open line at most `reach` apart share a field, others and other classes do not.
expect {
	ways = Ways.new({ slots: 4 })
	(w1, a) = ways.want(sample, { goal: { x: 8, z: 58 }, reach: 2, class: 0 })
	(w2, b) = w1.want(sample, { goal: { x: 9, z: 58 }, reach: 2, class: 0 })
	(w3, c) = w2.want(sample, { goal: { x: 12, z: 58 }, reach: 2, class: 0 })
	(_, d) = w3.want(sample, { goal: { x: 8, z: 58 }, reach: 2, class: 1 })
	a == b and a != c and a != d and c != d
}

# Goals near each other with a wall between them have fields of their own.
expect {
	ground = sample.build(box_house(4, 44, 20, 45)).0
	(w1, a) = Ways.new({ slots: 2 }).want(ground, { goal: { x: 12, z: 43.4 }, reach: 3, class: 0 })
	(_, b) = w1.want(ground, { goal: { x: 12, z: 45.6 }, reach: 3, class: 0 })
	a != b
}

# A slot with a new goal shows nothing of the last one before the new field is complete.
expect {
	(ways, _) = one_field(sample, { x: 8, z: 58 }, 0)
	(asked, route) = ways.work(sample, 0).work(sample, 0).want(sample, { goal: { x: 60, z: 60 }, reach: 0, class: 0 })
	some = asked.work(sample, 5)
	route != Ways.no_route and some.arrows(sample, route).is_empty() and some.way(sample, route, sample.spot(Ground.nowhere, { x: 20, z: 5 }), { x: 20, z: 5 }) == Wait
}

# With no free slot a new goal waits, then takes the one that nobody asked for longest.
expect {
	want = |ways, x| ways.want(sample, { goal: { x, z: 5 }, reach: 0, class: 0 })
	(w1, a) = want(Ways.new({ slots: 1 }), 5)
	(w2, b) = want(w1, 10)
	(w3, c) = want(w2.work(sample, 0).work(sample, 0).work(sample, 0), 10)
	spot = sample.spot(Ground.nowhere, { x: 40, z: 5 })
	b == Ways.no_route and c != Ways.no_route and w2.way(sample, a, spot, { x: 40, z: 5 }) != Gone and w3.way(sample, a, spot, { x: 40, z: 5 }) == Gone and w3.way(sample, Ways.no_route, spot, { x: 40, z: 5 }) == Gone
}

# `lead` asks for a field only when a wall is in the way.
expect {
	ways = Ways.new({ slots: 1 })
	at_start = { x: 12, z: 32 }
	spot = sample.spot(Ground.nowhere, at_start)
	(free, near) = ways.lead(sample, spot, at_start, { goal: { x: 12, z: 50 }, reach: 0, class: 0 })
	(asked, wait) = ways.lead(sample, spot, at_start, { goal: { x: 43, z: 32 }, reach: 0, class: 0 })
	near == Near and wait == Wait and free.idle(sample) and !asked.idle(sample)
}

# A ground for a changed map takes the houses, the amounts and the routes of the old one, and equals the
# ground of a game that had this map from its start.
expect {
	played : Ground -> Ground
	played = |g| g.amounts("snow", [[100, 100], [50, 50]], [{ from: 3, until: 2 }]).build(box_house(4, 44, 10, 50)).0.build(box_house(10, 44, 16, 50)).0.clear(0).add("snow", { x0: 0, z0: 30, x1: 20, z1: 40 }, 3)
	old = played(sample)
	fresh = sample.layer("slope", [[100, 100], [50, 50]], |at| if (at.x < 30) 1 else 0)
	next = fresh.amounts("snow", [[100, 100], [50, 50]], [{ from: 3, until: 2 }]).taking(old)
	(ways, route) = one_field(old, { x: 8, z: 58 }, 0)
	(_, kept) = Ways.saved(ways, old)
	(always, same_route) = one_field(played(fresh).renew(), { x: 8, z: 58 }, 0)
	times(Ways.restored(next, kept), next, route) == times(always, played(fresh).renew(), same_route)
		and times(ways, old, route) != times(always, played(fresh).renew(), same_route)
		and next.build(box_house(20, 50, 22, 52)).1 == 0
		and fresh.taking(old).house(fresh.taking(old).spot(Ground.nowhere, { x: 13, z: 47 })) == Ok(1)
}

# A save gives the same ground and the same ways, also in the middle of changes. A save that does not fit is
# refused.
expect {
	goal = { x: 8, z: 58 }
	hilly = |g| g.layer("slope", [[100, 100], [50, 50]], |_| 0).amounts("snow", [[100, 100], [50, 50]], [{ from: 3, until: 2 }])
	first = hilly(sample).build(box_house(4, 44, 10, 50)).0.build(box_house(10, 44, 16, 50)).0
	(ways, route) = one_field(first, goal, 0)
	made = first.clear(0).lay_on("slope", north, 1).add("snow", { x0: 0, z0: 30, x1: 20, z1: 40 }, 3)
	# The amounts have changed and the field has work left.
	(ground, g) = made.saved()
	(went_on, w) = Ways.saved(ways, ground)
	match hilly(sample).restored(g) {
		Ok(ground2) => {
			ways2 = Ways.restored(ground2, w)
			times(went_on, ground, route) == times(ways2, ground2, route)
				and times(went_on, ground, route) != times(ways, first, route)
				and ground2.build(box_house(20, 50, 22, 52)).1 == ground.build(box_house(20, 50, 22, 52)).1
				and sample.restored(g).is_err()
				and hilly(sample).restored({ ..g, free: [1] }).is_err()
		}
		Err(_) => False
	}
}

# An order over the border of land and water ends at the nearest place on the own side, with the own width.
expect {
	ship = to_the_end(sea, { x: 28, z: 28 }, { x: 60, z: 32 }, 1)
	man = to_the_end(sea, { x: 60, z: 60 }, { x: 36, z: 32 }, 0)
	near_to(ship.x, 38, 0.1) and near_to(ship.z, 32, 1) and near_to(man.x, 40.3, 0.1) and near_to(man.z, 32, 1)
}

# `Near` says that a unit walks straight on to its goal, here until a wall holds it.
to_the_end : Ground, Ground.Point, Ground.Point, U32 -> Ground.Point
to_the_end = |ground, from, goal, class| match walk_to(ground, from, goal, class) {
	Ok(w) => List.repeat({}, 300).fold(
		{ spot: ground.spot(Ground.nowhere, w.at), at: w.at },
		|u, _| {
			(x, z) = (goal.x - u.at.x, goal.z - u.at.z)
			ground.step(u.spot, u.at, { x: u.at.x + x / long({ x, z }) * 0.2, z: u.at.z + z / long({ x, z }) * 0.2 }, class)
		},
	).at
	Err(_) => { x: 0, z: 0 }
}

# Where to go ashore. Without land that the class reaches there is none.
expect {
	ship = { spot: Ground.nowhere, at: { x: 28, z: 28 }, class: 1 }
	man = { spot: Ground.nowhere, at: { x: 60, z: 32 }, class: 0 }
	match sea.landing(ship, man) {
		Ok(l) => near_to(l.ship.x, 37.9, 0.05) and near_to(l.land.x, 40.4, 0.05) and near_to(l.land.z, 32, 1.5) and l.ship.z == l.land.z and sea.landing(ship, ship) == Err(NoRoom)
		Err(_) => False
	}
}

# A yard with a wall around it is no place to go ashore for those who want to go further.
expect {
	yard = [box_house(43, 24, 44, 40), box_house(40, 23, 44, 24), box_house(40, 40, 44, 41)].fold(sea, |g, h| g.build(h).0)
	match yard.landing({ spot: Ground.nowhere, at: { x: 28, z: 28 }, class: 1 }, { spot: Ground.nowhere, at: { x: 60, z: 32 }, class: 0 }) {
		Ok(l) => l.land.x < 40 and yard.reaches(yard.spot(Ground.nowhere, l.land), yard.spot(Ground.nowhere, { x: 60, z: 32 }), 0)
		Err(_) => False
	}
}

# Ice lets men over the water and stops ships.
expect {
	iced = sea.lay_on("ice", { x0: 0, z0: 0, x1: 64, z1: 64 }, 1)
	match walk_to(iced, { x: 12, z: 32 }, { x: 43, z: 32 }, 0) {
		Ok(w) => w.metres < 32 and iced.percent(iced.spot(Ground.nowhere, { x: 32, z: 32 }), 1) == 0 and pace_at(iced, 32, 32, 0) == 0.6
		Err(_) => False
	}
}

# The arrows of a debug picture: one at each corner with a way, of length 1.
expect {
	(ways, route) = one_field(sample, { x: 8, z: 58 }, 0)
	arrows = ways.arrows(sample, route)
	arrows.len() > 20 and arrows.all(|a| near_to(a.dir.x * a.dir.x + a.dir.z * a.dir.z, 1, 0.001) and a.time > 0) and ways.arrows(sample, Ways.no_route).is_empty()
}

# A change that is older than the ones the ground keeps starts the field again.
expect {
	goal = { x: 8, z: 58 }
	(ways, route) = one_field(sample, goal, 0)
	later = List.repeat({}, 70).fold(
		sample.build(box_house(2, 30, 22, 34)).0,
		|g, _| {
			(built, number) = g.build(box_house(4, 44, 10, 50))
			built.clear(number)
		},
	)
	(anew, new_route) = one_field(later, goal, 0)
	times(ways.work(later, Ways.all), later, route) == times(anew, later, new_route) and later.change(0, 0) == Err(Old) and later.change(later.version() - 1, 0).is_ok()
}

# A slope: slower uphill, a little slower on a steep way down.
expect Ground.slope_pace(0) == 1 and near_to(Ground.slope_pace(0.2), 0.6, 0.0001) and Ground.slope_pace(1) == 0.4 and Ground.slope_pace(-0.1) == 1 and Ground.slope_pace(-2) == 0.7
