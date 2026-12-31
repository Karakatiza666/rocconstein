# The copy check of a war (tests/copies): a step of examples/banners makes no list. `war.sh` puts
# it beside the modules of the demo.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | war | 40 steps with two hard computers, their towns and their soldiers |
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
import Battle
import Crowd
import Cue
import War

spec : Game.Spec(War.W({}), {}, Battle.Ev, Cue, {})
spec = { step_ns: Battle.step_ns, max_steps: 4, events: 4, cues: { room: 64, window: 0 }, stores: War.stores, phases: War.phases, huds: [], merge: |_, b| b }

Model : Game.State(War.W({}), {}, Battle.Ev, Cue)

main : App(Model)
main = App.{ cases: 1, init, turn: |g, _| after(g, 40) }

after : Model, U64 -> Model
after = |g, steps| if (steps == 0) g else after(Game.one(spec, g, {}, {}).0, steps - 1)

# 2,180 steps first: the first use of a list makes its memory own, and so does the first
# building that a town finishes. A finished lesson makes a new table of figures, so the war is one
# with no lesson in the counted steps.
init : U64, U64 -> Model
init = |_, n| after(Game.start(spec, Crowd.war(4, n)), 2180)
