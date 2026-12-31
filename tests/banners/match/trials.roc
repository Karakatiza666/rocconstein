# The rules of examples/banners in small fights. `tests/banners/match.sh` runs `roc test` on it, and
# tests/banners/mutants.py checks that a wrong rule fails here.
app [main!] {
	areas: "../../packages/areas/main.roc",
	assets: "../../packages/assets/main.roc",
	math: "../../packages/math/main.roc",
	navgrid: "../../packages/navgrid/main.roc",
	pf: platform "../../tests/determinism/platform/main.roc",
	phys: "../../packages/phys/main.roc",
	ranks: "../../packages/ranks/main.roc",
	rb: "../../packages/core/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../packages/scene/main.roc",
	troops: "../../packages/troops/main.roc",
}

import navgrid.Grid
import rb.Game
import rb.Store
import Battle
import Cue
import Fight
import Going
import Land
import Order
import Orders
import Tables
import Things
import World

main! : U32 => {}
main! = |_| {}

spec : Game.Spec(Battle.W({}), {}, Battle.Ev, Cue, {})
spec = { step_ns: Battle.step_ns, max_steps: 4, events: 4, cues: { room: Battle.cue_room, window: 0 }, stores: Battle.stores, phases: Battle.phases, huds: [], merge: |_, b| b }

State : Game.State(Battle.W({}), {}, Battle.Ev, Cue)

# Two persons who say nothing, `apart` metres between the first rows. Squads of the side 0 have even
# numbers.
field : U32, U32, F32 -> State
field = |pikes, muskets, apart|
	Game.start(spec, { battle: World.start({ seed: 7, players: [Person, Person], army: { pikes, muskets, row: 4 }, apart }, Tables.sides, Tables.shapes), rest: {} })

after : State, U64 -> State
after = |g, steps| if (steps == 0) g else after(Game.one(spec, g, {}, {}).0, steps - 1)

told : State, U32, Order -> State
told = |g, side, order| {
	w = g.user.battle
	{ ..g, user: { battle: { ..w, talk: { ..w.talk, orders: w.talk.orders.append({ side, order }) } }, rest: {} } }
}

edited : State, U32, (Things.Squad -> Things.Squad) -> State
edited = |g, number, f| {
	w = g.user.battle
	{ ..g, user: { battle: { ..w, army: { ..w.army, squads: w.army.squads.update(id_of(g, number), f) } }, rest: {} } }
}

id_of : State, U32 -> Store.Id
id_of = |g, number| g.user.battle.army.squads.fold(Store.Id.none, |found, id, s| if (s.number == number) id else found)

squad : State, U32 -> Things.Squad
squad = |g, number| g.user.battle.army.squads.get(id_of(g, number)) ?? crash "the squad ${number.to_str()} is gone"

men : State, U32 -> U32
men = |g, number| g.user.battle.army.squads.get(id_of(g, number)).map_ok(|s| s.men) ?? 0

# The most that a man of a squad is away from his place.
off_place : State, U32 -> F32
off_place = |g, number| {
	s = squad(g, number)
	id = id_of(g, number)
	g.user.battle.army.men.fold(
		0,
		|most, _, m| if m.squad == id {
			p = Things.place(s.shape, m.number, s.pose())
			most.max(((p.x - m.x) * (p.x - m.x) + (p.z - m.z) * (p.z - m.z)).sqrt())
		} else {
			most
		},
	)
}

# The shots of each step.
shots : State, U64 -> List(U64)
shots = |g, steps| {
	var $g = g
	var $all = []
	var $i = 0.U64
	while $i < steps {
		$g = after($g, 1)
		$all = $all.append($g.user.battle.talk.shots.len())
		$i = $i + 1
	}
	$all
}

# Far armies do nothing: nobody falls, nobody walks, courage stays.
expect {
	g = after(field(1, 1, 200), 100)
	[0, 1, 2, 3].all(|n| men(g, n) == 74 and squad(g, n).morale == 1 and off_place(g, n) < 0.2)
}

# A march ends at its place, with the look of the order, and all men are at their places.
expect {
	start = field(0, 1, 200)
	from = squad(start, 0)
	order = March({ who: One(id_of(start, 0)), at: { x: from.x + 14, z: from.z + 10 }, front: { x: 1, z: 0 } })
	going = after(told(start, 0, order), 40)
	done = after(going, 460)
	s = squad(done, 0)
	squad(going, 0).task == March and s.task == Stand and (s.x - from.x - 14).abs() < 0.1 and (s.z - from.z - 10).abs() < 0.1 and s.dx > 0.999 and off_place(done, 0) < 0.3
}

# An order for a squad of the other side, and one for an attack on friends, change nothing. A point
# out of the map ends in it.
expect {
	g = field(1, 1, 200)
	told_of = |s| (s.goal, s.task, s.form, s.hold, s.front)
	quiet = [
		(1, March({ who: One(id_of(g, 0)), at: { x: 200, z: 200 }, front: { x: 0, z: 1 } })),
		(1, March({ who: Many([id_of(g, 0)]), at: { x: 200, z: 200 }, front: { x: 0, z: 1 } })),
		(0, Attack({ who: One(id_of(g, 0)), foe: id_of(g, 2) })),
		(1, Take({ who: Many([id_of(g, 0)]), form: Column })),
		(0, Stop(One(Store.Id.none))),
	].all(|(side, order)| told_of(squad(after(told(g, side, order), 2), 0)) == told_of(squad(after(g, 2), 0)))
	out = squad(after(told(g, 0, March({ who: One(id_of(g, 0)), at: { x: -900, z: 9999 }, front: { x: 0, z: 0 } })), 1), 0).goal
	quiet and out == { x: 12, z: 500 }
}

# Each form has all men at its places, and a line of 72 is 24 wide.
expect {
	g = field(0, 1, 200)
	[Line, Column, Hollow].all(
		|form| {
			taken = after(told(g, 0, Take({ who: One(id_of(g, 0)), form })), 400)
			squad(taken, 0).form == form and off_place(taken, 0) < 0.3
		},
	)
}

# Each shot is a cue for the smoke, those of all steps since the last picture.
expect {
	start = field(0, 1, 18)
	fired = shots(start, 190).fold(0.U64, |sum, n| sum + n)
	cues = after(start, 190).cues.fold(
		0.U64,
		|n, news| match news {
			Start({ what: Shot(_), .. }) => n + 1
			_ => n
		},
	)
	fired > 48 and cues == fired
}

# Muskets fire one rank after the other: a volley is at most a third of the men, the next one is not
# at once, and nobody fires twice before he has loaded.
expect {
	all = shots(field(0, 1, 18), 190)
	sum = |from, len| all.sublist({ start: from, len }).fold(0, |n, k| n + k)
	first = all.find_first_index(|n| n > 0) ?? 999
	first < 80 and sum(first, 12) > 30 and sum(first, 12) <= 48 and sum(first + 14, 20) == 0 and sum(first, 160 - first) <= 144
}

# Who has fired loads for the time of the rules, 8 s: 40 steps after the first shots a rank still loads.
expect {
	g = field(0, 1, 18)
	first = shots(g, 100).find_first_index(|n| n > 0) ?? 0
	loads = after(g, first + 41).user.battle.army.men.fold(0.U32, |n, _, m| if (m.duty == Loading) n + 1 else n)
	loads >= 32
}

# A line that turns around gives each man the nearest place, so nobody walks through the squad.
expect {
	g = field(0, 1, 200)
	from = squad(g, 0)
	turned = after(told(g, 0, March({ who: One(id_of(g, 0)), at: { x: from.x, z: from.z }, front: { x: 0, z: 0 - from.dz } })), 200)
	most = turned.user.battle.army.men.fold(
		0.F32,
		|far, id, m| match g.user.battle.army.men.get(id) {
			Ok(b) if m.number < Things.officer => far.max(((b.x - m.x) * (b.x - m.x) + (b.z - m.z) * (b.z - m.z)).sqrt())
			_ => far
		},
	)
	squad(turned, 0).dz == 0 - from.dz and off_place(turned, 0) < 0.3 and most < 3
}

# Out of range nobody fires, and no squad gives the order. A shot is weaker and rarer from far.
expect shots(field(0, 1, 32), 120).all(|n| n == 0) and squad(after(field(0, 1, 32), 120), 0).volley == 0 and Fight.harm_at(100, 0) == 100 and Fight.harm_at(100, 1) < 50 and Fight.hits_at(0) > 2 * Fight.hits_at(1)

# Pikes that reach muskets win, and the muskets run. Who runs gets away from the enemy, and does not
# hear orders.
expect {
	g = field(1, 1, 60)
	near_ = told(edited(g, 2, |s| { ..s, x: 256, z: 250 }), 0, Stop(One(id_of(g, 2))))
	charge = told(near_, 0, Attack({ who: One(id_of(g, 2)), foe: id_of(g, 1) }))
	fought = after(charge, 1300)
	(pikes, muskets) = (squad(fought, 2), squad(fought, 1))
	deaf = squad(after(told(fought, 1, Stop(One(id_of(g, 1)))), 1), 1)
	pikes.men > men(fought, 1) and muskets.routs > 0 and !pikes.broken and (muskets.broken == False or deaf.broken)
}

# A squad with no courage runs, comes back once when it is safe, and the second time it goes home.
expect {
	g = field(0, 1, 160)
	ran = after(edited(g, 0, |s| { ..s, morale: 0.1 }), 10)
	back = after(ran, 300)
	again = after(edited(back, 0, |s| { ..s, morale: 0.1 }), 10)
	squad(ran, 0).broken and squad(ran, 0).z < squad(g, 0).z and !squad(back, 0).broken and squad(back, 0).routs == 1 and squad(after(again, 300), 0).broken
}

# The side with less than a tenth of its men in order has lost.
expect {
	g = field(0, 1, 160)
	w = edited(g, 0, |s| { ..s, men: 8 }).user.battle
	few = |lost| World.winner({ ..w, base: { ..w.base, lost: [lost, 0] } })
	few(66) == Goes and few(80) == Won(1)
}

# The squads of a pair look and think in the same step, so no side sees or stops first: with equal
# land both have the same distance to the enemy after each step.
expect {
	g = Game.start(spec, { battle: World.start({ seed: 7, players: [Computer, Computer], army: { pikes: 0, muskets: 1, row: 4 }, apart: 40 }, Tables.sides, Tables.shapes), rest: {} })
	var $g = g
	var $same = True
	var $i = 0.U64
	while $i < 320 {
		$g = after($g, 1)
		(a, b) = (squad($g, 0), squad($g, 1))
		$same = $same and a.volley == b.volley and (a.foe == Store.Id.none) == (b.foe == Store.Id.none) and (a.task == Stand) == (b.task == Stand)
		$i = $i + 1
	}
	$same and squad($g, 0).volley > 0
}

# No squad in order: the same.
expect {
	g = field(0, 1, 160)
	World.winner(g.user.battle) == Goes and World.winner(edited(g, 0, |s| { ..s, broken: True }).user.battle) == Won(1)
		and World.winner(edited(edited(g, 0, |s| { ..s, broken: True }), 1, |s| { ..s, broken: True }).user.battle) == Nobody
}

# A dead man stays as a body, the man behind him takes his place, and his squad loses courage; more
# with an officer.
expect {
	g = field(0, 1, 160)
	killed = |number| {
		w = g.user.battle
		id = w.army.men.fold(Store.Id.none, |found, id, m| if (m.squad == id_of(g, 0) and m.number == number) id else found)
		after({ ..g, user: { battle: { ..w, army: { ..w.army, men: w.army.men.update(id, |m| { ..m, hp: 0 }) } }, rest: {} } }, 2)
	}
	(man, officer) = (killed(3), killed(Things.officer))
	held = |state, number| state.user.battle.army.men.fold(0, |n, _, m| if (m.squad == id_of(g, 0) and m.number == number) n + 1 else n)
	men(man, 0) == 73 and man.user.battle.army.fallen.len() == 1 and held(man, 3) == 1 and held(man, 51) == 0 and squad(man, 0).morale < 1
		and squad(officer, 0).morale < squad(man, 0).morale and !squad(officer, 0).officer
}

# One squad goes to the place that the player sees before the order goes out, as in a list of one.
expect {
	g = field(0, 1, 160)
	w = g.user.battle
	id = w.army.squads.fold(Store.Id.none, |found, i, s| if (s.number == 0) i else found)
	end = |who| {
		sent = Orders.obey(w, 0, March({ who, at: { x: 240, z: 230 }, front: { x: 3, z: 4 } }))
		sent.army.squads.get(id).map_ok(|s| (s.goal, s.front, s.task == March)) ?? ({ x: 0, z: 0 }, { x: 0, z: 0 }, False)
	}
	(goal, front, goes) = end(One(id))
	(goal2, front2, _) = end(Many([id]))
	near = |a, b| (a - b).abs() < 0.001
	goes and near(goal.x, goal2.x) and near(goal.z, goal2.z) and near(front.x, 0.6) and near(front.z, 0.8) and front == front2
}

# A field of one kind of ground, with the layer of the bodies.
uniform : U32 -> Grid
uniform = |kind|
	Grid.square({ width: Land.cells, height: Land.cells, cell: Land.cell, x: 0, z: 0 })
		.layer("ground", Land.ground_paces, |_| kind)
		.amounts("bodies", Land.body_paces, Land.body_levels)

# 2,000 bodies, 3 on each of 660 cells: a strip of 30 x 22 cells around the march.
strewn : Grid, { x : F32, z : F32 }, U32 -> Grid
strewn = |grid, from, n|
	if n == 2000 {
		grid
	} else {
		at = { x: from.x - 12 + ((n % 660) % 30).to_f32() * 2, z: from.z - 22 + ((n % 660) // 30).to_f32() * 2 }
		strewn(Going.body(grid, at, 1), from, n + 1)
	}

# The steps that squad 0 takes to march 30 m east over `grid`.
marched : (State, { x : F32, z : F32 } -> Grid) -> U64
marched = |grid_of| {
	start = field(0, 1, 200)
	from = { x: squad(start, 0).x, z: squad(start, 0).z }
	w = start.user.battle
	laid = { ..start, user: { battle: { ..w, field: { ..w.field, grid: grid_of(start, from) } }, rest: {} } }
	order = March({ who: One(id_of(laid, 0)), at: { x: from.x + 30, z: from.z }, front: { x: 1, z: 0 } })
	until_there(told(laid, 0, order), from.x + 30, 0)
}

until_there : State, F32, U64 -> U64
until_there = |g, x, steps|
	if (squad(g, 0).x - x).abs() < 0.2 or steps > 4000 {
		steps
	} else {
		until_there(after(g, 5), x, steps + 5)
	}

# The march takes the time that the table of the ground says, within 5 %.
expect {
	meadow = marched(|_, _| uniform(Land.meadow)).to_f32()
	takes = |steps, pace| (steps.to_f32() * pace / meadow - 1).abs() < 0.05
	takes(marched(|_, _| uniform(Land.road)), 1.25)
		and takes(marched(|_, _| uniform(Land.shore)), 0.5)
		and takes(marched(|_, from| strewn(uniform(Land.meadow), from, 0)), 0.5)
}
