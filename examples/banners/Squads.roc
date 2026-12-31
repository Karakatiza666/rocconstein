import navgrid.Flows
import navgrid.Grid
import ranks.Ranks
import rb.Near
import rb.Store
import Land
import Things
import World

## What the squads do in a step: they look for enemies, lose and find their courage, move, and
## give the order to fire. The men follow in `Fight`.
Squads :: [].{

	## A squad below this morale runs away, and below `shaken` its ranks are uneven.
	breaks : F32
	breaks = 0.3

	shaken : F32
	shaken = 0.65

	step : World.State -> World.State
	step = |w| {
		{ base, army: { men, squads, fallen, seats }, field: { grid, flows, near }, talk: { briefs, tallies, orders, hits, shots, noises, dress, dresser } } = w
		known = squads.fold(blank(briefs, 0), |l, id, s| l.set(s.number.to_u64(), brief(id, s)) ?? [])
		(squads1, out) = squads.each_out(
			{ flows, noises, dress },
			|id, s, sum| {
				eyes = { tick: base.tick, tally: tallies.get(s.number.to_u64()) ?? World.no_tally, arms: World.arms(base.arms, s.side, s.role), known, near, men, grid, forms: base.forms }
				live(id, s, sum, eyes)
			},
		)
		{ base, army: { men, squads: squads1, fallen, seats }, field: { grid, flows: out.flows, near }, talk: { briefs: known, tallies, orders, hits, shots, noises: out.noises, dress: out.dress, dresser } }
	}

	## Give the men of the squads in `dress` their places.
	dressed : World.State -> World.State
	dressed = |w| {
		{ base, army: { men, squads, fallen, seats }, field, talk: { briefs, tallies, orders, hits, shots, noises, dress, dresser } } = w
		(men1, seats1, dresser1) = seated_all(men, seats, dresser, squads, dress)
		{ base, army: { men: men1, squads, fallen, seats: seats1 }, field, talk: { briefs, tallies, orders, hits, shots, noises, dress: dress.clear(), dresser: dresser1 } }
	}
}

Out : { flows : Flows, noises : List(World.Noise), dress : List(Store.Id) }

Eyes : { tick : U32, tally : World.Tally, arms : World.Arms, known : List(World.Brief), near : Near.Within, men : Store(Things.Man), grid : Grid, forms : List(World.FormRow) }

blank : List(World.Brief), U64 -> List(World.Brief)
blank = |l, i| if (i == l.len()) l else blank(l.set(i, Nobody) ?? [], i + 1)

brief : Store.Id, Things.Squad -> World.Brief
brief = |id, s| Known({ id, side: s.side, role: s.role, x: s.x, z: s.z, half: Things.half_width(s.shape), men: s.men, broken: s.broken, morale: s.morale })

live : Store.Id, Things.Squad, Out, Eyes -> (Things.Squad, Out)
live = |id, s0, out, eyes| {
	s1 = if ((eyes.tick + s0.number // 2) % look_every == 0) looked(s0, eyes) else s0
	(s2, out1) = hearted(id, s1, out, eyes)
	(s3, out2) = tasked(id, s2, out1, eyes)
	(s4, out3) = moved(id, s3, out2, eyes)
	(s5, out4) = tidied(id, s4, out3, eyes)
	volleyed(s5, out4, eyes)
}

# The steps between two looks for enemies. The squads with the numbers 2n and 2n + 1 are of both
# sides and look in the same step, so that no side sees the other first.
look_every : U32
look_every = 4

# The squad of the nearest enemy.
looked : Things.Squad, Eyes -> Things.Squad
looked = |s, eyes| {
	others = eyes.arms.foes
	match eyes.near.nearest3({ x: s.x, y: s.y, z: s.z, r: 60, marks: others }, |_| True) {
		Ok({ id, distance, .. }) => {
			foe = eyes.men.get(id).map_ok(|m| m.squad) ?? Store.Id.none
			{ ..s, foe, reach: distance, met: if (s.met == 0 and distance < 45) eyes.tick else s.met }
		}
		Err(None) => { ..s, foe: Store.Id.none, reach: 1000, met: 0 }
	}
}

noise : Out, Things.Squad, [Volley, Clash, Broke, Rallied] -> Out
noise = |{ flows, noises, dress }, s, what| { flows, noises: noises.append({ what, x: s.x, y: s.y, z: s.z }), dress }

dress_later : Out, Store.Id -> Out
dress_later = |{ flows, noises, dress }, id| { flows, noises, dress: dress.append(id) }

# Courage comes back when nobody falls, faster with an officer and a drummer. Friends who run
# nearby take it away. A squad that lost many men has less of it. Who runs away once can come back
# in order. The second time he goes home, so a battle ends.
hearted : Store.Id, Things.Squad, Out, Eyes -> (Things.Squad, Out)
hearted = |id, s, out, eyes| {
	most = (0.35 + 0.8 * s.men.to_f32() / s.whole.to_f32()).min(1)
	calm = eyes.tick > s.lost + 80 or s.lost == 0
	gain = if (s.broken) (if (s.reach > 30) 0.035 else 0) else if (calm) 0.012 + (if (s.drummer) 0.01 else 0) + (if (s.officer) 0.008 else 0) else 0
	fear = if ((eyes.tick + s.number // 2) % look_every == 0) runners(id, s, eyes.known) * 0.012 * look_every.to_f32() else 0
	morale = (s.morale + (gain - fear) * World.dt).max(0).min(most.max(0.2))
	if !s.broken and morale < Squads.breaks {
		({ ..s, morale: morale.min(0.15), broken: True, routs: s.routs + 1, hold: False, task: Stand, charges: False }, noise(out, s, Broke))
	} else if s.broken and s.routs < 2 and morale >= 0.5 and s.reach > 40 and s.men * 4 > s.whole {
		look = { x: 0 - s.dx, z: 0 - s.dz }
		shape = World.shape(eyes.forms, s.form, s.men)
		({ ..s, morale, broken: False, task: Stand, goal: { x: s.x, z: s.z }, dx: look.x, dz: look.z, front: look, shape, ragged: False }, dress_later(noise(out, s, Rallied), id))
	} else {
		({ ..s, morale }, out)
	}
}

# The other squads of the side within 35 m that run.
runners : Store.Id, Things.Squad, List(World.Brief) -> F32
runners = |id, s, known|
	known.fold(
		0.F32,
		|n, b| match b {
			Known(k) if k.broken and k.id != id and k.side == s.side and (k.x - s.x) * (k.x - s.x) + (k.z - s.z) * (k.z - s.z) < 1225 => n + 1
			_ => n
		},
	)

known_of : List(World.Brief), Store.Id -> World.Brief
known_of = |known, id|
	known.find_first(
		|b| match b {
			Known(k) => k.id == id
			Nobody => False
		},
	) ?? Nobody

# The way home: the edge of the map of the side, 0 to 3 for north, south, west and east.
away : F32, F32, U32 -> Grid.Point
away = |x, z, edge|
	match edge {
		0 => { x, z: 3 }
		1 => { x, z: 509 }
		2 => { x: 3, z }
		_ => { x: 509, z }
	}

# From the task to `goal`, `moves` and `charges`.
tasked : Store.Id, Things.Squad, Out, Eyes -> (Things.Squad, Out)
tasked = |id, s, out, eyes|
	if s.broken {
		# The way home is the edge of the map behind the start.
		({ ..s, goal: away(s.x, s.z, eyes.arms.edge), moves: True, charges: False }, out)
	} else {
		match s.task {
			Stand => turned(id, { ..s, moves: s.x != s.goal.x or s.z != s.goal.z, charges: False }, out, eyes)
			March =>
				if s.x == s.goal.x and s.z == s.goal.z {
					({ ..s, task: Stand, dx: s.front.x, dz: s.front.z, moves: False, charges: False }, dress_later(out, id))
				} else {
					({ ..s, moves: True, charges: False }, out)
				}
			Attack(foe) =>
				match known_of(eyes.known, foe) {
					Known(k) if !k.broken =>
						if s.role == Musket and s.foe == foe and s.reach < eyes.arms.far * 0.85 {
							here = { x: s.x, z: s.z }
							turned(id, { ..s, goal: here, moves: False, charges: False }, out, eyes)
						} else {
							({ ..s, goal: { x: k.x, z: k.z }, moves: True, charges: s.role == Pike and s.reach < 16 + Things.half_width(s.shape) * 0.3 }, out)
						}
					_ => ({ ..s, task: Stand, goal: { x: s.x, z: s.z }, front: { x: s.dx, z: s.dz }, moves: False, charges: False }, dress_later(out, id))
				}
		}
	}

# A squad that stands turns to an enemy who is near but not in front of it.
turned : Store.Id, Things.Squad, Out, Eyes -> (Things.Squad, Out)
turned = |id, s, out, eyes| {
	sees = s.reach < (if (s.role == Musket) eyes.arms.far + 5 else 24)
	if s.moves or s.hold or !sees or s.form == Hollow or (eyes.tick + s.number // 2) % (5 * look_every) != 0 {
		(s, out)
	} else {
		match known_of(eyes.known, s.foe) {
			Known(k) => {
				(x, z) = (k.x - s.x, k.z - s.z)
				far = (x * x + z * z).sqrt().max(0.01)
				ahead = (x * s.dx + z * s.dz) / far
				# When the enemy squad is among the men, the direction to its middle means nothing.
				if ahead > 0.6 or far < 8 {
					(s, out)
				} else {
					({ ..s, dx: x / far, dz: z / far, front: { x: x / far, z: z / far } }, dress_later(out, id))
				}
			}
			Nobody => (s, out)
		}
	}
}

# A march keeps the look of its order when it is short or goes about that way. On another way the
# squad looks ahead, and near the end it takes its look. To look back, each man turns, not the line.
# The pose goes toward the goal: straight when both wings have a free line, else along a field.
moved : Store.Id, Things.Squad, Out, Eyes -> (Things.Squad, Out)
moved = |id, s, out, eyes|
	if !s.moves {
		({ ..s, route: Flows.no_route }, out)
	} else {
		{ flows, noises, dress } = out
		at = { x: s.x, z: s.z }
		half = Things.half_width(s.shape)
		wing = |p, side| { x: p.x - side * half * s.dz, z: p.z + side * half * s.dx }
		free = eyes.grid.open(at, s.goal) and eyes.grid.open(wing(at, 1), s.goal) and eyes.grid.open(wing(at, -1), s.goal)
		(flows1, route) = if (free) (flows, Flows.no_route) else flows.want(eyes.grid, { goal: s.goal, reach: 0 })
		way = if (free) Near else flows1.way(eyes.grid, route, at)
		t = eyes.tally
		held = t.fights * 6 > t.men
		quick = if (s.broken) 1.8 else if (s.charges) 1.6 else if (s.form == Column) 1.2 else 1.F32
		# A squad is no quicker than its men on the slowest ground under it can follow (they have
		# 1.6 times its speed, and 1.33 in a column), so that it keeps its ranks.
		under = Ranks.under(eyes.grid, s.pose(), { wide: half, deep: Things.half_depth(s.shape), reserve: 1.2 }, 0)
		slope = Grid.slope_pace(Land.height(s.x + s.dx, s.z + s.dz) - s.y)
		speed = under * slope * if (held and !s.broken) 0.3 else if (s.broken or s.charges) eyes.arms.speed * quick else Ranks.pace(eyes.arms.speed * quick, t.late, t.men)
		(x, z) = (s.goal.x - s.x, s.goal.z - s.z)
		left = (x * x + z * z).sqrt().max(0.01)
		keeps_look = s.task == March and free and (left < 25 or x * s.front.x + z * s.front.z > 0.7 * left)
		look = if (keeps_look) s.front else if (free) { x: x / left, z: z / left } else { x: s.dx, z: s.dz }
		behind = !s.broken and !s.charges and left > 4 and look.x * s.dx + look.z * s.dz < -0.2
		start = if (behind) { x: s.x, z: s.z, dx: 0 - s.dx, dz: 0 - s.dz } else s.pose()
		pose = if (keeps_look) Ranks.shift(start, { to: s.goal, look, speed, turn: 1.6 * under, dt: World.dt }) else Ranks.march(start, { way, to: s.goal, speed, turn: 1.6 * under, dt: World.dt })
		({ ..s, x: pose.x, z: pose.z, y: Things.ground({ x: pose.x, z: pose.z }), dx: pose.dx, dz: pose.dz, route }, { flows: flows1, noises, dress: if (behind) dress.append(id) else dress })
	}

# After a fight the men close the gaps in a shape that fits their number.
tidied : Store.Id, Things.Squad, Out, Eyes -> (Things.Squad, Out)
tidied = |id, s, out, eyes|
	if s.ragged and !s.broken and !s.moves and eyes.tick > s.lost + 100 and eyes.tally.fights == 0 {
		({ ..s, shape: World.shape(eyes.forms, s.form, s.men), ragged: False }, dress_later(out, id))
	} else {
		(s, out)
	}

# The ranks fire one after the other, so that a part of the squad is always loaded.
volleyed : Things.Squad, Out, Eyes -> (Things.Squad, Out)
volleyed = |s, out, eyes| {
	t = eyes.tally
	ready = s.role == Musket and !s.broken and !s.moves and s.reach <= eyes.arms.far and eyes.tick >= s.next and t.late * 3 < t.men and t.fights * 6 < t.men
	if ready {
		ranks = match s.shape {
			Block(b) => b.ranks.min(3)
			Square(q) => q.ranks
		}
		slow = 1 + 0.6 * (1 - s.morale)
		pause = ((eyes.arms.reload + 34).to_f32() / ranks.to_f32() * slow).floor_to_u32_try() ?? 60
		({ ..s, volley: eyes.tick, rank: (s.rank + 1) % ranks, next: eyes.tick + pause }, out)
	} else if s.volley > 0 and eyes.tick == s.volley + aim_steps {
		(s, noise(out, s, Volley))
	} else {
		(s, out)
	}
}

# From the order to fire to the first shot.
aim_steps : U32
aim_steps = 16

# A `for` over `dress` copies these lists, a `fold` does not.
seated_all : Store(Things.Man), List(Store.Id), World.Dresser, Store(Things.Squad), List(Store.Id) -> (Store(Things.Man), List(Store.Id), World.Dresser)
seated_all = |men, seats, dresser, squads, dress|
	dress.fold(
		(men, seats, dresser),
		|(men1, seats1, dresser1), id|
			match squads.get(id) {
				Err(_) => (men1, seats1, dresser1)
				Ok(s) => seated(men1, seats1, dresser1, s)
			},
	)

# The men who hold a number of the squad take the places of its shape.
seated : Store(Things.Man), List(Store.Id), World.Dresser, Things.Squad -> (Store(Things.Man), List(Store.Id), World.Dresser)
seated = |men, seats, { desk, called }, s| {
	base = s.number.to_u64() * World.room
	var $seats = seats
	var $called = called.clear()
	var $desk = desk.clear()
	var $i = 0.U64
	while $i < World.room {
		id = $seats.get(base + $i) ?? Store.Id.none
		match men.get(id) {
			Ok(m) => {
				$called = $called.append(id)
				$desk = $desk.stand({ x: m.x, z: m.z })
			}
			Err(_) => {}
		}
		$seats = $seats.set(base + $i, Store.Id.none) ?? []
		$i = $i + 1
	}
	$desk = $desk.assign(s.shape, s.pose())
	var $men = men
	var $k = 0.U64
	while $k < $called.len() {
		id = $called.get($k) ?? Store.Id.none
		number = $desk.number($k)
		$men = $men.update(id, |m| { ..m, number })
		$seats = $seats.set(base + number.to_u64(), id) ?? []
		$k = $k + 1
	}
	($men, $seats, { desk: $desk, called: $called })
}
