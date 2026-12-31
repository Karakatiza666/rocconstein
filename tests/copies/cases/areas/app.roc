app [Model, main] {
	areas: "../../../../packages/areas/main.roc",
	math: "../../../../packages/math/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../../../packages/scene/main.roc",
}

import pf.App
import areas.Areas
import areas.Heights
import math.Random

# The cases of `areas`, in the order of bounds.txt: `n` points asked in each turn.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | loop | `at` with no index |
# | 1 | index | `at` in an index |
# | 2 | edge | `edge` |
# | 3 | heights | `Heights.at`, with a flat road and a cut lake |

Model : { n : U64, map : Areas.Built(U64), heights : Heights, seen : U64 }

main : App(Model)
main = App.{ cases: 4, init, turn }

init : U64, U64 -> Model
init = |case, n| {
	map =
		Areas.new({ side: 512, below: 0 })
			.add([
				Areas.outline(1, [(100, 190), (150, 184), (168, 222), (140, 262), (92, 250)]).round(10).add([Areas.circle(2, 128, 216, 9)]),
				Areas.line(3, 3, [(40, 40), (180, 120), (250, 262), (330, 400), (470, 470)]).round(20),
				Areas.line(4, 9, [(0, 300), (120, 286), (250, 262), (380, 250), (512, 214)]).round(30).flat({ by: 0, bank: 4 }),
				Areas.circle(5, 250, 262, 8).level({ at: 1, bank: 6 }).cut({ depth: 2, bank: 5 }),
			])
			.build()
	{ n, map: if (case == 1) map.indexed(2) else map, heights: map.heights(), seen: case }
}

# The case is `seen` in the first turn, and after it the sum of the answers above 4.
turn : Model, U64 -> Model
turn = |{ n, map, heights, seen }, t| {
	case = seen % 4
	var $sum = 0.U64
	var $i = 0.U64
	while $i < n {
		key = ($i + t * n).to_u32_wrap()
		p = { x: Random.at({ seed: 1, key, salt: 0 }).unit() * 512, z: Random.at({ seed: 1, key, salt: 1 }).unit() * 512 }
		$sum = $sum + (
			if case == 2 {
				match map.edge(p, 4) {
					Edge(e) => e.number
					NoEdge => 0
				}
			} else if case == 3 {
				(heights.at(|x, z| (x + z) * 0.01, p.x, p.z) * 16).floor_to_u64_try() ?? 0
			} else {
				map.at(p)
			}
		)
		$i = $i + 1
	}
	{ n, map, heights, seen: $sum * 4 + case }
}
