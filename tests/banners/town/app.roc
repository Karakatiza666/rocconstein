# The plan of Drive.roc until the second era, with the words that tests/banners/town.sh compares
# on every target: after each minute the tick, the peasants and the hash of the town, and at the
# end the tick, the era and the stocks.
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
import Drive
import Town

# 40 minutes. A plan that takes longer fails.
longest : U32
longest = 48000

main! : U32 => {}
main! = |_| {
	var $g = Drive.start(18, { food: 2000, wood: 2500, stone: 2000, gold: 1000, iron: 500, coal: 500 })
	var $at = 0.U64
	var $goes = True
	while $goes {
		if $g.tick % 40 == 0 {
			(next, at) = Drive.think($g, $at)
			$g = next
			$at = at
		}
		$g = Drive.step($g)
		if $g.tick % 1200 == 0 {
			Out.emit!($g.tick.to_u64())
			Out.emit!(Drive.peasants($g).len())
			Out.emit!(Town.hash($g.town))
		}
		era = $g.town.sides.first().map_ok(|s| s.stats.era()) ?? 0
		$goes = era < 2 and $g.tick < longest
	}
	side = $g.town.sides.first() ?? crash "no side"
	Out.emit!($g.tick.to_u64())
	Out.emit!(side.stats.era().to_u64())
	Out.emit!($at)
	for n in $g.town.stock.take_first(6) {
		Out.emit!(n.to_u64())
	}
}
