# refused: a wait is 0 or more seconds
app [main] {
	assets: "../../../../../packages/assets/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-16-0107675",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import scene.Do

plan : Do.Plan([Shoot])
plan = Do.seq({}).steps([Do.act(Shoot), Do.wait(-1)]).build()

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
