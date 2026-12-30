# refused: the rope from post to hook (line 4): no part of the rig has the name hook. The names are post
app [main] {
	core: "../../../../../packages/core/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import core.Game
import scene.Part
import scene.Ref
import scene.Rope
import scene.Rig

swing : Game.Lens(F32, F32, b, c)
swing = |s, b, f| f(s, b)

gate : Rig.Built(F32)
gate = Rig.new({}).own(2, Part.box(1, 1, 1).hinge(Y, swing).named(Ref.of("post"))).own(4, Rope.between(Ref.of("post"), Ref.of("hook"), 2)).build()

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
