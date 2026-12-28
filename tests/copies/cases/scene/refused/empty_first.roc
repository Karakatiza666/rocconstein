# refused: line 2: `seq`, `first` and `loop` need at least one step
app [main] {
	assets: "../../../../../packages/assets/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-16-0107675",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import scene.Do

plan : Do.Plan([Shoot])
plan = Do.loop({}).own(2, Do.first({})).build()

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
