# refused: 2 things of the level have the name lamp. Say which one with `inner`
app [main] {
	assets: "../../../../../packages/assets/main.roc",
	pf: platform "../../../platform/main.roc",
	phys: "../../../../../packages/phys/main.roc",
	roc: "nightly-2026-12-16-0107675",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import phys.Phys
import scene.Level
import scene.Ref
import scene.Thing

lamp : Ref
lamp = Ref.of("lamp")

yard : Level.Built([Lamp])
yard = Level.new({}).things([Thing.spawn(Lamp).named(lamp), Thing.spawn(Lamp).named(lamp)]).build()

place : Phys.Pose
place = yard.pose(lamp)

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
