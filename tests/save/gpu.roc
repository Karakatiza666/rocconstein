app [Model, main] {
	auto: "../../packages/phys-auto/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	gpu: "../../packages/phys-gpu/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	save: "../../packages/save/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import auto.Auto
import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Lens
import core.View
import cpu.Inline
import draw.Pen
import game.Bodies
import game.Body
import game.Loop
import game.Reload
import gpu.GpuBack
import html.Html exposing [attr, el, on_click, text, text_of]
import input.Actions
import input.Bindings
import phys.Phys
import phys.Sim
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoGpu
import rocco.Show
import save.Save
import stage.Stage
import text.Book

# A save and a load of a game whose physics run on the GPU, chosen by `phys-auto`. The save holds no
# state of the GPU: the balls get new bodies in the world that runs. gpu.mjs checks that the balls
# go on from their places in the save, and that no late answer of the old world moves them.

Back : Auto(GpuDevice.Buffer, Encoder.Pipeline)

Ball := { body : Body }.{
	encoder_for : _
	parser_for : _

	body : Ball -> Body
	body = |b| b.body

	with_body : Ball, Body -> Ball
	with_body = |_, b| { body: b }

	spec : Ball -> Phys.Spec
	spec = |b| solid(Dynamic, Sphere({ r: 0.3 }), b.body.at)

	pose : Ball -> Store.Pose
	pose = |b| { x: 400 + b.body.at.x * 30, y: 560 - b.body.at.y * 30, angle: 0 }

	alive : Ball -> Bool
	alive = |_| True

	draw : Ball, Pen, Store.Pose -> Pen
	draw = |_, pen, at| pen.disc({ image: Book.white, w: 18, h: 18, tint: 0xFFFF_B060 }, at)
}

Act := [Nothing].{
	index : Act -> U64
	index = |_| 0
}

Ev : [NoEvent]

Cue := [NoCue].{
	index : Cue -> U64
	index = |_| 0
}

# `saved_at`: the step of the save. `path`: the balls in each step from `from` on, until `later` steps
# after the save, before any load. `late` and `far`: a load puts a ball back on its path, some steps
# late, because the save has the answers of the GPU from some steps before. They are the most steps
# late, and the furthest that a ball then was from its path. `last`: the balls of the step before.
# `jump`: the longest way of a ball in one step.
W : { sim : Sim(Back), balls : Store(Ball), saved_at : U64, from : U64, path : List(List(Phys.Pose)), last : List(Phys.Pose), late : U64, far : F32, jump : F32, checked : U64 }

later : U64
later = 45

config : Phys.Config
config = { ..Phys.config(64), dims: D2, latency: Fixed(2), events_cap: 64, out: { poses: All, velocities: True } }

solid : Phys.Kind, Phys.Shape, Phys.Pose -> Phys.Spec
solid = |kind, shape, at| { kind, shape, material: 0, layer: 1, mask: 1, report: False, bullet: False, at }

sim_of : Game.Lens(W, Sim(Back), b, c)
sim_of = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

balls : Game.Lens(W, Store(Ball), b, c)
balls = |w, b, f| {
	(a, c) = f(w.balls, b)
	({ ..w, balls: a }, c)
}

# A floor. The balls get their bodies in the first step.
world : Back -> W
world = |back| {
	sim = Sim.start(config, back) ?? crash "the world does not take the config"
	(floored, _) = sim.add(solid(Static, Box({ hx: 12.0, hy: 1.0, hz: 1.0 }), { ..Phys.identity, y: -1.0 }))
	{ sim: floored, balls: rain(Store.with_capacity(16), 0), saved_at: 0, from: 0, path: [], last: [], late: 0, far: 0, jump: 0, checked: 0 }
}

rain : Store(Ball), U64 -> Store(Ball)
rain = |all, n| if (n == 12) all else rain(all.spawn(Ball.({ body: Body.new({ ..Phys.identity, x: n.to_f32() * 1.5 - 8.0, y: 14.0 + (n % 3).to_f32() }) })).0, n + 1)

places : W -> List(Phys.Pose)
places = |w| w.balls.fold([], |l, _, b| l.append(b.body.at))

furthest : List(Phys.Pose), List(Phys.Pose) -> F32
furthest = |a, b| List.map2(a, b, |p, q| (p.x - q.x).abs().max((p.y - q.y).abs())).fold(0, |m, d| m.max(d))

# The ways of the balls in this step, the path after the save, and the compare after a load.
watched : W, U64 -> W
watched = |w, tick| {
	now = places(w)
	seen = { ..w, last: now, jump: w.jump.max(furthest(w.last, now)) }
	if w.saved_at == 0 or tick < w.saved_at or tick > w.saved_at + later {
		seen
	} else if w.path.is_empty() {
		{ ..seen, from: tick, path: [now] }
	} else if w.from + w.path.len() == tick {
		{ ..seen, path: w.path.append(now) }
	} else if tick == w.saved_at + later {
		{ late, far } = nearest(w.path, now, tick - w.from)
		{ ..seen, late: w.late.max(late), far: w.far.max(far), checked: w.checked + 1 }
	} else {
		seen
	}
}

# How many steps before `at` the path is nearest to `now`, and how near.
nearest : List(List(Phys.Pose)), List(Phys.Pose), U64 -> { late : U64, far : F32 }
nearest = |path, now, at|
	path.fold_with_index(
		{ late: 0, far: 1000 },
		|best, then, i| {
			far = furthest(then, now)
			if (i <= at and far < best.far) { late: at - i, far } else best
		},
	)

game : Game.Spec(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 2,
	events: 4,
	cues: { room: 4, window: 0 },
	stores: [Game.store("balls", balls)],
	phases: [Bodies.follow("follow", balls, sim_of), Game.run("watch", |g, c| g.edit(|w| watched(w, c.tick))), Bodies.drive("drive", balls, sim_of), Loop.effects_from("world", sim_of, RoccoFrame.readbacks, |g, _, _| g)],
	huds: [Game.hud("checked", |w| w.checked)],
	merge: Actions.merge,
}

cpu : Back
cpu = {
	none : Try(GpuBack(GpuDevice.Buffer, Encoder.Pipeline), [Unavailable])
	none = Err(Unavailable)
	Auto.choose({ config, bodies: [] }, Web, none, Err(Unavailable), Inline.new([])) ?? crash "the CPU takes the world"
}

# Only a world on the GPU counts here, so another choice is an error.
open! : Io({}) => Try(W, Str)
open! = |io| {
	screen = RoccoGpu.open!(io, "board") ? GpuDevice.message
	back = match GpuBack.new!(Gpu.on(screen.device), config, { ..GpuBack.options, grid: { w: 64, h: 32 }, origin: { x: -32.0, y: -8.0 } }, |buf| buf.id) {
		Ok(made) => made
		Err(Refused(why)) => return Err(Str.join_with(why, "; "))
		Err(Failed(e)) => return Err(GpuDevice.message(e))
	}
	chosen = Auto.choose({ config, bodies: [] }, Web, Ok(back), Err(Unavailable), Inline.new([])) ? |Refused(why)| Str.join_with(why, "; ")
	if (chosen.bodies().is_ok()) Ok(world(chosen)) else Err("the world does not run on the GPU")
}

keys : Bindings(Act)
keys = Bindings.new([("nothing", Nothing)], [{ name: "play", modal: False, bindings: [] }])

show : W, Show -> Show
show = |w, s| s.eye(Field({ width: 800, height: 600 })).sprites(0, w.balls)

app_spec : Kit.Spec(W, Act, Ev, Cue)
app_spec = { canvas: "board", picture: Stage.flat, keys, game, start: |_| world(cpu), open!, show }

Model : { kit : Kit(W, Act, Ev, Cue), file : List(U8), loads : U64, note : Str }

kit : Lens(Model, Kit(W, Act, Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(app_spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, app_spec, kit), file: [], loads: 0, note: "" }

sections : {} -> List(Save.Section(W))
sections = |_| [Save.store("balls", 16, balls)]

saved : Model -> Model
saved = |m| {
	state = m.kit.game
	{ ..m, file: Save.write_game(sections({}), state), kit: { ..m.kit, game: { ..state, user: { ..state.user, saved_at: Game.tick(state) } } }, note: "saved" }
}

# The new world runs on the backend of the old one. What the watch knows goes on.
loaded : Model -> Model
loaded = |m| {
	read = |state| {
		{ saved_at, from, path, late, far, checked, .. } = state.user
		Reload.game(state, {
			fresh: |_| { ..world(state.user.sim.backend_of()), saved_at, from, path, late, far, checked },
			read: |base| Save.read_game(sections({}), base, m.file),
			rejoin: [],
		})
	}
	match Kit.reload(m.kit, app_spec, read) {
		Ok(k) => { ..m, kit: k, loads: m.loads + 1, note: "loaded" }
		Err(NotASave) => { ..m, note: "not a save" }
		Err(Damaged(why)) => { ..m, note: "damaged: ${why}" }
	}
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("style", "width: 800px; height: 600px; display: block")], []),
			el("button", [attr("id", "save"), on_click(saved)], [text("save")]),
			el("button", [attr("id", "load"), on_click(loaded)], [text("load")]),
			el("p", [attr("id", "note")], [text_of(|m| m.note)]),
			el("p", [attr("id", "line")], [text_of(line)]),
		],
	)

line : Model -> Str
line = |m|
	match m.kit.status {
		Failed(why) => "failed: ${why}"
		Loading(_) => "loading"
		Ready => {
			w = Kit.world(m.kit)
			low = places(w).fold(1000.F32, |least, p| least.min(p.y))
			"step ${Game.tick(m.kit.game).to_str()} loads ${m.loads.to_str()} balls ${w.balls.len().to_str()} checked ${w.checked.to_str()} late ${w.late.to_str()} far ${w.far.to_str()} jump ${w.jump.to_str()} low ${low.to_str()} fault ${m.kit.fault}"
		}
	}
