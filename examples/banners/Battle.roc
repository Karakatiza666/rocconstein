import navgrid.Flows
import rb.Game
import rb.Store
import Cue
import Fight
import Orders
import Squads
import Tactics
import Things
import World

## The step of a battle, for the game with a picture and for a match without one. The world has the
## state of the battle and any other part `v` of the program around it.
Battle :: [].{

	W(v) : { battle : World.State, rest : v }

	Ev : [NoEvent]

	at_battle : Game.Lens(Battle.W(v), World.State, b, c)
	at_battle = |{ battle, rest }, b, f| {
		(a, c) = f(battle, b)
		({ battle: a, rest }, c)
	}

	at_men : Game.Lens(Battle.W(v), Store(Things.Man), b, c)
	at_men = |{ battle: w, rest }, b, f| {
		{ base, army: { men, squads, fallen, seats }, field, talk } = w
		(a, c) = f(men, b)
		({ battle: { base, army: { men: a, squads, fallen, seats }, field, talk }, rest }, c)
	}

	at_squads : Game.Lens(Battle.W(v), Store(Things.Squad), b, c)
	at_squads = |{ battle: w, rest }, b, f| {
		{ base, army: { men, squads, fallen, seats }, field, talk } = w
		(a, c) = f(squads, b)
		({ battle: { base, army: { men, squads: a, fallen, seats }, field, talk }, rest }, c)
	}

	stores : List(Game.Part(Battle.W(v), Battle.Ev, Cue))
	stores = [
		Game.store_gone3("men", Battle.at_men, |g, _, man| g.over(Battle.at_battle, |w| Fight.bury(w, man))),
		Game.store3("squads", Battle.at_squads),
	]

	## The order matters: a squad reads the men of the step before, and the men read the new pose of
	## their squad.
	phases : List(Game.Phase(Battle.W(v), i, Battle.Ev, Cue, x))
	phases = [
		Game.run("orders", |g, c| g.over(Battle.at_battle, |w| ordered(begun(w, c.tick)))),
		Game.run("rivals", |g, _| g.over(Battle.at_battle, Tactics.step)),
		Game.run("near", |g, _| g.over(Battle.at_battle, filled)),
		Game.run("squads", |g, _| g.over(Battle.at_battle, Squads.step)),
		Game.run("paths", |g, _| g.over(Battle.at_battle, worked)),
		Game.run("dress", |g, _| g.over(Battle.at_battle, Squads.dressed)),
		Game.run("men", |g, _| g.over(Battle.at_battle, Fight.step)),
		Game.run("hits", |g, _| g.over(Battle.at_battle, Fight.hurt)),
		Game.run(
			"noises",
			|g, _| {
				noises = g.read(|w| w.battle.talk.noises)
				noises.fold(g, |g1, n| g1.cue(0, cue_of(n)))
			},
		),
		# After the noises: when the list of the cues is full, a sound counts more than a puff.
		Game.run(
			"shots",
			|g, _| {
				shots = g.read(|w| w.battle.talk.shots)
				shots.fold(g, |g1, shot| g1.cue(0, Shot(shot)))
			},
		),
	]

	## The room for the cues of a frame: each shot of its steps is one.
	cue_room : U64
	cue_room = 4096

	step_ns : U64
	step_ns = 50000000
}

begun : World.State, U64 -> World.State
begun = |w, tick| {
	{ base: { tick: _, seed, players, arms, forms, lost }, army, field, talk: { briefs, tallies, orders, hits, shots, noises, dress, dresser } } = w
	{ base: { tick: tick.to_u32_wrap(), seed, players, arms, forms, lost }, army, field, talk: { briefs, tallies, orders, hits, shots: shots.clear(), noises: noises.clear(), dress, dresser } }
}

# The orders of the last frame or of the network, in their order.
ordered : World.State -> World.State
ordered = |w|
	if w.talk.orders.is_empty() {
		w
	} else {
		orders = w.talk.orders
		done = orders.fold({ ..w, talk: { ..w.talk, orders: [] } }, |w1, o| Orders.obey(w1, o.side, o.order))
		{ ..done, talk: { ..done.talk, orders: List.with_capacity(256) } }
	}

filled : World.State -> World.State
filled = |w| {
	{ base, army, field: { grid, flows, near }, talk } = w
	{ base, army, field: { grid, flows, near: near.fill_marked3(army.men, |m| m.side) }, talk }
}

worked : World.State -> World.State
worked = |w| {
	{ base, army, field: { grid, flows, near }, talk } = w
	# The paths follow the bodies every 10 s. The walk reads them at once.
	paths = if (base.tick % 200 == 199) grid.renew() else grid
	{ base, army, field: { grid: paths, flows: flows.work(paths, Flows.step_limit), near }, talk }
}

cue_of : World.Noise -> Cue
cue_of = |{ what, x, y, z }| match what {
	Volley => Volley({ x, y, z })
	Clash => Clash({ x, y, z })
	Broke => Broke({ x, y, z })
	Rallied => Rallied({ x, y, z })
}
