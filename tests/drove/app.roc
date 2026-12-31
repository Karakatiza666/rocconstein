# 10,000 animals in 8 flocks over the land of examples/drove, with one interruption in each run, and what
# tests/drove/run.mjs needs to judge it. The argument is 100 * the number of the interruption + the seed, and 10,000
# more for the places of all animals each 10 s.
app [main!] {
	core: "../../packages/core/main.roc",
	flocks: "../../examples/drove/flocks/main.roc",
	navgrid: "../../packages/navgrid/main.roc",
	pf: platform "../determinism/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.Out
import flocks.Drove
import flocks.Script
import Watch

# The first byte of a word says what it is.
word! : U64, U64 => {}
word! = |tag, value| Out.emit!(tag * 0x100_0000_0000_0000 + value)

main! : U32 => {}
main! = |arg| {
	seed = arg % 100
	kind = Script.kinds.get((arg // 100 % 100).to_u64()) ?? Cross
	shows = arg >= 10000
	homes = Script.homes(seed)
	var $w = Drove.start({ each: 1250, homes, seed })
	var $watch = Watch.new($w)
	if shows {
		for c in $w.grid.cell_costs() {
			word!(6, c.to_u64())
		}
	}
	steps = Script.steps(kind)
	var $all_home = 0.U64
	while $w.tick < steps {
		tick = $w.tick
		word!(1, 0)
		for deed in Script.deeds(kind, homes, seed, tick) {
			$w = Drove.act($w, deed)
		}
		$w = Drove.step($w)
		word!(2, 0)
		$watch = $watch.look($w)
		if tick % 200 == 0 {
			word!(3, tick * 0x1_0000_0000 + Watch.strays($w) * 0x1_0000 + Watch.home($w))
			if $all_home == 0 and tick > 100 and Watch.home($w) >= 9900 {
				$all_home = tick
			}
			if shows {
				for f in $w.flocks {
					word!(8, (f.goal.x * 100).floor_to_u64_try().ok_or(0) * 0x10000 + (f.goal.z * 100).floor_to_u64_try().ok_or(0))
				}
				for b in $w.beasts.saved().items {
					word!(5, (b.flock.to_u64() + (if (b.rests) 8 else 0)) * 0x1_0000_0000 + (b.x * 100).floor_to_u64_try().ok_or(0) * 0x10000 + (b.z * 100).floor_to_u64_try().ok_or(0))
				}
			}
		}
		if tick % 1000 == 999 {
			Out.emit!(0x400_0000_0000_0000 + Watch.hash($w) % 0x100_0000_0000_0000)
		}
	}
	s = $watch.result()
	for v in [s.walked, s.turns, s.seen, s.close, s.inside, s.stuck, s.stuck_long, s.walls, s.walls_long, s.longest, $all_home, Watch.home($w), Watch.strays($w), s.scared, s.idle] {
		word!(7, v)
	}
}
