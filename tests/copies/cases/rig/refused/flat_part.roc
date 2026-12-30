# refused: the sizes of a body are above 0
app [main] {
	core: "../../../../../packages/core/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import core.Game
import scene.Part
import scene.Rig

swing : Game.Lens(F32, F32, b, c)
swing = |s, b, f| f(s, b)

gate : Rig.Built(F32)
gate = Rig.new({}).own(3, Part.box(1, 0, 1).hinge(Y, swing)).build()

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
