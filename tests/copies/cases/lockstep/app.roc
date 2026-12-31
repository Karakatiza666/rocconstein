app [Model, main] {
	core: "../../../../packages/core/main.roc",
	lockstep: "../../../../packages/lockstep/main.roc",
	net: "../../../../packages/net/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import core.Game
import core.Store
import lockstep.Lockstep
import net.Prints
import pf.App

# The cases of `lockstep`, in the order of bounds.txt: a match with no other player whose world has
# `n` units. A copy of the world, or of the hashes of its units, would grow with `n`.
#
# | Case | Name | What a turn does |
# | --- | --- | --- |
# | 0 | calm | 20 steps with one hash of all units |
# | 1 | orders | the same, with an order that moves all units |

Unit := { x : F32 }.{
	pose : Unit -> Store.Pose
	pose = |u| { x: u.x, y: 0, angle: 0 }

	alive : Unit -> Bool
	alive = |_| True
}

Order := [Push(F32)].{
	encoder_for : _
	parser_for : _
}

World : { units : Store(Unit), line : Lockstep(Order) }

Model : { game : Game.State(World, {}, {}, {}), now : U64 }

main : App(Model)
main = App.{ cases: 2, init, turn }

step_ns : U64
step_ns = 50000000

at_line : Game.Lens(World, Lockstep(Order), b, c)
at_line = |w, b, f| {
	(a, c) = f(w.line, b)
	({ ..w, line: a }, c)
}

at_units : Game.Lens(World, Store(Unit), b, c)
at_units = |w, b, f| {
	(a, c) = f(w.units, b)
	({ ..w, units: a }, c)
}

act : Game.World(World, {}, {}), U64, Lockstep.Said(Order) -> Game.World(World, {}, {})
act = |g, _, said|
	match said {
		Order(Push(by)) => g.over(at_units, |s| s.each({}, |u, _| { x: u.x + by }))
		Left => g
	}

prints : World, Prints -> Prints
prints = |w, p| p.store("units", w.units, |h, u| h.f32(u.x))

spec : {} -> Game.Spec(World, {}, {}, {}, {})
spec = |{}| {
	step_ns,
	max_steps: 4,
	events: 0,
	cues: { room: 4, window: 4 },
	stores: [Game.store("units", at_units)],
	phases: [Lockstep.phase("orders", at_line, { act, prints })],
	huds: [],
	merge: |_, later| later,
}

init : U64, U64 -> Model
init = |_, n| {
	units = List.repeat({}, n).fold_with_index(Store.with_capacity(n), |s, _, i| s.spawn({ x: i.to_f32() }).0)
	line : Lockstep(Order)
	line = Lockstep.new({ rules: 1, step_ns, turn: 2, every: 20 }).over_room(|r| r.solo({ name: "", pick: 0 }, [])).begin()
	{ game: Game.start(spec({}), { units, line }), now: 1 }
}

turn : Model, U64 -> Model
turn = |m, case| {
	{ game, now } = m
	ordered = if (case == 1) Game.between(game, |g| g.over(at_line, |l| l.give(Push(0.5)) ?? l)) else game
	frames(ordered, now, 20)
}

frames : Game.State(World, {}, {}, {}), U64, U64 -> Model
frames = |game, now, left|
	if left == 0 {
		{ game, now }
	} else {
		heard = Game.between(game, |g| g.over(at_line, |l| l.frame(now)))
		(stepped, _) = Game.step(spec({}), heard, { now_ns: now, first: {}, later: {} }, {})
		frames(Game.sent(stepped), now + step_ns, left - 1)
	}
