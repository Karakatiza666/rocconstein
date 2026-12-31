import flock.Herd
import net.FakeRelay
import Match

## How long an order of a player waits on lines of different length.
Waits := [].{

	## The longest and the mean time of 40 orders in ms, from the click to the step on the machine of the
	## player. `steps`: the steps of the match in 20 s before them. The frames of the two machines are not
	## at the same time.
	of : FakeRelay.Conf -> { most : U64, mean : U64, steps : U64 }
	of = |conf| {
		calm = |m, i| m.with(i, |a| { ..a, is_busy: False })
		begun = calm(calm(Match.few(2, conf), 0), 1).begin().run(30000)
		ran = begun.run(20000)
		all = List.repeat({}, 40).fold_with_index(
			{ m: ran, most: 0.U64, sum: 0.U64 },
			|s, _, i| {
				before = s.m.world(0).orders
				var $m = s.m.run(37 + i * 7 % 50).edit(0, |l| l.give(Go({ first: 0, count: 1, x: 5, y: 5 })) ?? l)
				var $ms = 0.U64
				while $m.world(0).orders == before and $ms < 3000 {
					$m = $m.run(1)
					$ms = $ms + 1
				}
				{ m: $m.run(100), most: s.most.max($ms), sum: s.sum + $ms }
			},
		)
		{ most: all.most, mean: all.sum // 40, steps: ran.tick(0) - begun.tick(0) }
	}
}

# In a home network an order runs within 150 ms, and the match does not wait for a turn.
expect {
	r = Waits.of({ delay_ms: 1, jitter_ms: 2, lose: 0, loss_ms: 0, mixed: False, seed: 3 })
	r.most <= 150 and r.mean <= 100 and r.steps >= 399
}

# A message needs 200 to 320 ms from player to player. An order runs within 150 ms more.
expect {
	r = Waits.of({ delay_ms: 100, jitter_ms: 60, lose: 0, loss_ms: 0, mixed: False, seed: 3 })
	r.most <= 470 and r.mean <= 420 and r.steps >= 396
}
