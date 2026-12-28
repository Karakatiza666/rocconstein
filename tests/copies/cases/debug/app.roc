app [Model, main] {
	core: "../../../../packages/core/main.roc",
	debug: "../../../../packages/debug/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-16-0107675",
}

import pf.App
import core.Game
import core.Store
import debug.Debug
import debug.Setting

# The cases of `debug`, in the order of bounds.txt. A turn is the turn of the panel, its lines
# and one step of the game.
#
# | Case | Name | The panel |
# | --- | --- | --- |
# | 0 | closed | closed, as in a game that ships with it |
# | 1 | profiling | measures, one entry of a step in each turn |

Dot := { x : F32 }.{
	pose : Dot -> Store.Pose
	pose = |d| { x: d.x, y: 0, angle: 0 }

	alive : Dot -> Bool
	alive = |_| True
}

Cue := [Silence].{
	index : Cue -> U64
	index = |_| 0
}

W : { dots : Store(Dot), wind : F32 }

dots : Game.Lens(W, Store(Dot), b, c)
dots = |w, b, f| {
	(a, c) = f(w.dots, b)
	({ ..w, dots: a }, c)
}

wind : Game.Lens(W, F32, b, c)
wind = |w, b, f| {
	(a, c) = f(w.wind, b)
	({ ..w, wind: a }, c)
}

spec : Game.Spec(W, {}, {}, Cue, {})
spec = {
	step_ns: 16666667,
	max_steps: 1,
	events: 0,
	cues: { room: 0, window: 0 },
	stores: [Game.store("dots", dots)],
	phases: [
		Game.each("move", dots, |d, c| { ..d, x: d.x + c.dt }),
		Game.run("rules", |g, _| g.edit(|w| { ..w, wind: w.wind + 1 })),
	],
	huds: [],
	merge: |a, _| a,
}

tools : Debug.Spec(W)
tools = {
	probes: [Debug.entities("dots", |w| w.dots), Debug.number("wind", |w| w.wind)],
	knobs: [Debug.knob(Setting.new("wind", 0, 10), wind)],
	groups: ["paths"],
}

Model : { game : Game.State(W, {}, {}, Cue), now : U64, debug : Debug.State, shown : U64 }

main : App(Model)
main = App.{ cases: 2, init, turn }

init : U64, U64 -> Model
init = |case, n| {
	var $s = Store.with_capacity(n)
	var $i = 0.U64
	while $i < n {
		$s = $s.spawn(Dot.({ x: $i.to_f32() })).0
		$i = $i + 1
	}
	closed = Debug.new(spec)
	{ game: Game.start(spec, { dots: $s, wind: 0 }), now: 1000000000, debug: if (case == 1) Debug.profile(closed, 1000000, Run) else closed, shown: 0 }
}

turn : Model, U64 -> Model
turn = |{ game, now, debug, shown }, _| {
	(debug2, game2) = Debug.turn(debug, game, { gap_ns: 16666667, stats: Stats({ allocs: 1, bytes: 48, largest: 48, cpu_ns: 1000 }) })
	text = Debug.lines(debug2, tools, spec, game2)
	drawn = if (Debug.shows(debug2, 0)) 1 else 0
	next = now + 16666667
	(game3, _) = Game.step(spec, game2, { now_ns: next, first: {}, later: {} }, {})
	{ game: game3, now: next, debug: debug2, shown: shown + text.len() + drawn }
}
