# A war of two computers with no picture. `tests/banners/war.sh` builds it beside the modules of
# examples/banners. The number of the match, `n`, chooses it: `n % 4` the levels (hard against
# hard, hard against easy, easy against hard, normal against normal), and `n / 4` the seed. The
# nations change their places with every other seed. It prints a hash each 30 s of game time,
# and at the end the winner, the step, and for each side its soldiers and peasants.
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
	troops: "../../packages/troops/main.roc",
}

import pf.Out
import rb.Game
import Battle
import Cue
import Town
import War
import World

spec : Game.Spec(War.W({}), {}, Battle.Ev, Cue, {})
spec = {
	step_ns: Battle.step_ns,
	max_steps: 4,
	events: 4,
	cues: { room: 64, window: 0 },
	stores: War.stores,
	phases: War.phases,
	huds: [],
	merge: |_, b| b,
}

# 40 minutes of game time. A match that takes longer has no winner.
longest : U64
longest = 48000

levels : U32 -> List([Person, Easy, Normal, Hard])
levels = |kind|
	match kind {
		0 => [Hard, Hard]
		1 => [Hard, Easy]
		2 => [Easy, Hard]
		_ => [Normal, Normal]
	}

main! : U32 => {}
main! = |n| {
	seed = n / 4
	var $game = Game.start(spec, War.start({ seed: seed + 1, levels: levels(n % 4), swap: seed % 2 == 1 }, {}))
	var $goes = True
	while $goes {
		(next, _) = Game.one(spec, $game, {}, {})
		$game = next
		if Game.tick($game) % 600 == 0 {
			Out.emit!(War.hash($game.user))
		}
		$goes = War.winner($game.user) == Goes and Game.tick($game) < longest
	}
	w = $game.user
	Out.emit!(
		match War.winner(w) {
			Won(side) => side.to_u64()
			Goes => 98
			Nobody => 99
		},
	)
	Out.emit!(Game.tick($game))
	for side in [0, 1] {
		Out.emit!(World.alive(w.battle, side).to_u64())
		Out.emit!(w.rest.war.town.peasants.fold(0.U64, |c, _, p| if (p.side == side) c + 1 else c))
	}
}
