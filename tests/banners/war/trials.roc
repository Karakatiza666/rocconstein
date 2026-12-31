# The join of the battle and the towns, and the computer of a war, in small cases.
# `tests/banners/war.sh` runs `roc test` on it.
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

import rb.Game
import scene.Ref
import rb.Store
import Battle
import Cue
import Guns
import Order
import Rival
import Tables
import Things
import Town
import War
import World

main! : U32 => {}
main! = |_| {}

spec : Game.Spec(War.W({}), {}, Battle.Ev, Cue, {})
spec = { step_ns: Battle.step_ns, max_steps: 4, events: 4, cues: { room: 64, window: 0 }, stores: War.stores, phases: War.phases, huds: [], merge: |_, b| b }

State : Game.State(War.W({}), {}, Battle.Ev, Cue)

# Two sides that no computer rules.
quiet : State
quiet = Game.start(spec, War.start({ seed: 3, levels: [Person, Person], swap: False }, {}))

after : State, U64 -> State
after = |g, steps| if (steps == 0) g else after(Game.one(spec, g, {}, {}).0, steps - 1)

told : State, U32, Order -> State
told = |g, side, order| {
	{ battle, rest } = g.user
	{ ..g, user: { battle: { ..battle, talk: { ..battle.talk, orders: battle.talk.orders.append({ side, order }) } }, rest } }
}

# `n` new soldiers of a side at a point.
enlisted : State, U32, Things.Role, F32, F32, U32 -> State
enlisted = |g, side, role, x, z, n| {
	var $w = g.user.battle
	var $i = 0.U32
	while $i < n {
		$w = World.enlist($w, side, role, { x, z }, { x: 0, z: 1 })
		$i = $i + 1
	}
	{ ..g, user: { battle: $w, rest: g.user.rest } }
}

squads_of : State, U32 -> List((U32, U32, Things.Role))
squads_of = |g, side| g.user.battle.army.squads.fold([], |all, _, s| if (s.side == side) all.append((s.number, s.men, s.role)) else all)

mine : State, U32 -> List(Store.Id)
mine = |g, side| g.user.rest.war.town.peasants.fold([], |all, id, p| if (p.side == side) all.append(id) else all)

house : State, U32, Str -> Store.Id
house = |g, side, name| {
	kind = row(name)
	g.user.rest.war.town.houses.fold(Store.Id.none, |found, id, h| if (h.side == side and h.kind == kind) id else found)
}

row : Str -> U32
row = |name| (Tables.sides.first().map_ok(|s| s.number(Ref.of(name)) ?? 999) ?? 999).to_u32_wrap()

mind : State, U64 -> Rival.Mind
mind = |g, side| g.user.rest.war.minds.get(side) ?? crash "no mind"

# Each side begins with a town hall that stands, 18 peasants and no soldier, and nobody has won.
expect {
	halls = quiet.user.rest.war.town.houses.fold(0.U64, |n, _, h| if (h.done()) n + 1 else n)
	halls == 2 and mine(quiet, 0).len() == 18 and mine(quiet, 1).len() == 18 and squads_of(quiet, 0).is_empty() and War.winner(quiet.user) == Goes
}

# Soldiers of one side fill a squad of their role up to 72, and the next begins another. The
# squads of the side 0 have even numbers, those of the side 1 odd ones.
expect {
	g = enlisted(enlisted(enlisted(quiet, 0, Pike, 250, 132, 73), 0, Musket, 250, 132, 2), 1, Pike, 250, 382, 1)
	ours = squads_of(g, 0)
	ours == [(0, 72, Pike), (2, 1, Pike), (4, 2, Musket)] and squads_of(g, 1) == [(1, 1, Pike)]
}

# A soldier far from the squad that forms begins another, and an officer joins one that has none.
expect {
	g = enlisted(enlisted(enlisted(quiet, 0, Pike, 250, 132, 3), 0, Pike, 300, 132, 1), 0, Officer, 251, 132, 1)
	officers = g.user.battle.army.squads.fold([], |all, _, s| if (s.officer) all.append(s.men) else all)
	squads_of(g, 0).len() == 2 and officers == [4]
}

# Every man of a squad has a place of its own.
expect {
	g = after(enlisted(quiet, 0, Pike, 250, 132, 30), 1)
	numbers = g.user.battle.army.men.fold([], |all, _, m| all.append(m.number))
	numbers.len() == 30 and numbers.all(|n| numbers.count_if(|o| o == n) == 1)
}

# An order to the town of a person is obeyed, and what a barracks trains becomes a squad.
expect {
	started = told(quiet, 0, Town(Build({ who: Many(mine(quiet, 0)), kind: row("barracks"), x: 280, z: 116 })))
	built = after(started, 1400)
	ordered = told(built, 0, Town(Train({ house: house(built, 0, "barracks"), unit: row("pikeman"), count: 3 })))
	trained = after(ordered, 200)
	squads_of(trained, 0) == [(0, 3, Pike)] and trained.user.rest.war.town.recruits.is_empty()
}

# A side that loses its town hall has lost the war.
expect {
	at_their_hall = after(enlisted(quiet, 0, Pike, 256, 406, 40), 200)
	War.winner(at_their_hall.user) == Won(0)
}

# A computer knows the hall of the other side once its side sees it, and not before.
expect {
	g = Game.start(spec, War.start({ seed: 3, levels: [Easy, Person], swap: False }, {}))
	early = after(g, 450)
	near = after(enlisted(early, 0, Pike, 256, 382, 4), 450)
	!mind(early, 0).seen_hall and mind(near, 0).seen_hall
}

# A computer counts only the soldiers that it sees.
expect {
	g = Game.start(spec, War.start({ seed: 3, levels: [Easy, Person], swap: False }, {}))
	hidden = after(enlisted(g, 1, Musket, 256, 382, 30), 450)
	close = after(enlisted(g, 1, Musket, 256, 120, 30), 450)
	mind(hidden, 0).muskets == 0 and mind(close, 0).muskets > 0
}

# Sight comes from squads, buildings and peasants.
expect {
	g = after(quiet, 9)
	sight = g.user.rest.war.sight
	sight.sees(0, { x: 256, z: 116 }) and !sight.sees(0, { x: 256, z: 396 }) and sight.sees(1, { x: 256, z: 412 })
}

# A lesson that a town learned reaches its soldiers.
expect {
	{ battle, rest } = quiet.user
	harm = |g| World.arms(g.user.battle.base.arms, 0, Pike).melee
	sides = rest.war.town.sides.map_with_index(|s, i| if (i == 0) { ..s, stats: s.stats.finish(row("barracks").to_u64()).finish(row("long_pikes").to_u64()) } else s)
	learned = after({ ..quiet, user: { battle, rest: { ..rest, war: { ..rest.war, town: { ..rest.war.town, sides } } } } }, 8)
	harm(learned) == harm(quiet) + 2
}

# A side that a computer rules puts its peasants to work and builds. No order of a person is in it.
expect {
	g = after(Game.start(spec, War.start({ seed: 3, levels: [Normal, Person], swap: False }, {})), 1200)
	busy = g.user.rest.war.town.peasants.fold(0.U64, |n, _, p| if (p.side == 0 and p.task != Idle) n + 1 else n)
	others = g.user.rest.war.town.peasants.fold(0.U64, |n, _, p| if (p.side == 1 and p.task != Idle) n + 1 else n)
	busy >= 16 and others == 0 and g.user.rest.war.town.houses.fold(0.U64, |n, _, h| if (h.side == 0) n + 1 else n) >= 3
}

# The levels differ in their speed, in the army with which they set out and in what they do.
expect {
	knobs = |level| mind(Game.start(spec, War.start({ seed: 1, levels: [level, Person], swap: False }, {})), 0).plan.knobs
	(knobs(Easy).think, knobs(Normal).think, knobs(Hard).think) == (200, 60, 20)
		and knobs(Hard).army > knobs(Easy).army
		and knobs(Hard).counter
		and !knobs(Easy).learn
}

# The sides have the same sites, turned about the middle.
expect War.sites.len() == 12 and War.sites.all(|s| War.sites.any(|o| o.what == s.what and o.x == 512 - s.x and o.z == 512 - s.z))

# The nations change their places.
expect {
	a = War.start({ seed: 1, levels: [Person, Person], swap: False }, {}).rest.war.town.sides.map(|s| s.stats.hash())
	b = War.start({ seed: 1, levels: [Person, Person], swap: True }, {}).rest.war.town.sides.map(|s| s.stats.hash())
	a.get(0) == b.get(1) and a.get(1) == b.get(0) and a.get(0) != a.get(1)
}

# The peasants of the sides stand turned about the middle.
expect {
	places = |side| quiet.user.rest.war.town.peasants.fold([], |all, _, p| if (p.side == side) all.append((p.x, p.z)) else all)
	theirs = places(1)
	places(0).all(|(x, z)| theirs.any(|(a, b)| (a - (512 - x)).abs() < 0.01 and (b - (512 - z)).abs() < 0.01))
}

# A computer defends when an enemy that it sees is near its town hall.
expect {
	g = Game.start(spec, War.start({ seed: 3, levels: [Normal, Person], swap: False }, {}))
	calm = after(g, 120)
	threatened = after(enlisted(g, 1, Pike, 256, 126, 30), 120)
	mind(calm, 0).mode == Gathers and mind(threatened, 0).mode == Defends
}

# It sets out when its army is as large as its level wants, and not before.
expect {
	g = Game.start(spec, War.start({ seed: 3, levels: [Easy, Person], swap: False }, {}))
	few = after(enlisted(g, 0, Pike, 256, 130, 60), 450)
	many = after(enlisted(g, 0, Pike, 256, 130, 250), 450)
	mind(few, 0).mode == Gathers and mind(many, 0).mode == Attacks
}

# A squad that still fills stays at home where it forms, and a fuller one marches.
expect {
	g = Game.start(spec, War.start({ seed: 3, levels: [Normal, Person], swap: False }, {}))
	marching = |men| after(enlisted(g, 0, Pike, 230, 130, men), 130).user.battle.army.squads.fold(False, |yes, _, s| yes or s.task == March)
	!marching(4) and marching(60)
}

# ---- Guns

# A gun of a side at a point, facing north or south, set up and loaded.
gunned : State, U32, Guns.Kind, F32, F32 -> State
gunned = |g, side, kind, x, z| {
	{ battle, rest } = g.user
	of = rest.war.town.sides.get(side.to_u64()) ?? crash "no side"
	number = row(if (kind == Cannon) "cannon" else "mortar").to_u64()
	stats = of.stats.row(number) ?? crash "no gun"
	front = { x: 0, z: if (z > 256) -1 else 1 }
	(park, men) = Guns.raise(rest.war.guns, battle.army.men, { side, kind, row: number, hp: stats.hp.to_i32_wrap(), crew_hp: 75, colour: Things.team(side), at: { x, z }, front })
	{ ..g, user: { battle: { ..battle, army: { ..battle.army, men } }, rest: { ..rest, war: { ..rest.war, guns: park } } } }
}

the_gun : State -> Guns.Gun
the_gun = |g| g.user.rest.war.guns.guns.fold(Err(NoGun), |_, _, gun| Ok(gun)) ?? crash "no gun"

dead : State, U32 -> U32
dead = |g, side| g.user.battle.base.lost.get(side.to_u64()) ?? 0

# A cannon has a crew of three, sets up, and its ball goes through the men on its line.
expect {
	g = gunned(enlisted(quiet, 1, Pike, 300, 230, 72), 0, Cannon, 300, 200)
	crew = g.user.battle.army.men.fold(0.U32, |n, _, m| if (m.role == Gunner) n + 1 else n)
	fired = after(g, 200)
	crew == 3 and g.user.rest.war.guns.fired == 0 and fired.user.rest.war.guns.fired >= 1 and dead(fired, 1) >= 2
}

# A shell harms all of the other side in its radius.
expect {
	g = gunned(enlisted(quiet, 1, Pike, 300, 235, 72), 0, Howitzer, 300, 200)
	hit = after(g, 200)
	hurt = hit.user.battle.army.men.fold(0.U32, |n, _, m| if (m.side == 1 and m.hp < 100) n + 1 else n)
	hurt + dead(hit, 1) >= 3
}

# A shot costs iron and coal, and a side without them does not fire.
expect {
	g = gunned(enlisted(quiet, 1, Pike, 300, 230, 72), 0, Cannon, 300, 200)
	{ battle, rest } = g.user
	town = rest.war.town
	bare = { ..g, user: { battle, rest: { ..rest, war: { ..rest.war, town: { ..town, stock: town.stock.map(|_| 0) } } } } }
	held = after(bare, 200)
	held.user.rest.war.guns.fired == 0 and the_gun(held).why == Short
}

# Balls bring a wall down, and its place is free again.
expect {
	g = told(quiet, 0, Town(Build({ who: Many([]), kind: row("wall"), x: 0, z: 0 })))
	{ battle, rest } = g.user
	(town, grid) = Town.raised(rest.war.town, battle.field.grid, 1, row("wall").to_u64(), 300, 231)
	walled = gunned({ ..g, user: { battle: { ..battle, field: { ..battle.field, grid } }, rest: { ..rest, war: { ..rest.war, town } } } }, 0, Cannon, 300, 200)
	id = walled.user.rest.war.town.houses.fold(Store.Id.none, |found, i, h| if (h.side == 1 and h.kind == row("wall")) i else found)
	razing = told(walled, 0, Guns({ who: walled.user.rest.war.guns.guns.fold([], |all, i, _| all.append(i)), deed: Raze(id) }))
	# The town of the side 0 sees it, so it may aim.
	fallen = after(razing, 2400)
	id != Store.Id.none and fallen.user.rest.war.town.houses.get(id).is_err()
}

# A gun whose crew is dead goes to the side that stands at it.
expect {
	g = gunned(quiet, 0, Cannon, 300, 200)
	{ battle, rest } = g.user
	men = battle.army.men.fold(battle.army.men, |all, i, m| if (m.role == Gunner) all.update(i, |x| { ..x, hp: 0 }) else all)
	empty = { ..g, user: { battle: { ..battle, army: { ..battle.army, men } }, rest } }
	taken = after(enlisted(empty, 1, Pike, 303, 202, 6), 100)
	the_gun(taken).side == 1 and the_gun(taken).crew >= 1
}

# A gun goes slower through mud than a man does: twice the loss.
expect {
	came = |x, z| {
		g = gunned(quiet, 0, Cannon, x, z)
		who = g.user.rest.war.guns.guns.fold([], |all, i, _| all.append(i))
		gone = after(told(g, 0, Guns({ who, deed: March({ x, z: z + 30 }) })), 400)
		the_gun(gone).z - z
	}
	(open, pond) = (came(300, 200), came(128, 200))
	open > 10 and pond < open * 0.55
}

# A computer with a foundry founds a gun, and its gun goes with its army.
expect {
	g = Game.start(spec, War.start({ seed: 3, levels: [Normal, Person], swap: False }, {}))
	armed = gunned(g, 0, Cannon, 256, 130)
	later = after(enlisted(armed, 0, Pike, 256, 140, 300), 900)
	mind(later, 0).mode == Attacks and the_gun(later).z > 150
}

# A crew gets no new man from itself: only soldiers who are near send one.
expect {
	g = gunned(quiet, 0, Cannon, 300, 200)
	{ battle, rest } = g.user
	first = battle.army.men.fold(Store.Id.none, |found, i, m| if (m.role == Gunner and found == Store.Id.none) i else found)
	less = { ..g, user: { battle: { ..battle, army: { ..battle.army, men: battle.army.men.update(first, |m| { ..m, hp: 0 }) } }, rest } }
	alone = after(less, 450)
	helped = after(enlisted(less, 0, Pike, 303, 202, 6), 450)
	the_gun(alone).crew == 2 and the_gun(helped).crew == 3
}

# The crew of a wreck goes down with it.
expect {
	g = gunned(quiet, 0, Cannon, 300, 200)
	{ battle, rest } = g.user
	guns = rest.war.guns.guns
	broken = guns.fold(guns, |all, i, _| all.update(i, |x| { ..x, hp: 0, state: Wreck, rots: 600 }))
	gone = after({ ..g, user: { battle, rest: { ..rest, war: { ..rest.war, guns: { ..rest.war.guns, guns: broken } } } } }, 20)
	gone.user.battle.army.men.fold(0.U32, |n, _, m| if (m.role == Gunner) n + 1 else n) == 0
}

# A cannon that a foundry trains stands in the field with its crew.
expect {
	{ battle, rest } = quiet.user
	(town, grid) = Town.raised(rest.war.town, battle.field.grid, 0, row("foundry").to_u64(), 290, 130)
	ready = { ..quiet, user: { battle: { ..battle, field: { ..battle.field, grid } }, rest: { ..rest, war: { ..rest.war, town } } } }
	trained = after(told(ready, 0, Town(Train({ house: house(ready, 0, "foundry"), unit: row("cannon"), count: 1 }))), 700)
	gun = the_gun(trained)
	gun.kind == Cannon and gun.side == 0 and gun.crew == 3
}

# ---- More than two seats

four : List(War.Seat)
four = [0.U32, 1, 2, 3].map(|i| { plays: Person, nation: i % 2, team: i % 2, colour: i, start: i })

allied : State
allied = Game.start(spec, War.begin({ seed: 3, map: 0, seats: four }, {}))

# Four seats have their starts, their halls, 18 peasants each and sites turned with them.
expect {
	halls = allied.user.rest.war.town.houses.fold(0.U64, |n, _, h| if (h.done()) n + 1 else n)
	spots = War.sites_of(War.maps.get(0).map_ok(|m| m.starts) ?? [])
	halls == 4 and [0.U32, 1, 2, 3].all(|i| mine(allied, i).len() == 18) and spots.len() == 24 and War.results(allied.user) == [Goes, Goes, Goes, Goes]
}

# Seats of one team do not hurt each other, and they win together.
expect {
	friends = after(enlisted(enlisted(allied, 0, Pike, 250, 200, 30), 2, Pike, 250, 201, 30), 200)
	foes = after(enlisted(enlisted(allied, 0, Pike, 250, 200, 30), 1, Pike, 250, 201, 30), 200)
	{ battle, rest } = allied.user
	town = rest.war.town
	bare = town.houses.fold(town.houses, |all, id, h| if (h.side % 2 == 1) all.update(id, |x| { ..x, built: 0 }) else all)
	over = { battle, rest: { ..rest, war: { ..rest.war, town: { ..town, houses: bare } } } }
	dead(friends, 0) + dead(friends, 2) == 0 and dead(foes, 0) + dead(foes, 1) > 0 and War.winner(over) == Won(0) and War.results(over) == [Won, Lost, Won, Lost]
}

# Soldiers of four seats make squads with numbers of their own.
expect {
	g = enlisted(enlisted(enlisted(enlisted(allied, 3, Pike, 380, 256, 1), 2, Pike, 132, 256, 1), 1, Pike, 256, 380, 1), 0, Pike, 256, 132, 1)
	[0.U32, 1, 2, 3].map(|side| squads_of(g, side).map(|s| s.0)) == [[0], [1], [2], [3]]
}
