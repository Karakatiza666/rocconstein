app [Model, main] {
	areas: "../../../packages/areas/main.roc",
	math: "../../../packages/math/main.roc",
	pf: platform "../../copies/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../packages/scene/main.roc",
}

import pf.App
import areas.Areas
import areas.Heights
import math.Random

# The time of `at` (tests/areas/speed.mjs) on a map of 512 m with 12 areas and 40 houses: case 0
# makes `n` points, case 1 asks the index for each of them, case 2 the map with no index.
# Case 3 gives the height at 10,000 samples of a road and a lake, one metre apart, as the maker of a tile.

Model : { n : U64, plain : Areas.Built(U64), fast : Areas.Built(U64), heights : Heights, seen : U64 }

main : App(Model)
main = App.{ cases: 4, init, turn }

map : Areas.Built(U64)
map = {
	var $items = [
		Areas.outline(1, [(100, 190), (150, 184), (168, 222), (140, 262), (92, 250)]).round(10).add([Areas.circle(2, 128, 216, 9)]),
		Areas.outline(3, [(196, 330), (240, 318), (281, 340), (262, 384), (205, 378)]).round(12),
		Areas.outline(3, [(300, 60), (380, 50), (420, 130), (330, 150)]).round(8),
		Areas.circle(4, 420, 300, 40),
		Areas.circle(4, 60, 420, 30),
		Areas.circle(5, 250, 262, 8).level({ at: 1, bank: 6 }).cut({ depth: 2, bank: 5 }),
		Areas.outline(6, [(350, 380), (460, 370), (470, 430), (360, 450)]),
		Areas.line(7, 3, [(40, 40), (180, 120), (250, 262), (330, 400), (470, 470)]).round(20),
		Areas.line(7, 3, [(500, 30), (330, 190), (250, 262), (40, 350)]).round(20),
		Areas.line(8, 9, [(0, 300), (120, 286), (250, 262), (380, 250), (512, 214)]).round(30).flat({ by: 0, bank: 4 }),
	]
	var $i = 0.U64
	while $i < 40 {
		x = 40 + ($i % 8).to_f32() * 56
		z = 30 + ($i // 8).to_f32() * 96
		$items = $items.append(Areas.outline(9, [(x, z), (x + 6, z + 1), (x + 5, z + 6), (x - 1, z + 5)]))
		$i = $i + 1
	}
	Areas.new({ side: 512, below: 0 }).add($items).build()
}

init : U64, U64 -> Model
init = |_, n| { n, plain: map, fast: map.indexed(2), heights: map.heights(), seen: 0 }

turn : Model, U64 -> Model
turn = |{ n, plain, fast, heights, seen }, case| {
	var $sum = seen
	var $i = 0.U64
	while $i < n {
		key = $i.to_u32_wrap()
		p = { x: Random.at({ seed: 1, key, salt: 0 }).unit() * 512, z: Random.at({ seed: 1, key, salt: 1 }).unit() * 512 }
		$sum = $sum + (
			if case == 1 {
				fast.at(p)
			} else if case == 2 {
				plain.at(p)
			} else if case == 3 {
				(heights.at(|x, z| (x + z) * 0.01, 200 + ($i % 100).to_f32(), 212 + ($i // 100).to_f32()) * 16).floor_to_u64_try() ?? 0
			} else {
				(p.x + p.z).floor_to_u64_try() ?? 0
			}
		)
		$i = $i + 1
	}
	{ n, plain, fast, heights, seen: $sum }
}
