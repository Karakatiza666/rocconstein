# refused: line 12: `gate` has a look already
app [main] {
	assets: "../../../../../packages/assets/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import assets.Look
import scene.Level
import scene.Ref
import scene.Thing

# Two looks on one thing of a `.rocl` file.
yard : Level([Lamp])
yard = Level.new({}).own(10, Thing.wall(1, 1, 1).named(Ref.of("gate")).own(11, Look.ball(1, 0)).own(12, Look.ball(2, 0)))

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
