app [Model, main] {
	anim: "../../packages/anim/main.roc",
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
	stream: "../../packages/stream/main.roc",
	terrain: "../../packages/terrain/main.roc",
	text: "../../packages/text/main.roc",
}

import Hills
import Signals
import Trek
import World
import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.View
import game.Loop
import html.Html exposing [text]
import input.Actions
import phys.Phys
import rb.Game
import rocco.Kit
import rocco.RoccoFrame
import stream.Cells
import stream.Grid
import stream.Lane
import terrain.Terrain

# The game of Trek.roc without a picture, with cells that come at once, late, or not at all for a
# time. `tests/trek/run.sh` runs it with `boink test`.
main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, _| {}

view : View(Model)
view = text("the checks of trek")

# The model of the app, which has no use here.
Model : {}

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
	cells: match Cells.new({ dims: Flat, edge: Hills.edge, radii: [96], keep: 1, capacity: 128, in_flight: 8, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes: [], only: All }) {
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

# Walk to step `last`, or give up after 10,000 frames.
walk : Run, Net, U64 -> Run
walk = |run, net, last| if (Game.tick(run.game) >= last or run.frame > 10_000) run else walk(frame(run, net), net, last)

hash : State -> U64
hash = |game| game.user.sim.fold_bodies(0xCBF2_9CE4_8422_2325.U64, |h, _, p| mixed(mixed(mixed(mixed(mixed(mixed(mixed(h, p.x), p.y), p.z), p.qx), p.qy), p.qz), p.qw))

# FNV-1a over the bits.
mixed : U64, F32 -> U64
mixed = |h, v| h.bitwise_xor(v.to_bits().to_u64()).times_wrap(0x100_0000_01B3)

steps : U64
steps = 1200

at_once : Run
at_once = walk(begin, { late: 0, spread: 0, out: (0, 0) }, steps)

# The walk brings land and crates and drops them again, and the feet stay on the ground.
expect {
	w = at_once.game.user
	Game.tick(at_once.game) == steps and w.metres > 110 and at_once.held == 0 and at_once.sunk < 1.2 and gap(at_once.game) < 0.15
		and w.ground.count() < 40 and w.crates.len() > 0 and w.crates.fold(True, |ok, _, c| ok and w.zone.live(Grid.from_key(c.home)))
}

# Cells that come late and out of order make the game wait, and the world is the same.
expect {
	late = walk(begin, { late: 350, spread: 60, out: (0, 0) }, steps)
	late.held > 0 and hash(late.game) == hash(at_once.game) and late.game.user.metres == at_once.game.user.metres
}

# No load works for 15 s: the game stands still, says for how long, and goes on to the same world.
expect {
	cut = walk(begin, { late: 0, spread: 0, out: (200, 1100) }, steps)
	cut.held > 300 and cut.trouble > 5 and hash(cut.game) == hash(at_once.game)
}

# With no GPU the load gives the cells and no GPU objects. The game then draws nothing and does
# not stop.
expect {
	k = Kit.new(Trek.spec)
	turned = Kit.turn(Trek.spec, { ..k, status: Ready, parts: k.parts.edit(|p| { ..p, cells: begin.cells }) }, Frame.decode({ fixed: List.repeat(0, 800), events: [], readbacks: [], mail: [1, 0, 0, 0] }))
	turned.fault == "" and turned.parts.get().stage.stats().items == 0
}
