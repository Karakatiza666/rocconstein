# The time of a step of a war of two hard computers with 5,000 soldiers each, for
# tests/banners/war.sh bench: one word after the start and two in each step, after the step and
# after the computers, so that the host can time them.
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

import pf.Out
import rb.Game
import Battle
import Crowd
import Cue
import War
import World

spec : Game.Spec(War.W({}), {}, Battle.Ev, Cue, {})
spec = {
	step_ns: Battle.step_ns,
	max_steps: 4,
	events: 4,
	cues: { room: 64, window: 0 },
	stores: War.stores,
	phases: War.phases,
	huds: [],
	merge: |_, b| b,
}

Model : Game.State(War.W({}), {}, Battle.Ev, Cue)

alive : War.W({}) -> U64
alive = |w| (World.alive(w.battle, 0) + World.alive(w.battle, 1)).to_u64()

# One step, then what the computers do in it, which the phases leave out here.
one : Model -> Model
one = |g| {
	(next, _) = Game.one(spec, g, {}, {})
	next
}

thought : Model -> Model
thought = |g| {
	{ user, engine, events, cues } = g
	{ user: War.think(user), engine, events, cues }
}

after : Model, U64 -> Model
after = |g, steps| if (steps == 0) g else after(thought(one(g)), steps - 1)

main! : U32 => {}
main! = |_| {
	{ battle, rest } = Crowd.war(3, 10000)
	{ own, war } = rest
	var $g = after(Game.start(spec, { battle, rest: { own, war: { ..war, thinks: False } } }), 900)
	Out.emit!(War.hash($g.user))
	Out.emit!(alive($g.user))
	var $i = 0.U32
	while $i < 600 {
		next = one($g)
		Out.emit!(Game.tick(next))
		$g = thought(next)
		Out.emit!(Game.tick($g))
		$i = $i + 1
	}
	Out.emit!(alive($g.user))
	Out.emit!(War.hash($g.user))
}
