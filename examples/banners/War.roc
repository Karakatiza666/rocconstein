import navgrid.Grid
import navgrid.Sight
import rb.Game
import rb.Store
import scene.Ref
import Battle
import Cue
import Guns
import Orders
import Rival
import Stats
import Tables
import Things
import Town
import World

## A war: the battle of `Battle` with the towns of `Town` in one state. Soldiers are trained by
## buildings, capture what stands, and eat; the computers of `Rival` rule the sides that no
## person has. A side that has no town hall has lost.
War :: [].{

	State : {
		town : Town.State,
		sight : Sight,
		minds : List(Rival.Mind),
		# For each side: its soldiers, what they eat, and what they are paid.
		soldiers : List(U32),
		eaters : List(U32),
		payers : List(U32),
		# The orders of the computers in this step.
		said : List(Rival.Said),
		# The computers look only when this is so, for the measurements.
		thinks : Bool,
		guns : Guns.Park,
		# For each side: its team, its foes with one bit for each side, and its start. Kept, so
		# that a step makes no list.
		teams : List(U32),
		foes : List(U32),
		homes : List(Grid.Point),
		# The seats and the map of the start, for a save.
		setup : War.Match,
	}

	## The world of a war. `own` is what a program keeps around it, such as its view.
	W(v) : Battle.W({ war : War.State, own : v })

	## A war of two sides: `levels` says who plays each, and `swap` changes their nations.
	Setup : { seed : U32, levels : List([Person, Easy, Normal, Hard]), swap : Bool }

	## Who sits at a seat, with which nation (a number of `Tables.sides`), in which team, with
	## which colour (`Things.team`) and at which start of the map. A closed seat is not in the
	## list, and the number of a seat is that of its side.
	Seat : { plays : [Person, Easy, Normal, Hard], nation : U32, team : U32, colour : U32, start : U32 }

	## A war of 2 to 4 seats on the map with the number `map` in `War.maps`.
	Match : { seed : U32, map : U32, seats : List(War.Seat) }

	## A map says where its sides can begin.
	maps : List({ name : Str, starts : List(Grid.Point) })
	maps = [{ name: "Meadow", starts: [{ x: 256, z: 116 }, { x: 256, z: 396 }, { x: 116, z: 256 }, { x: 396, z: 256 }] }]

	duel : War.Setup -> War.Match
	duel = |{ seed, levels, swap }| {
		seats = [0.U32, 1].map(
			|side| {
				nation = if (swap) 1 - side else side
				{ plays: levels.get(side.to_u64()) ?? Person, nation, team: side, colour: side, start: side }
			},
		)
		{ seed, map: 0, seats }
	}

	## The most squads of a side.
	squads : U32
	squads = 80

	## A computer takes the seat `seat` over, at the level "normal": for a player who left.
	taken_over : War.W(v), U64 -> War.W(v)
	taken_over = |w, seat| {
		war = w.rest.war
		match (war.minds.get(seat), war.setup.seats.get(seat)) {
			(Ok(mind), Ok({ nation, .. })) => {
				of = Tables.sides.get(nation.to_u64() % Tables.sides.len()) ?? crash "War.taken_over: no nation"
				number = |name| of.number(Ref.of(name)) ?? crash "the rules have no ${name}"
				taken = { ..mind, plays: True, plan: Rival.plan(Tables.plans, "normal", number) }
				players = w.battle.base.players.set(seat, Computer) ?? []
				{
					battle: { ..w.battle, base: { ..w.battle.base, players } },
					rest: { ..w.rest, war: { ..war, minds: war.minds.set(seat, taken) ?? [] } },
				}
			}
			_ => w
		}
	}

	## Where the two sides of a `Setup` begin. The second place is the first one turned about the
	## middle.
	starts : List(Grid.Point)
	starts = [{ x: 256, z: 116 }, { x: 256, z: 396 }]

	## The woods, stones and deposits of a war with these starts: the same around each, turned
	## with it.
	sites_of : List(Grid.Point) -> List({ what : U32, x : F32, z : F32, r : F32, left : U32 })
	sites_of = |homes| homes.fold(
		[],
		|all, at| {
			placed = |what, x, z, r, left| {
				off = Things.turned(at, x, z)
				{ what, x: at.x + off.x, z: at.z + off.z, r, left }
			}
			all.concat([placed(1, -70, -6, 9, 40000), placed(1, 70, 10, 9, 40000), placed(2, -62, 34, 6, 30000), placed(4, 68, -24, 5, 1000000), placed(3, 66, 36, 5, 1000000), placed(5, -68, -36, 5, 1000000)])
		},
	)

	sites : List({ what : U32, x : F32, z : F32, r : F32, left : U32 })
	sites = War.sites_of(War.starts)

	start : War.Setup, v -> War.W(v)
	start = |setup, own| War.begin(War.duel(setup), own)

	## Whether `War.begin` can begin the match: 2 to 4 seats, each at a start of the map.
	can_begin : War.Match -> Bool
	can_begin = |{ map, seats, .. }| {
		room = War.maps.get(map.to_u64()).map_ok(|m| m.starts.len()) ?? 0
		seats.len() >= 2 and seats.len() <= 4 and seats.all(|seat| seat.start.to_u64() < room and seat.colour < 4)
	}

	begin : War.Match, v -> War.W(v)
	begin = |{ seed, map, seats }, own| {
		spots = War.maps.get(map.to_u64()).map_ok(|m| m.starts) ?? War.starts
		homes = seats.map(|seat| spots.get(seat.start.to_u64()) ?? crash "War.begin: the map has no such start")
		stats = seats.map(|seat| Tables.sides.get(seat.nation.to_u64() % Tables.sides.len()) ?? crash "War.begin: no nation")
		each = 1.U32.shl_wrap(seats.len().to_u8_wrap()) - 1
		teams = seats.map(|seat| seat.team)
		sides_of = seats.map_with_index(
			|seat, i| {
				friends = teams.fold_with_index(0.U32, |m, t, j| if (t == seat.team) m.bitwise_or(1.U32.shl_wrap(j.to_u8_wrap())) else m)
				home = homes.get(i) ?? { x: 256, z: 0 }
				facing = Things.facing(home)
				edge = if (facing.z > 0) 0.U32 else if (facing.z < 0) 1 else if (facing.x > 0) 2 else 3
				{ foes: each - friends, edge, colour: Things.team(seat.colour) }
			},
		)
		mustered_ = World.mustered({ seed, squads: War.squads }, stats, Tables.shapes)
		{ base: { tick, seed: seed_, players, arms, forms, lost }, army, field, talk } = mustered_
		battle = { base: { tick, seed: seed_, players, arms: World.arranged(arms, sides_of), forms, lost }, army, field, talk }
		stock = { food: 1500, wood: 2000, stone: 1600, gold: 800, iron: 400, coal: 400 }
		town0 = Town.start(stats, homes.map(|at| { x: at.x, z: at.z, stock, peasants: 18 }), War.sites_of(homes))
		# A computer goes first for the start of its nearest foe.
		minds = homes.map_with_index(
			|home, i| {
				of = stats.get(i) ?? crash "War.begin: a side needs its stats"
				number = |name| of.number(Ref.of(name)) ?? crash "the rules have no ${name}"
				(plays, level) = match seats.get(i).map_ok(|seat| seat.plays) ?? Person {
					Person => (False, "easy")
					Easy => (True, "easy")
					Normal => (True, "normal")
					Hard => (True, "hard")
				}
				foes = sides_of.get(i).map_ok(|x| x.foes) ?? 0
				beyond = nearest(home, homes, foes)
				Rival.mind(Rival.plan(Tables.plans, level, number), plays, home, beyond, seed, i.to_u32_wrap(), seats.len().to_u32_wrap())
			},
		)
		# The peasants of each side stand as those of a side in the north, turned with its start.
		people = town0.peasants.fold(
			town0.peasants,
			|all, id, p| {
				home = homes.get(p.side.to_u64()) ?? { x: 256, z: 0 }
				from = |x, z| {
					off = Things.turned(home, x - home.x, z - home.z)
					{ x: home.x - off.x, z: home.z - off.z }
				}
				stands = from(p.x, p.z)
				all.update(id, |q| { ..q, x: stands.x, z: stands.z, to: stands })
			},
		)
		# Each side begins with its town hall, behind its peasants.
		(town, grid) = homes.fold_with_index(
			({ ..town0, peasants: people }, battle.field.grid),
			|(made, walls), at, i| {
				hall = (minds.get(i) ?? crash "War.begin: a side needs a mind").plan.rows.hall
				facing = Things.facing(at)
				Town.raised(made, walls, i.to_u32_wrap(), hall, at.x - facing.x * 16, at.z - facing.z * 16)
			},
		)
		none = List.repeat(0, seats.len())
		{
			battle: { ..battle, field: { ..battle.field, grid } },
			rest: { own, war: {
				town,
				sight: Sight.new({ width: 256, height: 256, cell: 2, x: 0, z: 0, sides: seats.len().to_u32_wrap() }),
				minds,
				soldiers: none,
				eaters: none,
				payers: none,
				said: List.with_capacity(256),
				thinks: True,
				guns: Guns.new({}),
				teams,
				foes: sides_of.map(|x| x.foes),
				homes,
				setup: { seed, map, seats },
			} },
		}
	}

	stores : List(Game.Part(War.W(v), Battle.Ev, Cue))
	stores = Battle.stores.concat([Game.store3("guns", at_guns)])

	## The phases of a battle, with the orders to the towns before them, the towns after the grid
	## of the soldiers, and then sight and the computers.
	phases : List(Game.Phase(War.W(v), i, Battle.Ev, Cue, x))
	phases = {
		battle : List(Game.Phase(War.W(v), i, Battle.Ev, Cue, x))
		battle = Battle.phases
		[Game.run("town_orders", |g, _| g.over(whole, town_orders))]
			.concat(battle.take_first(3))
			.concat([Game.run("towns", |g, _| g.over(whole, towns))])
			.concat(battle.drop_first(3).take_first(4))
			.concat([Game.run("guns", |g, _| g.over(whole, gunned))])
			.concat(battle.drop_first(7))
			.concat([Game.run("sight", |g, _| g.over(whole, seen)), Game.run("computers", |g, _| g.over(whole, computers))])
	}

	## One step of the computers, as the phase `computers` runs it, for a measurement.
	think : War.W(v) -> War.W(v)
	think = |w| obeyed(thought(w, 0), 0)

	## `Won(team)` when the town halls that stand are all of one team.
	winner : War.W(v) -> [Goes, Won(U32), Nobody]
	winner = |w| {
		teams = w.rest.war.teams
		up = standing(w)
		left = teams.fold_with_index(
			Nobody,
			|found, team, i|
				if up.bitwise_and(1.U32.shl_wrap(i.to_u8_wrap())) == 0 {
					found
				} else {
					match found {
						Nobody => Won(team)
						Won(other) if other == team => found
						_ => Goes
					}
				},
		)
		left
	}

	## The result of each seat.
	results : War.W(v) -> List([Goes, Won, Lost])
	results = |w| {
		up = standing(w)
		over = War.winner(w)
		w.rest.war.teams.map_with_index(
			|team, i|
				match over {
					Won(winners) => if (team == winners) Won else Lost
					_ => if (up.bitwise_and(1.U32.shl_wrap(i.to_u8_wrap())) == 0) Lost else Goes
				},
		)
	}

	## A hash of the soldiers and the towns.
	hash : War.W(v) -> U64
	hash = |w| World.hash(w.battle).times_wrap(0x100_0000_01b3).bitwise_xor(Town.hash(w.rest.war.town).to_u64()).times_wrap(0x100_0000_01b3).bitwise_xor(Guns.hash(w.rest.war.guns))
}

# Bit n: side n has a town hall that stands.
standing : War.W(v) -> U32
standing = |w|
	w.rest.war.town.houses.fold(
		0,
		|up, _, h| {
			hall = w.rest.war.minds.get(h.side.to_u64()).map_ok(|m| m.plan.rows.hall) ?? 0
			if (h.kind.to_u64() == hall and h.done()) up.bitwise_or(1.U32.shl_wrap(h.side.to_u8_wrap())) else up
		},
	)

# The start of the foe that is nearest to `home`, or `home` with none.
nearest : Grid.Point, List(Grid.Point), U32 -> Grid.Point
nearest = |home, homes, foes| {
	far = |p| (p.x - home.x) * (p.x - home.x) + (p.z - home.z) * (p.z - home.z)
	homes.fold_with_index(
		home,
		|best, at, i|
			if foes.bitwise_and(1.U32.shl_wrap(i.to_u8_wrap())) != 0 and (best == home or far(at) < far(best)) {
				at
			} else {
				best
			},
	)
}

whole : Game.Lens(War.W(v), War.W(v), b, c)
whole = |w, b, f| f(w, b)

town_orders : War.W(v) -> War.W(v)
town_orders = |w| if (w.battle.talk.orders.is_empty()) w else heard(w, 0)

heard : War.W(v), U64 -> War.W(v)
heard = |w, i|
	match w.battle.talk.orders.get(i) {
		Err(_) => w
		Ok({ side, order: Town(deed) }) => {
			{ battle: { base, army, field: { grid, flows, near }, talk }, rest: { war: { town, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup }, own } } = w
			(town1, grid1) = Town.obey(town, grid, side, deed)
			heard({ battle: { base, army, field: { grid: grid1, flows, near }, talk }, rest: { own, war: { town: town1, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup } } }, i + 1)
		}
		Ok({ side, order: Guns({ who, deed }) }) => {
			{ battle, rest: { war: { town, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup }, own } } = w
			heard({ battle, rest: { own, war: { town, sight, minds, soldiers, eaters, payers, said, thinks, teams, foes, homes, setup, guns: Guns.obey(guns, side, who, deed) } } }, i + 1)
		}
		Ok(_) => heard(w, i + 1)
	}

towns : War.W(v) -> War.W(v)
towns = |w| {
	{ battle: { base, army, field: { grid, flows, near }, talk }, rest: { war: { town, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup }, own } } = w
	(town1, grid1, flows1) = Town.step(town, { tick: base.tick, grid, guards: near, soldiers, eaters, payers, foes }, flows)
	stepped = { battle: { base, army, field: { grid: grid1, flows: flows1, near }, talk }, rest: { own, war: { town: town1, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup } } }
	if town1.recruits.is_empty() {
		stepped
	} else {
		mustered(stepped, 0)
	}
}

# The recruits of the step join the squads.
mustered : War.W(v), U64 -> War.W(v)
mustered = |w, i|
	match w.rest.war.town.recruits.get(i) {
		Err(_) => {
			{ battle, rest: { war: { town, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup }, own } } = w
			{ battle, rest: { own, war: { town: Town.drained(town), sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup } } }
		}
		Ok(r) => {
			match role_of(w.rest.war.minds, r.side, r.row) {
				Ok(role) => {
					front = front_of(w, r.side)
					{ battle, rest } = w
					mustered({ battle: World.enlist(battle, r.side, role, { x: r.x, z: r.z }, front), rest }, i + 1)
				}
				Err(NoRole) => mustered(founded(w, r), i + 1)
			}
		}
	}

at_guns : Game.Lens(War.W(v), Store(Guns.Gun), b, c)
at_guns = |w, b, f| {
	{ battle, rest: { war: { town, sight, minds, soldiers, eaters, payers, said, thinks, teams, foes, homes, setup, guns: { guns: list, shots, fired, called } }, own } } = w
	(a, c) = f(list, b)
	({ battle, rest: { own, war: { town, sight, minds, soldiers, eaters, payers, said, thinks, teams, foes, homes, setup, guns: { guns: a, shots, fired, called } } } }, c)
}

# A recruit that is a gun. A rider or a ship has no figures yet, and is lost.
founded : War.W(v), Town.Recruit -> War.W(v)
founded = |w, r| {
	rows = match w.rest.war.minds.get(r.side.to_u64()) {
		Ok(m) => m.plan.rows
		Err(_) => return w
	}
	kind = if (r.row == rows.cannon) Cannon else if (r.row == rows.mortar) Howitzer else return w
	hp = match w.rest.war.town.sides.get(r.side.to_u64()) {
		Ok(of) => of.stats.row(r.row).map_ok(|x| x.hp.to_i32_wrap()) ?? 1
		Err(_) => return w
	}
	{ battle: { base, army: { men, squads, fallen: bodies, seats }, field, talk }, rest: { war: { town, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup }, own } } = w
	crew = World.arms(base.arms, r.side, Gunner)
	front = front_of(w, r.side)
	(park, more) = Guns.raise(guns, men, { side: r.side, kind, row: r.row, hp, crew_hp: crew.hp, colour: crew.colour, at: { x: r.x, z: r.z }, front })
	{ battle: { base, army: { men: more, squads, fallen: bodies, seats }, field, talk }, rest: { own, war: { town, sight, minds, soldiers, eaters, payers, said, thinks, teams, foes, homes, setup, guns: park } } }
}

gunned : War.W(v) -> War.W(v)
gunned = |w| {
	{ battle: { base, army: { men, squads, fallen: bodies, seats }, field: { grid, flows, near }, talk: { briefs, tallies, orders, hits, shots, noises, dress, dresser } }, rest: { war: { town, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup }, own } } = w
	eyes = { tick: base.tick, seed: base.seed, near, briefs, sight, arms: base.arms }
	(park, out) = Guns.step(guns, { men, town, grid, flows, hits, puffs: shots, noises }, eyes)
	{
		battle: { base, army: { men: out.men, squads, fallen: bodies, seats }, field: { grid: out.grid, flows: out.flows, near }, talk: { briefs, tallies, orders, hits: out.hits, shots: out.puffs, noises: out.noises, dress, dresser } },
		rest: { own, war: { town: out.town, sight, minds, soldiers, eaters, payers, said, thinks, teams, foes, homes, setup, guns: park } },
	}
}

front_of : War.W(v), U32 -> Grid.Point
front_of = |w, side| w.rest.war.minds.get(side.to_u64()).map_ok(|m| Things.facing(m.home)) ?? { x: 0, z: 1 }

role_of : List(Rival.Mind), U32, U64 -> Try(Things.Role, [NoRole])
role_of = |minds, side, row| {
	rows = match minds.get(side.to_u64()) {
		Ok(m) => m.plan.rows
		Err(_) => return Err(NoRole)
	}
	if row == rows.pikeman {
		Ok(Pike)
	} else if row == rows.musketeer {
		Ok(Musket)
	} else {
		Err(NoRole)
	}
}

# A disc of sight for an eighth of the squads, buildings, peasants and guns; after 8 steps they show.
seen : War.W(v) -> War.W(v)
seen = |w| {
	{ battle, rest: { war: { town, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup }, own } } = w
	part = battle.base.tick % 8
	with_squads = battle.army.squads.fold(
		sight,
		|sg, _, s| if (s.number / 2 % 8 == part) sg.disc(s.side, { x: s.x, z: s.z, r: 34 }) else sg,
	)
	with_houses = town.houses.fold(
		with_squads,
		|sg, id, h| if (id.parts().slot % 8 == part) sg.disc(h.side, { x: h.x, z: h.z, r: 30 }) else sg,
	)
	with_peasants = town.peasants.fold(
		with_houses,
		|sg, id, p| if (id.parts().slot % 8 == part and id.parts().slot % 24 < 8) sg.disc(p.side, { x: p.x, z: p.z, r: 14 }) else sg,
	)
	with_guns = guns.guns.fold(
		with_peasants,
		|sg, id, g| if (id.parts().slot % 8 == part and g.state != Wreck) sg.disc(g.side, { x: g.x, z: g.z, r: 40 }) else sg,
	)
	shown = if (part == 7) with_guns.publish() else with_guns
	drilled = if (battle.base.tick % 200 == 7) armed(battle, town, minds, 0) else battle
	{ battle: drilled, rest: { own, war: { town, sight: shown, minds, soldiers: tally(soldiers, drilled, 0), eaters: tally(eaters, drilled, 0), payers, said, thinks, guns, teams, foes, homes, setup } } }
}

# What the lessons of a town changed reaches its soldiers.
armed : World.State, Town.State, List(Rival.Mind), U64 -> World.State
armed = |w, town, minds, side|
	match (town.sides.get(side), minds.get(side)) {
		(Ok(of), Ok(mind)) => {
			{ base: { tick, seed, players, arms, forms, lost }, army, field, talk } = w
			old = World.arms(arms, side.to_u32_wrap(), Pike)
			taken = |all, at, row|
				match of.stats.row(row) {
					Ok(r) => all.set(at, World.arms_from(r, old)) ?? []
					Err(_) => all
				}
			pikes = taken(arms, side * 4, mind.plan.rows.pikeman)
			both = taken(pikes, side * 4 + 1, mind.plan.rows.musketeer)
			armed({ base: { tick, seed, players, arms: both, forms, lost }, army, field, talk }, town, minds, side + 1)
		}
		_ => w
	}

tally : List(U32), World.State, U64 -> List(U32)
tally = |list, w, side|
	if side >= list.len() {
		list
	} else {
		n = w.army.squads.fold(0.U32, |sum, _, s| if (s.side.to_u64() == side) sum + s.men else sum)
		tally(list.set(side, n) ?? [], w, side + 1)
	}

# The computers think, and their orders are obeyed at once.
computers : War.W(v) -> War.W(v)
computers = |w|
	if (w.rest.war.thinks) War.think(w) else w

thought : War.W(v), U64 -> War.W(v)
thought = |w, side|
	match w.rest.war.minds.get(side) {
		Err(_) => w
		Ok(mind) => {
			{ battle, rest: { war: { town, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup }, own } } = w
			up = standing(w)
			beyond = nearest(mind.home, homes, (foes.get(side) ?? 0).bitwise_and(up))
			(mind1, said1) = Rival.think(mind, { tick: battle.base.tick, side: side.to_u32_wrap(), world: battle, town, sight, guns: guns.guns, beyond, standing: up }, said)
			thought({ battle, rest: { own, war: { town, sight, minds: minds.set(side, mind1) ?? [], soldiers, eaters, payers, said: said1, thinks, guns, teams, foes, homes, setup } } }, side + 1)
		}
	}

obeyed : War.W(v), U64 -> War.W(v)
obeyed = |w, i|
	match w.rest.war.said.get(i) {
		Err(_) => {
			{ battle, rest: { war: { town, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup }, own } } = w
			{ battle, rest: { own, war: { town, sight, minds, soldiers, eaters, payers, said: said.clear(), thinks, guns, teams, foes, homes, setup } } }
		}
		Ok({ side, order }) => {
			{ battle: { base, army, field: { grid, flows, near }, talk }, rest: { war: { town, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup }, own } } = w
			match order {
				Town(deed) => {
					(town1, grid1) = Town.obey(town, grid, side, deed)
					obeyed({ battle: { base, army, field: { grid: grid1, flows, near }, talk }, rest: { own, war: { town: town1, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup } } }, i + 1)
				}
				Guns({ who, deed }) => obeyed({ battle: { base, army, field: { grid, flows, near }, talk }, rest: { own, war: { town, sight, minds, soldiers, eaters, payers, said, thinks, teams, foes, homes, setup, guns: Guns.obey(guns, side, who, deed) } } }, i + 1)
				_ => obeyed({ battle: Orders.obey({ base, army, field: { grid, flows, near }, talk }, side, order), rest: { own, war: { town, sight, minds, soldiers, eaters, payers, said, thinks, guns, teams, foes, homes, setup } } }, i + 1)
			}
		}
	}
