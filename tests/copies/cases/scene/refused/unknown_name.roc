# refused: the thing at (4, 0, 2) points to gaet
app [main] {
	assets: "../../../../../packages/assets/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../../../packages/scene/main.roc",
}

import pf.App
import scene.Level
import scene.Ref
import scene.Thing

# A guard walks to a name that no thing has.
Kind := [Guard({ to : Ref })]

yard : Level.Built(Kind)
yard = Level.new({}).things([
	Thing.wall(1, 1, 1).named(Ref.of("gate")),
	Thing.spawn(Kind.Guard({ to: Ref.of("gaet") })).at(4, 0, 2),
]).build().resolve(|Guard({ to }), ref| Guard({ to: ref(to) }))

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
