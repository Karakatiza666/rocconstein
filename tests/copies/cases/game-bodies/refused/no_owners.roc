# refused: Owners.of: no body ever got an owner
# `phases` has no `Owners.fill`.
app [main] {
	core: "../../../../../packages/core/main.roc",
	cpu: "../../../../../packages/phys-cpu/main.roc",
	game: "../../../../../packages/game/main.roc",
	pf: platform "../../../platform/main.roc",
	phys: "../../../../../packages/phys/main.roc",
	roc: "nightly-2026-12-16-0107675",
}

import pf.App
import core.Game
import core.Store
import cpu.Inline
import game.Bodies
import game.Body
import game.Loop
import game.Owners
import phys.Phys
import phys.Sim

Crate := { body : Body, hp : U64 }.{
	body : Crate -> Body
	body = |c| c.body

	with_body : Crate, Body -> Crate
	with_body = |c, changed| { ..c, body: changed }

	spec : Crate -> Phys.Spec
	spec = |c| Phys.solid(Sphere({ r: 0.5 }), c.body.at)

	pose3 : Crate -> Store.Pose3
	pose3 = |c| c.body.at

	alive : Crate -> Bool
	alive = |c| c.hp > 0
}

W : { sim : Sim(Inline), crates : Store(Crate), owners : Owners(Store.Id) }

sim : Game.Lens(W, Sim(Inline), b, c)
sim = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

crates : Game.Lens(W, Store(Crate), b, c)
crates = |w, b, f| {
	(a, c) = f(w.crates, b)
	({ ..w, crates: a }, c)
}

game_spec : Game.Spec(W, {}, {}, [Nothing], Loop.Lent({}, {}, {}))
game_spec = {
	step_ns: 16666667,
	max_steps: 1,
	events: 1,
	cues: { room: 1, window: 0 },
	stores: [Game.store3("crates", crates)],
	phases: [
		Loop.contacts("contacts", sim, |g, _, _| g),
		Bodies.follow("follow", crates, sim),
		Game.run("who", |g, _| if (g.read(|w| w.owners.of(Phys.Body.make(0, 0))) == Err(Nobody)) g else g),
		Bodies.drive("drive", crates, sim),
		Loop.seal("seal", sim),
	],
	huds: [],
	merge: |a, _| a,
}

started : Game.State(W, {}, {}, [Nothing])
started = Game.start(game_spec, {
	sim: Sim.start(Phys.config(4), Inline.new([])) ?? crash "the world does not take this config",
	crates: Store.with_capacity3(4).spawn3({ body: Body.new(Phys.identity), hp: 1 }).0,
	owners: Owners.new(4),
})

run : Game.State(W, {}, {}, [Nothing]), U64 -> Game.State(W, {}, {}, [Nothing])
run = |state, n| if (n == 0) state else run(Game.one(game_spec, state, {}, Loop.lend({}, {}, Vsync, {}, [])).0, n - 1)

ticks : U64
ticks = Game.tick(run(started, 3))

main : App(U64)
main = App.{ cases: 1, init: |_, _| ticks, turn: |m, _| m }
