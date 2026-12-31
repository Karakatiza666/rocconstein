app [Model, main] {
	game: "../../../packages/game/main.roc",
	pf: platform "../../copies/platform/main.roc",
	rb: "../../../packages/core/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import game.Overhead
import rb.Store

# The time of `Overhead.pick` (tests/overhead/pick.mjs): case 0 does nothing in a turn, case 1
# picks all of `n` entities, `picks` times in a turn.

picks : U64
picks = 200

Unit := { x : F32, z : F32 }.{
	pose3 : Unit -> Store.Pose3
	pose3 = |u| { x: u.x, y: 0, z: u.z, qx: 0, qy: 0, qz: 0, qw: 1 }
}

Model : { n : U64, over : Overhead, units : Store(Unit), ids : List(Store.Id) }

main : App(Model)
main = App.{ cases: 2, init, turn }

init : U64, U64 -> Model
init = |_, n| {
	n,
	over: Overhead.new(Overhead.config, { x: 256, z: 256 }, 60),
	units: spawn(Store.with_capacity3(n), n),
	ids: List.with_capacity(n),
}

spawn : Store(Unit), U64 -> Store(Unit)
spawn = |store, n|
	if n == 0 {
		store
	} else {
		spawn(store.spawn3(Unit.({ x: 231 + (n % 100).to_f32() * 0.5, z: 251 + (n // 100 % 100).to_f32() * 0.1 })).0, n - 1)
	}

turn : Model, U64 -> Model
turn = |m, case| if (case == 0) m else picked(m, picks)

picked : Model, U64 -> Model
picked = |{ n, over, units, ids }, left|
	if left == 0 {
		{ n, over, units, ids }
	} else {
		found = over.pick({ from: { x: 0, y: 0 }, to: { x: 800, y: 600 }, size: { width: 800, height: 600, scale: 1 }, alpha: 1, lift: 0 }, units, ids.clear())
		if found.len() != n {
			crash "pick: not all entities are in the picture"
		}
		picked({ n, over, units, ids: found }, left - 1)
	}
