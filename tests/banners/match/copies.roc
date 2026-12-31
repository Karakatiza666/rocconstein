# The copy check of a battle (tests/copies): a step of examples/banners makes no list. `match.sh`
# puts it beside the modules of the demo. The armies are close, so that they march, fire and fight.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | fight | 40 steps of two sides that have their orders: all phases, with volleys, blows and deaths |
# | 1 | rivals | the same with two computers, which give orders |
app [Model, main] {
	areas: "../../../../packages/areas/main.roc",
	assets: "../../../../packages/assets/main.roc",
	math: "../../../../packages/math/main.roc",
	navgrid: "../../../../packages/navgrid/main.roc",
	pf: platform "../../../../tests/copies/platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	ranks: "../../../../packages/ranks/main.roc",
	rb: "../../../../packages/core/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../../packages/scene/main.roc",
	troops: "../../../../packages/troops/main.roc",
}

import pf.App
import rb.Game
import rb.Store
import Battle
import Cue
import Tables
import Things
import World

spec : Game.Spec(Battle.W({}), {}, Battle.Ev, Cue, {})
spec = { step_ns: Battle.step_ns, max_steps: 4, events: 4, cues: { room: Battle.cue_room, window: 0 }, stores: Battle.stores, phases: Battle.phases, huds: [], merge: |_, b| b }

Model : Game.State(Battle.W({}), {}, Battle.Ev, Cue)

main : App(Model)
main = App.{ cases: 2, init, turn: |g, _| after(g, 40) }

after : Model, U64 -> Model
after = |g, steps| if (steps == 0) g else after(Game.one(spec, g, {}, {}).0, steps - 1)

# `n` men, and 900 steps of the battle: the first use of a list with room makes its memory own.
init : U64, U64 -> Model
init = |case, n| {
	each = (n // 74 // 2).to_u32_wrap().max(2)
	players = if (case == 0) [Person, Person] else [Computer, Computer]
	w = World.start({ seed: 3, players, army: { pikes: each // 2, muskets: each - each // 2, row: 12 }, apart: 30 }, Tables.sides, Tables.shapes)
	sent = if (case == 0) { ..w, army: { ..w.army, squads: w.army.squads.each(w, |s, w1| attacking(w1, s)) } } else w
	after(Game.start(spec, { battle: sent, rest: {} }), 900)
}

# Each squad goes for the squad of the other side with the next number.
attacking : World.State, Things.Squad -> Things.Squad
attacking = |w, s| {
	other = if (s.number % 2 == 0) s.number + 1 else s.number - 1
	foe = w.army.squads.fold(Store.Id.none, |found, id, o| if (o.number == other) id else found)
	{ ..s, task: Attack(foe) }
}
