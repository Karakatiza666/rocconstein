app [Model, main] {
	assets: "../../../../packages/assets/main.roc",
	core: "../../../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../../../packages/draw/main.roc",
	input: "../../../../packages/input/main.roc",
	pf: platform "../../../../tests/copies/platform/main.roc",
	rb: "../../../../packages/core/main.roc",
	rocco: "../../../../.tmp/rocco/main.roc",
	sound: "../../../../packages/sound/main.roc",
	stage: "../../../../packages/stage/main.roc",
	text: "../../../../packages/text/main.roc",
}

import core.Encoder
import core.Frame
import input.Mapper
import pf.App
import rb.Game
import rocco.RoccoFrame
import Dots

# The step of examples/dots in the copy check: a turn with Space held makes no allocation, with 1,000
# and with 10,000 stars. tests/dots/run.sh puts this file beside the modules that `boink build` made,
# because it needs the module `Art`.
Model : { game : Game.State(Dots.W, Dots.In, Dots.Ev, Dots.Cue), mapper : Mapper(Dots.Act), keys : Keys, lent : RoccoFrame.Lent }

# A block of controls with Space held.
Keys := [Space].{
	more_word : Keys, U64 -> U32
	more_word = |_, i| if (i == 1) 0x0400_0000 else if (i == 22) 1 else 0
}

main : App(Model)
main = App.{ cases: 1, init, turn }

init : U64, U64 -> Model
init = |_, n| {
	w = Dots.start(Play, 1, English)
	{
		game: Game.start(Dots.spec.game, { ..w, stars: Dots.sky(w.stars, 0, n, 1) }),
		mapper: Mapper.new({}),
		keys: Space,
		lent: RoccoFrame.lend(Encoder.new({}), Frame.decode({ fixed: List.repeat(0, 800), events: [], readbacks: [], mail: [1, 0, 0, 0] }), RoccoFrame.no_cells({}), []),
	}
}

turn : Model, U64 -> Model
turn = |{ game, mapper, keys, lent }, _| {
	acts = mapper.eval(Dots.spec.keys, keys, 16666667)
	(stepped, back) = Game.one(Dots.spec.game, game, acts.first, lent)
	{ game: Game.sent(stepped), mapper: acts.mapper, keys, lent: back }
}
