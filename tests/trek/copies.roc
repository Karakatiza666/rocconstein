app [Model, main] {
	anim: "../../../../packages/anim/main.roc",
	assets: "../../../../packages/assets/main.roc",
	core: "../../../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../../../packages/phys-cpu/main.roc",
	draw: "../../../../packages/draw/main.roc",
	game: "../../../../packages/game/main.roc",
	input: "../../../../packages/input/main.roc",
	math: "../../../../packages/math/main.roc",
	pf: platform "../../../../.tmp/roc-boink/tests/copies/platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	rb: "../../../../packages/core/main.roc",
	rocco: "../../../../.tmp/rocco/main.roc",
	stage: "../../../../packages/stage/main.roc",
	stream: "../../../../packages/stream/main.roc",
	terrain: "../../../../packages/terrain/main.roc",
	text: "../../../../packages/text/main.roc",
}

import Hills
import Signals
import Trek
import World
import core.Encoder
import core.Frame
import core.Lens
import rocco.Kit
import Fake
import game.Loop
import pf.App
import input.Actions
import phys.Phys
import rb.Game
import rocco.RoccoFrame
import stream.Cells
import stream.Grid
import stream.Lane
import terrain.Terrain

# examples/trek in the copy check, while the walker runs over land that is there, among crates. The
# count of entities of the check has no use here. tests/trek/run.sh puts this file and Fake.roc
# beside the modules that `boink build` made, because the game needs `Knight` and `Props`.
#
# | Case | Name | A turn |
# | --- | --- | --- |
# | 0 | step | a step of the game |
# | 1 | kit | a turn of `Kit.loop` with a step and the picture: the land, the crates, the texts |
Model : { game : State, cells : Cells, kit : Kit(World.W, Signals.Act, Signals.Ev, Signals.Cue), turns : U64 }

main : App(Model)
main = App.{ cases: 2, init, turn }

# The world of the walk is in one of the two places only, because a shared world is copied.
init : U64, U64 -> Model
init = |case, _| {
	run = walk(begin, { late: 0, spread: 0, out: (0, 0) }, 300)
	k = Fake.ready(Trek.spec, World.start({}))
	gpu = { pipelines: [101, 102], buffers: [201, 202, 203], textures: [], samplers: [], groups: [301, 302] }
	kit = { ..k, extra: k.extra.edit(|e| { ..e, grounds: [Terrain.new(Hills.terrain).install(gpu, Fake.parts)] }) }
	if case == 0 {
		{ game: run.game, cells: run.cells, kit, turns: 0 }
	} else {
		{ game: Game.start(Trek.game, World.start({})), cells: RoccoFrame.no_cells({}), kit: { ..kit, game: run.game, parts: kit.parts.edit(|p| { ..p, cells: run.cells }) }, turns: 0 }
	}
}

loop : Frame.Loop(Model)
loop = Kit.loop(Trek.spec, "kit", Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) }))

turn : Model, U64, List(U8) -> Model
turn = |m, case, fixed| if (case == 0) step_turn(m) else kit_turn(m, fixed)

step_turn : Model -> Model
step_turn = |{ game, cells, kit, turns }| {
	(next, lent) = Game.one(Trek.game, game, forward, Loop.lend(Encoder.new({}), Frame.Arrivals.empty({}), Vsync, { cells, readbacks: Frame.Arrivals.empty({}) }, []))
	# A step that waits would count nothing.
	if Game.held(next) {
		crash "trek: a turn ran no step"
	}
	{ game: Game.sent(next), cells: lent.cache.cells, kit, turns }
}

# The host gives the controls and the time in `fixed`.
kit_turn : Model, List(U8) -> Model
kit_turn = |m, fixed| {
	next = Frame.run(loop, m, { fixed, events: [], readbacks: [], mail: [1, 0, 0, 0] }).model
	if next.turns > 1 and Game.steps(next.kit.game) == 0 {
		crash "trek: turn ${next.turns.to_str()} ran no step (held: ${if (Game.held(next.kit.game)) "yes" else "no"})"
	}
	if next.turns > 1 and next.kit.parts.get().stage.stats().items == 0 {
		crash "trek: turn ${next.turns.to_str()} drew nothing"
	}
	{ ..next, turns: next.turns + 1 }
}

State : Game.State(World.W, Actions(Signals.Act), Signals.Ev, Signals.Cue)

# How the cells come: each after `late` frames and up to `spread` more, and none in the frames from
# `out.0` to `out.1`, in which each load fails.
Net : { late : U64, spread : U64, out : (U64, U64) }

Load : { want : Cells.Want, due : U64 }

# `held`: the frames without a step after the first step. `trouble`: the most seconds that
# `Cells.trouble` gave.
Run : { game : State, cells : Cells, loads : List(Load), frame : U64, held : U64, trouble : F32, sunk : F32 }

begin : Run
begin = {
	game: Game.start(Trek.game, World.start({})),
	cells: match Cells.new({ dims: Flat, edge: Hills.edge, radii: [192], keep: 1, capacity: 256, in_flight: 8, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes: [], only: All }) {
		Ok(cells) => cells.restart(World.start({}).seed)
		Err(Refused(_)) => crash "the cells of the checks"
	},
	loads: [],
	frame: 0,
	held: 0,
	trouble: 0,
	sunk: 0,
}

ask : Run, Net -> Run
ask = |run, net|
	match run.cells.next() {
		(cells, Want(want)) => {
			due = run.frame + net.late + want.stamp * 7919 % (net.spread + 1)
			ask({ ..run, cells, loads: run.loads.append({ want, due }) }, net)
		}
		(cells, Nothing) => { ..run, cells }
	}

made : Cells.Want, U64 -> List(U8)
made = |want, seed| Lane.new(Terrain.scratch, Terrain.tile({ edge: Hills.edge, height: Hills.height, material: Hills.material })).step(Lane.write_job([], { cell: want.cell, seed })).1

forward : Actions(Signals.Act)
forward = Actions.of_masks({ down: 0, pressed: 0, released: 0 }).set_value(0, { x: 0, y: 1, mx: 0, my: 0 })

# One frame with a step, if the ground for it is there.
frame : Run, Net -> Run
frame = |run, net| {
	w = run.game.user
	asked = ask({ ..run, cells: run.cells.look({ x: w.player.x, y: 0, z: w.player.z }, w.zone, run.frame * 16_666_667) }, net)
	out = run.frame >= net.out.0 and run.frame < net.out.1
	due = asked.loads.keep_if(|l| l.due <= run.frame)
	cells = due.fold(asked.cells, |c, l| if (out) c.failed(l.want.stamp, Retry) else c.deliver(l.want.stamp, made(l.want, w.seed)))
	(game, lent) = Game.one(Trek.game, asked.game, forward, Loop.lend(Encoder.new({}), Frame.Arrivals.empty({}), Vsync, { cells, readbacks: Frame.Arrivals.empty({}) }, []))
	{
		game,
		cells: lent.cache.cells,
		loads: asked.loads.keep_if(|l| l.due > run.frame),
		frame: run.frame + 1,
		held: if (Game.held(game) and Game.tick(game) > 0) run.held + 1 else run.held,
		trouble: run.trouble.max(lent.cache.cells.trouble().seconds),
		sunk: run.sunk.max(gap(game)),
	}
}

# How far the feet are from the land, in metres.
gap : State -> F32
gap = |game| {
	seed = game.user.seed
	game.user.walkers.fold(0, |_, _, p| (p.pose3().y - Hills.ground(seed, p.body.at.x, p.body.at.z)).abs())
}

walk : Run, Net, U64 -> Run
walk = |run, net, last| if (Game.tick(run.game) >= last or run.frame > 10_000) run else walk(frame(run, net), net, last)
