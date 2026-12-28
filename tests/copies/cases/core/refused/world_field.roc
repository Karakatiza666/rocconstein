# refused: This is not a record
app [main] {
	core: "../../../../../packages/core/main.roc",
	pf: platform "../../../platform/main.roc",
	roc: "nightly-2026-12-16-0107675",
}

import pf.App
import core.Game

# `World` is opaque: outside of `Game`, no code can take a store out of it by a field.
Cue := [Silence].{
	index : Cue -> U64
	index = |_| 0
}

score : Game.World({ score : U64 }, [Never], Cue) -> U64
score = |g| g.user.score

main : App(U64)
main = App.{ cases: 0, init: |_, n| n, turn: |n, _| n }
