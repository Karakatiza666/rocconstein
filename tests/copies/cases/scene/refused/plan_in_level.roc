# refused: does not have a method named to_level_part
app [main] {
	assets: "../../../../../packages/assets/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import scene.Do
import scene.Level

# A plan is not a thing of a level.
yard : Level([Lamp])
yard = Level.new({}).own(3, Do.wait(2))

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
