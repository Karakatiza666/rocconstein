# refused: `crate`: the sizes of a body are above 0
app [main] {
	assets: "../../../../../packages/assets/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-16-0107675",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import scene.Level
import scene.Ref
import scene.Thing

yard : Level.Built([Crate])
yard = Level.new({}).things([Thing.prop(Box({ hx: 1, hy: 0, hz: 1 })).named(Ref.of("crate"))]).build()

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
