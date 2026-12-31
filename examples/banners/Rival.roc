import math.Random
import navgrid.Grid
import navgrid.Sight
import rb.Store
import scene.Ref
import scene.Table
import Aim
import Deed
import Guns
import Order
import Things
import Town
import World

## The computer of a war with towns. It reads its own town and soldiers, and of the other side
## only what `Sight` shows to its side, and what it saw before. It says the orders of a player
## (`Order`, with `Deed` for the town), which `War` obeys, so a replay or another machine needs
## nothing for it.
##
## It thinks about one matter in a step, so that its work is small in each: it looks, it rules its
## town, it sends its peasants to work, and it leads one half of its squads after the other. The
## side 0 thinks in even steps and the side 1 in odd ones.
Rival :: [].{

	## What a level of the plans says, with the numbers of the rows of a nation.
	Plan : { knobs : Aim.Knobs, builds : List(U64), rows : Rival.Rows }

	Rows : { peasant : U64, pikeman : U64, musketeer : U64, hall : U64, home : U64, mill : U64, storehouse : U64, mine : U64, barracks : U64, plough : U64, sharp_axes : U64, wedges : U64, long_pikes : U64, academy : U64, foundry : U64, cannon : U64, mortar : U64 }

	## What a computer remembers. `home`: where its side began, and `beyond`: where the other
	## side began, which the map tells all players.
	Mind : {
		plays : Bool,
		plan : Rival.Plan,
		home : Grid.Point,
		beyond : Grid.Point,
		mode : [Gathers, Attacks, Defends],
		# Where its squads go.
		goal : Grid.Point,
		# The town hall of the other side, once seen.
		hall : Grid.Point,
		seen_hall : Bool,
		# The soldiers of the other side that it saw of late.
		pikes : U32,
		muskets : U32,
		# Its soldiers when it set out.
		launched : U32,
		# Places that it tried for a building.
		tries : U32,
		# Its own random numbers, from the number of the war and its side.
		luck : U32,
		# The soldiers with which it sets out next, near what its level says.
		army : U32,
		# Which side thinks first: drawn once for the war, the same for all.
		first : U32,
		# The sides of the war, and the side of the hall that it saw.
		sides : U32,
		hall_side : U32,
	}

	Said : { side : U32, order : Order }

	## All that a computer can read. Of `world` and `town` it takes from the other side only what
	## `sight` shows.
	## `beyond`: the start of the nearest foe that stands. `standing`: bit n for each side n
	## with a town hall.
	Eyes : { tick : U32, side : U32, world : World.State, town : Town.State, sight : Sight, guns : Store(Guns.Gun), beyond : Grid.Point, standing : U32 }

	## The plan of the level `name` for a nation whose rows have the numbers of `number`.
	plan : Table.Built(Aim), Str, (Str -> U64) -> Rival.Plan
	plan = |table, name, number| {
		at = table.slot(Ref.of(name))
		knobs = match table.get(at) {
			Ok({ value: Level(k), .. }) => k
			_ => crash "the plans have no level ${name}"
		}
		builds = table.rows().fold(
			[],
			|all, r| match r.value {
				Build(ref) if r.owner == Row(at) => all.append(number(ref.text()))
				_ => all
			},
		)
		{
			knobs,
			builds,
			rows: {
				peasant: number("peasant"),
				pikeman: number("pikeman"),
				musketeer: number("musketeer"),
				hall: number("hall"),
				home: number("home"),
				mill: number("mill"),
				storehouse: number("storehouse"),
				mine: number("mine"),
				barracks: number("barracks"),
				plough: number("plough"),
				sharp_axes: number("sharp_axes"),
				wedges: number("wedges"),
				long_pikes: number("long_pikes"),
				academy: number("academy"),
				foundry: number("foundry"),
				cannon: number("cannon"),
				mortar: number("mortar"),
			},
		}
	}

	mind : Rival.Plan, Bool, Grid.Point, Grid.Point, U32, U32, U32 -> Rival.Mind
	mind = |plan_of, plays, home, beyond, seed, side, sides| {
		luck = seed * 2 + side
		{ plays, plan: plan_of, home, beyond, mode: Gathers, goal: home, hall: beyond, seen_hall: False, pikes: 0, muskets: 0, launched: 0, tries: drawn(10, luck, 0), luck, army: near(plan_of.knobs.army, luck, 0), first: drawn(sides, seed, 1), sides, hall_side: 0 }
	}

	## The thought of this step, if the side has one: what it remembers after it, and its orders
	## at the end of `said`.
	think : Rival.Mind, Rival.Eyes, List(Rival.Said) -> (Rival.Mind, List(Rival.Said))
	think = |m, eyes, said|
		if !m.plays {
			(m, said)
		} else {
			# The jobs of a side stand as many steps apart as there are sides, so that those of the
			# others fall between them.
			turn = eyes.tick % m.plan.knobs.think
			apart = m.sides
			lead = (eyes.side + m.first) % apart
			if turn == lead {
				(looked(m, eyes), said)
			} else if turn == lead + apart {
				ruled(m, eyes, said)
			} else if turn == lead + 2 * apart {
				(m, staffed(m, eyes, said))
			} else if turn == lead + 3 * apart {
				(m, gunned(m, eyes, led(m, eyes, said, 0)))
			} else if turn == lead + 4 * apart {
				(m, led(m, eyes, said, 1))
			} else {
				(m, said)
			}
		}
}

# One of `count` numbers, from a seed and the number of the draw.
drawn : U32, U32, U32 -> U32
drawn = |count, seed, at| Random.at({ seed, key: at, salt: 9 }).between(0, count.to_f32()).floor_to_u32_try().map_ok(|n| n.min(count - 1)) ?? 0

# From three quarters to five quarters of `of`.
near : U32, U32, U32 -> U32
near = |of, seed, at| of * (75 + drawn(51, seed, at)) / 100

# ---- Looking

# Metres from its town hall in which an enemy is a threat.
alarm : F32
alarm = 110

# A war that lasts longer makes each computer bold: it sets out with half the army and fights on.
patience : U32
patience = 24000

looked : Rival.Mind, Rival.Eyes -> Rival.Mind
looked = |m, eyes| {
	{ side, world, town, sight, .. } = eyes
	foes = world.talk.briefs.fold(
		{ pikes: 0.U32, muskets: 0.U32, threat: { x: 0.F32, z: 0.F32 }, near: alarm * alarm },
		|sum, brief| match brief {
			Known(k) if is_foe(world, side, k.side) and sight.sees(side, { x: k.x, z: k.z }) => {
				d = square(k.x - m.home.x, k.z - m.home.z)
				pikes = if (k.role == Pike) sum.pikes + k.men else sum.pikes
				muskets = if (k.role == Musket) sum.muskets + k.men else sum.muskets
				if (d < sum.near and !k.broken) { pikes, muskets, threat: { x: k.x, z: k.z }, near: d } else { ..sum, pikes, muskets }
			}
			_ => sum
		},
	)
	# A hall that it saw is forgotten when its side has none left.
	seen = m.seen_hall and eyes.standing.bitwise_and(1.U32.shl_wrap(m.hall_side.to_u8_wrap())) != 0
	hall = town.houses.fold(
		{ at: if (seen) m.hall else eyes.beyond, seen, side: m.hall_side },
		|found, _, h|
			if is_foe(world, side, h.side) and h.kind.to_u64() == m.plan.rows.hall and sight.sees(side, { x: h.x, z: h.z }) {
				{ at: { x: h.x, z: h.z }, seen: True, side: h.side }
			} else {
				found
			},
	)
	own = strength(world, side)
	# What it saw is forgotten by an eighth at each look.
	pikes = foes.pikes.max(m.pikes - m.pikes / 8)
	muskets = foes.muskets.max(m.muskets - m.muskets / 8)
	knobs = m.plan.knobs
	threatened = knobs.defend and foes.near < alarm * alarm
	late = eyes.tick > patience
	mode =
		if (threatened) {
			Defends
		} else {
			match m.mode {
				Defends => Gathers
				Gathers => if (own >= (if (late) m.army / 2 else m.army)) Attacks else Gathers
				Attacks => if (own < 30 or (!late and own * 100 < m.launched * knobs.retreat)) Gathers else Attacks
			}
		}
	launched = if (mode == Attacks and m.mode != Attacks) own else m.launched
	# After an attack that failed it draws the size of the next.
	army = if (mode == Gathers and m.mode == Attacks) near(knobs.army, m.luck, eyes.tick) else m.army
	rally = between(m.home, eyes.beyond, 30)
	goal = match mode {
		Defends => foes.threat
		Gathers => rally
		# Beside the hall, on the side from which it comes.
		Attacks => between(hall.at, m.home, 6)
	}
	{ ..m, beyond: eyes.beyond, hall: hall.at, seen_hall: hall.seen, hall_side: hall.side, pikes, muskets, mode, launched, goal, army }
}

# The point `metres` from `a` toward `b`.
between : Grid.Point, Grid.Point, F32 -> Grid.Point
between = |a, b, metres| {
	(x, z) = (b.x - a.x, b.z - a.z)
	far = square(x, z).sqrt().max(0.01)
	{ x: a.x + x / far * metres, z: a.z + z / far * metres }
}

square : F32, F32 -> F32
square = |x, z| x * x + z * z

# Whether the side `other` is a foe of `side`.
is_foe : World.State, U32, U32 -> Bool
is_foe = |w, side, other| World.arms(w.base.arms, side, Pike).foes.bitwise_and(1.U32.shl_wrap(other.to_u8_wrap())) != 0

strength : World.State, U32 -> U32
strength = |w, side| w.army.squads.fold(0, |n, _, s| if (s.side == side and !s.broken) n + s.men else n)

# ---- Its town

# What it has of its buildings.
Seen : { hall : Store.Id, unfinished : Store.Id, mill : Store.Id, storehouse : Store.Id, idle_hall : Bool, barracks : Store.Id, idle_barracks : Store.Id, second_idle : Store.Id, mines : U32, homes : U32 }

houses_of : Rival.Mind, Rival.Eyes -> Seen
houses_of = |m, { side, town, .. }| {
	rows = m.plan.rows
	town.houses.fold(
		{ hall: Store.Id.none, unfinished: Store.Id.none, mill: Store.Id.none, storehouse: Store.Id.none, idle_hall: False, barracks: Store.Id.none, idle_barracks: Store.Id.none, second_idle: Store.Id.none, mines: 0, homes: 0 },
		|seen, id, h| {
			kind = h.kind.to_u64()
			if h.side != side {
				seen
			} else if !h.done() {
				{ ..seen, unfinished: id }
			} else if kind == rows.hall {
				{ ..seen, hall: id, idle_hall: h.making == 0xFFFF_FFFF }
			} else if kind == rows.barracks {
				if h.making != 0xFFFF_FFFF {
					{ ..seen, barracks: id }
				} else if seen.idle_barracks == Store.Id.none {
					{ ..seen, barracks: id, idle_barracks: id }
				} else {
					{ ..seen, barracks: id, second_idle: id }
				}
			} else if kind == rows.mill {
				{ ..seen, mill: id }
			} else if kind == rows.storehouse {
				{ ..seen, storehouse: id }
			} else if kind == rows.mine {
				{ ..seen, mines: seen.mines + 1 }
			} else if kind == rows.home {
				{ ..seen, homes: seen.homes + 1 }
			} else {
				seen
			}
		},
	)
}

# How many of a row stand or go up.
owned_of : Rival.Eyes, U64 -> U64
owned_of = |{ side, town, .. }, kind| town.houses.fold(0, |n, _, h| if (h.side == side and h.kind.to_u64() == kind) n + 1 else n)

# The first row of its plan of which it has too few.
next_of : List(U64), Rival.Eyes, U64 -> [Wants(U64), Done]
next_of = |builds, eyes, at|
	match builds.get(at) {
		Err(_) => Done
		Ok(kind) => {
			wanted = builds.fold_with_index(0.U64, |n, k, i| if (i <= at and k == kind) n + 1 else n)
			if (owned_of(eyes, kind) < wanted) Wants(kind) else next_of(builds, eyes, at + 1)
		}
	}

affords : Rival.Eyes, U64 -> Bool
affords = |{ side, town, .. }, row| {
	match town.sides.get(side.to_u64()).map_ok(|s| (s.stats.can(row), s.stats.row(row))) {
		Ok((True, Ok(r))) =>
			Town.owned(town, side, 0) >= r.cost.food
				and Town.owned(town, side, 1) >= r.cost.wood
					and Town.owned(town, side, 2) >= r.cost.stone
						and Town.owned(town, side, 3) >= r.cost.gold
							and Town.owned(town, side, 4) >= r.cost.iron
								and Town.owned(town, side, 5) >= r.cost.coal
		_ => False
	}
}

say : List(Rival.Said), U32, Deed -> List(Rival.Said)
say = |said, side, deed| said.append({ side, order: Town(deed) })

# It builds, trains and learns, at most one of each.
ruled : Rival.Mind, Rival.Eyes, List(Rival.Said) -> (Rival.Mind, List(Rival.Said))
ruled = |m, eyes, said| {
	seen = houses_of(m, eyes)
	(tries, said1) = built(m, eyes, seen, said)
	said2 = founded(m, eyes, trained(m, eyes, seen, said1))
	said3 = if (m.plan.knobs.learn) taught(m, eyes, seen, said2) else said2
	({ ..m, tries }, said3)
}

built : Rival.Mind, Rival.Eyes, Seen, List(Rival.Said) -> (U32, List(Rival.Said))
built = |m, eyes, seen, said| {
	rows = m.plan.rows
	{ side, town, .. } = eyes
	if seen.unfinished != Store.Id.none {
		return (m.tries, said)
	}
	crowded = town.sides.get(side.to_u64()).map_ok(|s| s.people + 8 >= s.room) ?? False
	kind =
		if (crowded and seen.mill != Store.Id.none) {
			rows.home
		} else {
			match next_of(m.plan.builds, eyes, 0) {
				Wants(row) => row
				Done => return (m.tries, said)
			}
		}
	if !affords(eyes, kind) {
		return (m.tries, said)
	}
	who = builder(eyes)
	if who == Store.Id.none {
		return (m.tries, said)
	}
	place = if (kind == rows.mine) deposit_for(m, eyes) else Ok(candidate(m.home, m.tries))
	match place {
		Ok({ x, z }) => (m.tries + 1, say(said, side, Build({ who: One(who), kind: kind.to_u32_wrap(), x, z })))
		Err(NoDeposit) => (m.tries, said)
	}
}

# A free hand, else a woodcutter.
builder : Rival.Eyes -> Store.Id
builder = |{ side, town, .. }|
	town.peasants.fold(
		Store.Id.none,
		|found, id, p| {
			fits = p.side == side and match p.task {
				Idle => True
				Chop(_) => found == Store.Id.none
				_ => False
			}
			if (fits) id else found
		},
	)

# The deposit of iron, then of gold, then of coal, near its start, with no mine on it.
deposit_for : Rival.Mind, Rival.Eyes -> Try(Grid.Point, [NoDeposit])
deposit_for = |m, { town, .. }| {
	found = town.sites.fold(
		{ best: 100.U32, at: m.home },
		|b, s| {
			rank = if (s.what == 4) 1.U32 else if (s.what == 3) 2 else if (s.what == 5) 3 else 100
			mined = town.houses.fold(False, |yes, _, h| yes or square(h.x - s.x, h.z - s.z) < 16)
			if (rank < b.best and !mined and square(s.x - m.home.x, s.z - m.home.z) < 6400) { best: rank, at: { x: s.x, z: s.z } } else b
		},
	)
	if (found.best < 100) Ok(found.at) else Err(NoDeposit)
}

# Places around its start, ring after ring: 10 across and, behind and beside the hall, rows of
# them. Metres across, and toward the own edge of the map.
candidate : Grid.Point, U32 -> Grid.Point
candidate = |home, n| {
	across = ((n % 10).to_f32() - 4.5) * 11
	rows = (n / 10 % 6).to_f32()
	off = Things.turned(home, across, rows * 11 - 8)
	{ x: home.x + off.x, z: home.z + off.z }
}

trained : Rival.Mind, Rival.Eyes, Seen, List(Rival.Said) -> List(Rival.Said)
trained = |m, eyes, seen, said| {
	rows = m.plan.rows
	{ side, town, world, .. } = eyes
	peasants = town.peasants.fold(0.U32, |n, _, p| if (p.side == side) n + 1 else n)
	said1 =
		if seen.idle_hall and peasants < m.plan.knobs.peasants and affords(eyes, rows.peasant) {
			say(said, side, Train({ house: seen.hall, unit: rows.peasant.to_u32_wrap(), count: 1 }))
		} else {
			said
		}
	if seen.idle_barracks == Store.Id.none {
		return said1
	}
	own = world.army.squads.fold({ pikes: 0.U32, muskets: 0.U32 }, |n, _, s| if (s.side != side) n else if (s.role == Musket) { ..n, muskets: n.muskets + s.men } else { ..n, pikes: n.pikes + s.men })
	# Pikes win where many muskets are loading, and muskets against pikes that walk up to them.
	wants_muskets =
		if (m.plan.knobs.counter and m.pikes + m.muskets > 40) {
			own.muskets * (m.muskets + 20) < own.pikes * (m.pikes + 20) * 2
		} else {
			own.muskets < own.pikes
		}
	unit = if (wants_muskets and affords(eyes, rows.musketeer)) rows.musketeer else rows.pikeman
	if !affords(eyes, unit) {
		return said1
	}
	said2 = say(said1, side, Train({ house: seen.idle_barracks, unit: unit.to_u32_wrap(), count: 8 }))
	if (seen.second_idle == Store.Id.none) said2 else say(said2, side, Train({ house: seen.second_idle, unit: unit.to_u32_wrap(), count: 8 }))
}

# The most guns that it keeps.
battery : U64
battery = 4

# A gun from a foundry that stands idle: a howitzer to every two cannons, once the new era
# allows it.
founded : Rival.Mind, Rival.Eyes, List(Rival.Said) -> List(Rival.Said)
founded = |m, eyes, said| {
	rows = m.plan.rows
	{ side, town, guns, .. } = eyes
	own = guns.fold({ cannons: 0.U64, mortars: 0.U64 }, |n, _, g| if (g.side != side or g.state == Wreck) n else if (g.kind == Cannon) { ..n, cannons: n.cannons + 1 } else { ..n, mortars: n.mortars + 1 })
	if own.cannons + own.mortars >= battery {
		return said
	}
	idle = town.houses.fold(Store.Id.none, |found, id, h| if (h.side == side and h.kind.to_u64() == rows.foundry and h.done() and h.making == 0xFFFF_FFFF) id else found)
	unit = if (own.mortars * 2 < own.cannons and affords(eyes, rows.mortar)) rows.mortar else rows.cannon
	if (idle == Store.Id.none or !affords(eyes, unit)) said else say(said, side, Train({ house: idle, unit: unit.to_u32_wrap(), count: 1 }))
}

# Its guns stand behind the place where its squads go, beside each other. They aim by
# themselves.
gunned : Rival.Mind, Rival.Eyes, List(Rival.Said) -> List(Rival.Said)
gunned = |m, { side, guns, world, .. }, said| {
	behind = between(m.goal, m.home, 25)
	guns.fold(
		{ said, n: 0.U32 },
		|sum, id, g|
			if g.side != side or g.state == Wreck {
				sum
			} else {
				off = Things.turned(m.home, (sum.n.to_f32() - 1.5) * 8, 0)
				at = { x: behind.x + off.x, z: behind.z + off.z }
				spot = if (world.field.grid.cost(at) == Grid.wall) behind else at
				going = if (g.moves) g.goal else { x: g.x, z: g.z }
				# A gun moves only for a goal that is much elsewhere, for setting up costs time.
				stays = square(going.x - spot.x, going.z - spot.z) < 400
				{ said: if (stays) sum.said else sum.said.append({ side, order: Guns({ who: [id], deed: March(spot) }) }), n: sum.n + 1 }
			},
	).said
}

# A lesson of what stands, when it can spare the price.
taught : Rival.Mind, Rival.Eyes, Seen, List(Rival.Said) -> List(Rival.Said)
taught = |m, eyes, seen, said| {
	rows = m.plan.rows
	{ side, .. } = eyes
	if Town.owned(eyes.town, side, 0) < 600 {
		return said
	}
	if seen.mill != Store.Id.none and affords(eyes, rows.plough) {
		say(said, side, Learn({ house: seen.mill, lesson: rows.plough.to_u32_wrap() }))
	} else if seen.storehouse != Store.Id.none and affords(eyes, rows.sharp_axes) {
		say(said, side, Learn({ house: seen.storehouse, lesson: rows.sharp_axes.to_u32_wrap() }))
	} else if seen.storehouse != Store.Id.none and affords(eyes, rows.wedges) {
		say(said, side, Learn({ house: seen.storehouse, lesson: rows.wedges.to_u32_wrap() }))
	} else if seen.barracks != Store.Id.none and affords(eyes, rows.long_pikes) {
		say(said, side, Learn({ house: seen.barracks, lesson: rows.long_pikes.to_u32_wrap() }))
	} else {
		said
	}
}

# ---- Its peasants

Crew : {
	all : U32,
	farm : U32,
	wood : U32,
	stone : U32,
	mine : U32,
	raise : U32,
	# Up to 4 who do nothing.
	idle : U32,
	first : Store.Id,
	second : Store.Id,
	third : Store.Id,
	fourth : Store.Id,
	# Who can be taken from his work: a woodcutter, and a farmer.
	spare : Store.Id,
	farmer : Store.Id,
}

crew_of : Rival.Eyes -> Crew
crew_of = |{ side, town, .. }| {
	none = Store.Id.none
	town.peasants.fold(
		{ all: 0.U32, farm: 0.U32, wood: 0.U32, stone: 0.U32, mine: 0.U32, raise: 0.U32, idle: 0.U32, first: none, second: none, third: none, fourth: none, spare: none, farmer: none },
		|c, id, p| {
			if p.side != side {
				return c
			}
			n = { ..c, all: c.all + 1 }
			match p.task {
				Idle =>
					if n.idle == 0 {
						{ ..n, idle: 1, first: id }
					} else if n.idle == 1 {
						{ ..n, idle: 2, second: id }
					} else if n.idle == 2 {
						{ ..n, idle: 3, third: id }
					} else if n.idle == 3 {
						{ ..n, idle: 4, fourth: id }
					} else {
						n
					}
				Farm(_) => { ..n, farm: n.farm + 1, farmer: id }
				Dig(_) => { ..n, mine: n.mine + 1 }
				Chop(at) =>
					if town.sites.get(at.to_u64()).map_ok(|s| s.what) == Ok(2) {
						{ ..n, stone: n.stone + 1 }
					} else {
						{ ..n, wood: n.wood + 1, spare: id }
					}
				Raise(_) => { ..n, raise: n.raise + 1 }
				Walk => n
			}
		},
	)
}

# The nearest wood (1) or stone (2) to its start that has something left.
site_of : Rival.Mind, Rival.Eyes, U32 -> Try(U32, [NoSite])
site_of = |m, { town, .. }, what| {
	found = town.sites.fold_with_index(
		{ best: 1000000000.F32, at: 0xFFFF_FFFF.U32 },
		|b, s, i| {
			d = square(s.x - m.home.x, s.z - m.home.z)
			if (s.what == what and s.left > 0 and d < b.best) { best: d, at: i.to_u32_wrap() } else b
		},
	)
	if (found.at != 0xFFFF_FFFF) Ok(found.at) else Err(NoSite)
}

# The mine number `n` of its side that stands.
mine_of : Rival.Mind, Rival.Eyes, U32 -> Store.Id
mine_of = |m, { side, town, .. }, n|
	town.houses.fold(
		{ left: n, found: Store.Id.none },
		|b, id, h|
			if h.side != side or !h.done() or h.kind.to_u64() != m.plan.rows.mine {
				b
			} else if b.left == 0 and b.found == Store.Id.none {
				{ ..b, found: id }
			} else {
				{ ..b, left: b.left - 1 }
			},
	).found

# Sends its free hands: to the building that goes up, then to the work that lacks the most.
staffed : Rival.Mind, Rival.Eyes, List(Rival.Said) -> List(Rival.Said)
staffed = |m, eyes, said| {
	crew = crew_of(eyes)
	seen = houses_of(m, eyes)
	if seen.unfinished != Store.Id.none and crew.raise < 6 {
		who = if (crew.idle > 0) crew.first else crew.spare
		if who != Store.Id.none {
			return say(said, eyes.side, Use({ who: One(who), house: seen.unfinished }))
		}
	}
	(said1, crew1) = put_to_work(m, eyes, seen, crew, crew.first, crew.idle > 0, said)
	(said2, crew2) = put_to_work(m, eyes, seen, crew1, crew.second, crew.idle > 1, said1)
	(said3, crew3) = put_to_work(m, eyes, seen, crew2, crew.third, crew.idle > 2, said2)
	(said4, crew4) = put_to_work(m, eyes, seen, crew3, crew.fourth, crew.idle > 3, said3)
	# With nobody free, a woodcutter goes where none is.
	lacks = (seen.mill != Store.Id.none and crew4.farm < crew4.all / 5) or (seen.mines > 0 and crew4.mine < crew4.all / 5)
	(said5, crew5) = put_to_work(m, eyes, seen, crew4, crew.spare, crew.idle == 0 and lacks and crew.spare != Store.Id.none, said4)
	# And a farmer leaves a field while the barn overflows.
	full = Town.owned(eyes.town, eyes.side, 0) > 4000
	(said6, _) = put_to_work(m, eyes, seen, crew5, crew.farmer, crew.idle == 0 and full and crew.farmer != Store.Id.none, said5)
	said6
}

put_to_work : Rival.Mind, Rival.Eyes, Seen, Crew, Store.Id, Bool, List(Rival.Said) -> (List(Rival.Said), Crew)
put_to_work = |m, eyes, seen, crew, who, free, said| {
	if !free {
		return (said, crew)
	}
	# What each work wants of all hands, in percent, less those who do it. A store that is full
	# wants few.
	{ side, town, .. } = eyes
	lacking = |share, have, resource| {
		wanted = crew.all * (if (Town.owned(town, side, resource) > 2500) share / 3 else share) / 100
		wanted - have.min(wanted)
	}
	farm = if (seen.mill == Store.Id.none) 0 else lacking(35, crew.farm, 0).min(Town.crew.to_u32_wrap())
	mine = lacking(30, crew.mine, 4).min(Town.crew.to_u32_wrap() * seen.mines)
	wood = lacking(30, crew.wood, 1)
	stone = lacking(15, crew.stone, 2)
	most = farm.max(mine).max(wood).max(stone)
	if most == farm and farm > 0 {
		(say(said, side, Use({ who: One(who), house: seen.mill })), { ..crew, farm: crew.farm + 1 })
	} else if most == mine and mine > 0 {
		house = mine_of(m, eyes, crew.mine % seen.mines.max(1))
		(say(said, side, Use({ who: One(who), house })), { ..crew, mine: crew.mine + 1 })
	} else {
		stones = most == stone and stone > 0
		match site_of(m, eyes, if (stones) 2 else 1) {
			Ok(site) => (say(said, side, Gather({ who: One(who), site })), if (stones) { ..crew, stone: crew.stone + 1 } else { ..crew, wood: crew.wood + 1 })
			Err(NoSite) => (said, crew)
		}
	}
}

# ---- Its soldiers

# It leads the squads of one half: the number of a squad says which.
led : Rival.Mind, Rival.Eyes, List(Rival.Said), U32 -> List(Rival.Said)
led = |m, eyes, said, half|
	eyes.world.army.squads.fold(
		said,
		|all, id, s|
			if s.side != eyes.side or s.broken or (s.number / m.sides) % 2 != half or (forming(m, s) and (eyes.tick <= patience or s.whole < 24)) {
				all
			} else {
				ordered(m, eyes, all, id, s)
			},
	)

# A squad that the barracks still fills stays where it forms.
forming : Rival.Mind, _ -> Bool
forming = |m, s| s.whole < 48 and square(s.x - m.home.x, s.z - m.home.z) < 4900

ordered : Rival.Mind, Rival.Eyes, List(Rival.Said), Store.Id, _ -> List(Rival.Said)
ordered = |m, eyes, said, id, s| {
	{ side, world, sight, .. } = eyes
	foe = world.talk.briefs.fold(
		{ d: 3025.F32, id: Store.Id.none, x: 0.F32, z: 0.F32 },
		|b, brief| match brief {
			Known(k) if is_foe(world, side, k.side) and !k.broken => {
				d = square(k.x - s.x, k.z - s.z)
				if (d < b.d and sight.sees(side, { x: k.x, z: k.z })) { d, id: k.id, x: k.x, z: k.z } else b
			}
			_ => b
		},
	)
	if foe.id != Store.Id.none {
		range = World.arms(world.base.arms, side, Musket).far
		far = foe.d.sqrt()
		if s.role == Musket {
			if far > range * 0.85 {
				marched(world, said, id, s, between({ x: foe.x, z: foe.z }, { x: s.x, z: s.z }, range * 0.7), { x: foe.x, z: foe.z })
			} else if s.task == March {
				said.append({ side, order: Stop(One(id)) })
			} else {
				said
			}
		} else if far < 40 {
			if (s.task == Attack(foe.id)) said else said.append({ side, order: Attack({ who: One(id), foe: foe.id }) })
		} else {
			marched(world, said, id, s, { x: foe.x, z: foe.z }, { x: foe.x, z: foe.z })
		}
	} else {
		# Squads stand beside each other, the first ones at the goal itself. Those that attack
		# stand close, so that they reach the hall.
		k = s.number / m.sides
		(wide, deep) = if (m.mode == Attacks) (8.F32, 4.F32) else (24, 10)
		across = match k % 3 {
			0 => 0.F32
			1 => wide
			_ => 0 - wide
		}
		off = Things.turned(m.home, across, (k / 3 % 8).to_f32() * deep)
		at = { x: m.goal.x + off.x, z: m.goal.z + off.z }
		spot = if (world.field.grid.cost(at) == Grid.wall) m.goal else at
		marched(world, said, id, s, spot, m.beyond)
	}
}

# A march to `at` with the look toward `toward`, unless it stands there or walks there already.
marched : World.State, List(Rival.Said), Store.Id, _, Grid.Point, Grid.Point -> List(Rival.Said)
marched = |_, said, id, s, at, toward| {
	there = if (s.task == March) square(s.goal.x - at.x, s.goal.z - at.z) < 36 else square(s.x - at.x, s.z - at.z) < 36
	if (there) said else said.append({ side: s.side, order: March({ who: One(id), at, front: between({ x: 0, z: 0 }, { x: toward.x - at.x, z: toward.z - at.z }, 1) }) })
}
