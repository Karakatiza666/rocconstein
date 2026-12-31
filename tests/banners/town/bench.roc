# The time of a step of a town with 1,000 peasants and 100 buildings, for tests/banners/town.sh
# bench: one word after the start and two in each step, after the town and after the fields of
# paths, so that the host can time them.
app [main!] {
	areas: "../../packages/areas/main.roc",
	assets: "../../packages/assets/main.roc",
	math: "../../packages/math/main.roc",
	navgrid: "../../packages/navgrid/main.roc",
	pf: platform "../../tests/determinism/platform/main.roc",
	phys: "../../packages/phys/main.roc",
	ranks: "../../packages/ranks/main.roc",
	rb: "../../packages/core/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../packages/scene/main.roc",
}

import pf.Out
import Busy
import Drive
import Town

main! : U32 => {}
main! = |_| {
	var $g = Drive.steps(Busy.game(1000), 100)
	Out.emit!(Town.hash($g.town))
	var $i = 0.U32
	while $i < 600 {
		{ town, grid, flows, guards, tick } = $g
		(next, changed, asked) = Town.step(town, { tick, grid, guards, soldiers: [0, 0], eaters: [0, 0], payers: [0, 0], foes: [2, 1] }, flows)
		Out.emit!(next.peasants.len())
		$g = { town: Town.drained(next), grid: changed, flows: asked.work(changed, 8192), guards, tick: tick + 1 }
		Out.emit!(next.peasants.len())
		$i = $i + 1
	}
	Out.emit!($g.town.houses.len())
	Out.emit!(Town.hash($g.town))
}
