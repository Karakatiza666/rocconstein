# refused: to_part_part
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
import scene.Thing

swing : Game.Lens(F32, F32, b, c)
swing = |s, b, f| f(s, b)

gate : Rig.Built(F32)
gate = Rig.new({}).own(3, Part.box(1, 1, 1).own(4, Thing.wall(1, 1, 1))).build()

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
