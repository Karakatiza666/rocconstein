# refused: edit(lamp): nothing in `hut` has that name. The names are door
app [main] {
	assets: "../../../../../packages/assets/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import scene.Ref
import scene.Thing

hut : Thing([Door])
hut = Thing.new({}).named(Ref.of("hut")).things([Thing.spawn(Door).named(Ref.of("door"))]).edit(Ref.of("lamp"), |t| t.at(0, 1, 0))

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
