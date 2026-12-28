app [Model, main] {
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	fx: "../../packages/particles/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, text, text_of]
import rb.Game
import rb.Store
import input.Actions
import input.Bindings
import draw.Pen
import fx.Particles
import math.Math
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoGpu
import rocco.Show
import stage.Stage
import text.Book

# A fountain of sparks over three balls that drift: the balls are sprites of draw and
# mirrors of a particles population, the sparks collide with them, with the walls and
# with each other on the GPU.

field_w : F32
field_w = 800

field_h : F32
field_h = 600

Ball := { x : F32, y : F32, vx : F32, vy : F32 }.{
	pose : Ball -> Store.Pose
	pose = |b| { x: b.x, y: b.y, angle: 0 }

	alive : Ball -> Bool
	alive = |_b| Bool.True

	draw : Ball, Pen, Store.Pose -> Pen
	draw = |_b, pen, at| pen.disc({ image: Book.white, w: 2 * ball_radius, h: 2 * ball_radius, tint: 0xFF60_3020 }, at)

	move : Ball, Game.Ctx(Actions(Act)) -> Ball
	move = |b, c| {
		x = b.x + b.vx * c.dt
		y = b.y + b.vy * c.dt
		{ x, y, vx: if (x < 100 or x > field_w - 100) 0 - b.vx else b.vx, vy: if (y < 250 or y > field_h - 60) 0 - b.vy else b.vy }
	}
}

ball_radius : F32
ball_radius = 40

# Orange sparks of 6 pixels that fade, and bounce off what they hit.
spark_style : Particles.Style
spark_style = { ..Particles.style, shape: Disc, young: { size: 6, colour: 0xFF40_C0FF }, old: { size: 6, colour: 0x4040_C0FF }, bounce: 0.6 }

config : Particles.Config
config = {
	..Particles.config(8192, [spark_style]),
	space: Flat,
	gravity: { x: 0, y: 300, z: 0 },
	radius: 3,
	walls: Walls({ low: { x: 0, y: 0, z: 0 }, high: { x: field_w, y: field_h, z: 0 } }),
	contacts: Contacts({ stiffness: 0.2 }),
}

Fx : Particles(GpuDevice.Buffer, Encoder.Pipeline)

# The population and the objects that draw it, once the load task has made them.
Sparks : [Loading, On({ fx : Fx, art : Particles.Handles })]

# No key does anything.
Act := [Nothing].{
	index : Act -> U64
	index = |_| 0
}

keys : Bindings(Act)
keys = Bindings.new([("nothing", Nothing)], [{ name: "play", modal: False, bindings: [] }])

Ev : [NoEvent]

Cue := [NoCue].{
	index : Cue -> U64
	index = |_| 0
}

W : { balls : Store(Ball), sparks : Sparks, tick : U32 }

balls : Game.Lens(W, Store(Ball), b, c)
balls = |w, b, f| {
	(a, c) = f(w.balls, b)
	({ ..w, balls: a }, c)
}

sparks_of : Game.Lens(W, Sparks, b, c)
sparks_of = |w, b, f| {
	(a, c) = f(w.sparks, b)
	({ ..w, sparks: a }, c)
}

# The burst of one step: a fountain at the bottom that swings.
fountain : U32 -> Particles.Burst
fountain = |tick| {
	at: { x: 400 + 250 * Math.sin(0.01 * tick.to_f32()), y: 590, z: 0 },
	# Straight up.
	toward: { x: 0, y: -1, z: 0 },
	spread: 0.35,
	speed: { min: 300, max: 460 },
	life: { min: 2, max: 3.5 },
	style: 0,
	count: 48,
	seed: tick,
}

# One ball as a mirror of the sparks.
mirrored : Fx, Ball -> Fx
mirrored = |sim, b| sim.mirror_at({ x: b.x, y: b.y, z: 0, r: ball_radius, vx: b.vx, vy: b.vy, vz: 0 })

# The sparks of one step, with the balls where they are now.
spray : Sparks, { balls : Store(Ball), tick : U32, dt : F32 }, Encoder -> (Sparks, Encoder)
spray = |sparks, at, pen|
	match sparks {
		Loading => (Loading, pen)
		On({ fx: sim, art }) => {
			walls = at.balls.fold(sim.clear_mirrors(), |s, _, b| mirrored(s, b))
			(emitted, pen1) = walls.emit(pen, fountain(at.tick))
			(stepped, pen2) = emitted.step(pen1, at.dt)
			(On({ fx: stepped, art }), pen2)
		}
	}

# Runs after the balls have moved. It writes the GPU commands into the encoder of the frame.
spray_phase : Game.Phase(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
spray_phase = Game.run_with(
	"sparks",
	|g, x, c| {
		{ post, mail, kind, cache, events, go, view: seen, lost, step } = x
		at = { balls: g.read(|w| w.balls), tick: g.read(|w| w.tick), dt: c.dt }
		(g2, pen) = g.through(sparks_of, post, |s, p| spray(s, at, p))
		(g2.edit(|w| { ..w, tick: w.tick + 1 }), { post: pen, mail, kind, cache, events, go, view: seen, lost, step })
	},
)

game : Game.Spec(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 16,
	cues: { room: 16, window: 0 },
	stores: [Game.store("balls", balls)],
	phases: [Game.each("balls", balls, Ball.move), spray_phase],
	huds: [Game.hud("tick", |w| w.tick.to_u64())],
	merge: Actions.merge,
}

picture : Stage.Config
picture = { ..Stage.flat, clear: { r: 0.02, g: 0.02, b: 0.08, a: 1 } }

start : {} -> W
start = |_| {
	balls: Store.with_capacity(3)
		.spawn({ x: 200, y: 420, vx: 50, vy: 30 }).0
		.spawn({ x: 420, y: 330, vx: -40, vy: 25 }).0
		.spawn({ x: 600, y: 460, vx: 30, vy: -35 }).0,
	sparks: Loading,
	tick: 0,
}

# The sparks lie in front of the balls.
show : W, Show -> Show
show = |w, s|
	s.eye(Field({ width: field_w, height: field_h }))
		.sprites(1, w.balls)
		.stage(
			w.sparks,
			|stage, sparks, _|
				match sparks {
					Loading => stage
					On({ fx: sim, art }) => Particles.draw(stage, art, sim, Blend(0))
				},
		)

app_spec : Kit.Spec(W, Act, Ev, Cue)
app_spec = { canvas: "board", picture, keys, game, start, show }

Model : { kit : Kit(W, Act, Ev, Cue), note : Str }

kit : Lens(Model, Kit(W, Act, Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(app_spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.run!(sparks!)
	{ kit: Kit.start!(ctx, app_spec, kit), note: "" }
}

# The population, once `Kit` has made the picture that the sparks are drawn on.
sparks! : Io(Model) => Try({}, [Canceled])
sparks! = |io| {
	parts = io.when!(
		|m|
			match m.kit.status {
				Ready => Ok(Stage.installed(m.kit.stage))
				_ => Err(NotYet)
			},
	)?
	match population!(io, parts) {
		Ok(made) => io.write!(|m| { ..m, kit: { ..m.kit, game: { ..m.kit.game, user: { ..m.kit.game.user, sparks: made } } } })
		Err(why) => io.write!(|m| { ..m, note: why })
	}
	Ok({})
}

population! : Io(Model), Stage.Parts => Try(Sparks, Str)
population! = |io, parts| {
	screen = RoccoGpu.open!(io, "board") ? GpuDevice.message
	stage_config = Stage.fit(picture, screen.render.caps!() ? GpuDevice.message)
	sim = match Particles.new!(screen.device, Gpu.on(screen.device), config, |b| b.id) {
		Ok(made) => made
		Err(Failed(e)) => return Err(GpuDevice.message(e))
		Err(Refused(_)) => return Err("particles refused")
	}
	made = RoccoGpu.make!(screen, Particles.kit(stage_config, config, sim.ids())) ? GpuDevice.message
	Ok(On({ fx: sim, art: Particles.handles(parts, made) }))
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("tabindex", "0"), attr("style", "width: 800px; height: 600px; display: block")], []),
			el("p", [attr("id", "hud")], [Html.scope("kit.game.user.tick", text_of(|m| "tick ${m.kit.game.user.tick.to_str()}"))]),
			el("p", [attr("id", "note")], [Html.scope("note", text_of(|m| m.note))]),
		],
	)
