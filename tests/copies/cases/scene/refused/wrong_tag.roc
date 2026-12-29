# refused: Thing.spawn(Kind.Lapm).at(0, 3, 0),
app [main] {
	assets: "../../../../../packages/assets/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import scene.Level
import scene.Thing

# A wrong tag of the game is an error at its line.
Kind := [Lamp, Coin]

yard : Level(Kind)
yard = Level.new({}).things([
	Thing.wall(9, 1, 9),
	Thing.spawn(Kind.Lapm).at(0, 3, 0),
	Thing.spawn(Kind.Coin),
])

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
