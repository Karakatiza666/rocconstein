# A battle of two computers with no picture. `tests/banners/match.sh` builds it beside the modules of
# examples/banners. The seed 0 is the match of golden.txt, with a hash after each 10 s, and at the end
# the winner, the step and the men who live. Another seed is another match.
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
import Tables
import World

spec : Game.Spec(Battle.W({}), {}, Battle.Ev, Cue, {})
spec = {
	step_ns: Battle.step_ns,
	max_steps: 4,
	events: 4,
	cues: { room: 64, window: 0 },
	stores: Battle.stores,
	phases: Battle.phases,
	huds: [],
	merge: |_, b| b,
}

# 30 minutes. A match that takes longer has no winner.
longest : U64
longest = 36000

main! : U32 => {}
main! = |seed| {
	setup = { ..World.battle, seed: seed + 1, players: [Computer, Computer] }
	var $game = Game.start(spec, { battle: World.start(setup, Tables.sides, Tables.shapes), rest: {} })
	var $goes = True
	while $goes {
		(next, _) = Game.one(spec, $game, {}, {})
		$game = next
		if Game.tick($game) % 200 == 0 {
			Out.emit!(World.hash($game.user.battle))
		}
		$goes = World.winner($game.user.battle) == Goes and Game.tick($game) < longest
	}
	w = $game.user.battle
	Out.emit!(
		match World.winner(w) {
			Won(side) => side.to_u64()
			Goes => 98
			Nobody => 99
		},
	)
	Out.emit!(Game.tick($game))
	Out.emit!(World.alive(w, 0).to_u64())
	Out.emit!(World.alive(w, 1).to_u64())
}
