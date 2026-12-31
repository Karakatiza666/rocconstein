# The copy check of a town (tests/copies): a step makes no list. `town.sh` puts it beside the
# modules of the demo.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | town | 40 steps of a town at work: walks, work, loads, training and the step of the town |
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
}

import pf.App
import Busy
import Drive

Model : Drive.Game

main : App(Model)
main = App.{ cases: 1, init, turn: |g, _| Drive.steps(g, 40) }

init : U64, U64 -> Model
init = |_, n| Drive.steps(Busy.game(n), 400)
