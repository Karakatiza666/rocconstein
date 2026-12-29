# refused: line 3: the item above is a wait
app [main] {
	assets: "../../../../../packages/assets/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import scene.Do

plan : Do.Plan([Shoot])
plan = Do.loop({}).own(2, Do.wait(2).own(3, Do.act(Shoot))).build()

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
