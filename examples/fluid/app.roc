app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	fluid: "../../packages/fluid/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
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
import html.Html exposing [attr, el, text_of]
import rb.Store
import assets.Library
import assets.Look
import draw.Models
import draw.Streams
import fluid.Sph
import math.Camera
import rocco.RoccoFrame
import rocco.RoccoGpu
import stage.Stage

# A dam break in a tank: a block of water particles of `fluid` (`Sph`) falls and flows on the
# GPU, and a red ball, a gameplay object on the CPU, sweeps through it as a sphere collider. The
# particles draw as balls from the simulation's buffer with `Streams.stream` of `draw`. Nothing
# is read back. The tank and the ball are models. The particles cast no shadow, because a
# shadow pass of all of them doubles the GPU time of a frame.

# The size of the tank, the ball and the view, as a factor of a tank of 1.2 by 1.0 by 0.6. The
# particles keep their size, so a larger tank holds more of them.
scale : F32
scale = 1.62

# The tank is the fluid's box: from (0, 0, 0) to (width, height, depth), y up.
width : F32
width = 1.2 * scale

height : F32
height = 1.0 * scale

depth : F32
depth = 0.6 * scale

step_dt : F32
step_dt = 0.016666668

# The block of the dam: 13 by 19 by 18 particles at the left wall.
dam : Sph.Block
dam = { x: 0.03, y: 0.03, z: 0.05, nx: 13, ny: 19, nz: 18, vx: 0, vy: 0, vz: 0, jitter: 0.02, seed: 1 }

count : U32
count = 4446

water_config : Sph.Config
water_config = { ..Sph.config(count), bounds: { width, height, depth }, colliders: 1 }

ball_radius : F32
ball_radius = 0.13 * scale

particle_look : Look
particle_look = Look.ball(0.026, 0xFFFF_9020)

# A static part of the tank, or the ball.
Prop := { x : F32, y : F32, z : F32, vx : F32, look : Look }.{
	pose3 : Prop -> Store.Pose3
	pose3 = |p| { x: p.x, y: p.y, z: p.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	alive : Prop -> Bool
	alive = |_p| True

	look : Prop -> Look
	look = |p| p.look

	move : Prop -> Prop
	move = |p| {
		x = p.x + p.vx * step_dt
		vx = if (x < 0.2 * scale or x > width - 0.2 * scale) 0 - p.vx else p.vx
		{ ..p, x, vx }
	}
}

part : F32, F32, F32, F32, F32, F32, U32 -> Prop
part = |x, y, z, sx, sy, sz, colour| { x, y, z, vx: 0, look: Look.box(sx, sy, sz, colour) }

# The floor, four posts at the corners and the two rails at the back top.
tank : {} -> Store(Prop)
tank = |{}| {
	hw = width / 2
	hd = depth / 2
	rim = 0xFF70_7070
	post = 0.35 * scale
	thin = 0.008 * scale
	Store.with_capacity3(8)
		.spawn3(part(hw, -0.02 * scale, hd, hw, 0.02 * scale, hd, 0xFF50_6070)).0
		.spawn3(part(0, post, 0, thin, post, thin, rim)).0
		.spawn3(part(width, post, 0, thin, post, thin, rim)).0
		.spawn3(part(0, post, depth, thin, post, thin, rim)).0
		.spawn3(part(width, post, depth, thin, post, thin, rim)).0
		.spawn3(part(hw, 0.7 * scale, 0, hw, thin, thin, rim)).0
}

balls : {} -> Store(Prop)
balls = |{}|
	Store.with_capacity3(1).spawn3({ x: 0.9 * scale, y: 0.12 * scale, z: 0.3 * scale, vx: -0.4 * scale, look: Look.ball(ball_radius, 0xFF30_30E0) }).0

camera : Camera.Camera
camera = Camera.look_at({ x: 0.6 * scale, y: 0.95 * scale, z: 2.1 * scale }, { x: 0.6 * scale, y: 0.25 * scale, z: 0.3 * scale })

Fluid : Sph(GpuDevice.Buffer, Encoder.Pipeline)

Water : [Loading, On(Pool)]

# `a` and `b` are the groups that draw the two particle buffers.
Pool : { fx : Fluid, handles : Models.Handles, streams : Streams.Handles, a : U64, b : U64, poured : Bool }

Play : { stage : Stage, models : Models, library : Library, water : Water, list : Encoder, tank : Store(Prop), balls : Store(Prop), tick : U32 }

Model : { play : Play, note : Str }

# The picture: one pass into the canvas after a shadow pass.
picture : Stage.Config
picture = { ..Stage.light_solid, samples: 1, shadows: Cascades({ count: 1, size: 1024, far: 8 }), clear: { r: 0.08, g: 0.1, b: 0.14, a: 1 } }

# Colours of lights are linear.
sun : Stage.Light
sun = Sun({ toward: { x: 0.3, y: 1, z: 0.5 }, colour: { x: 1.6, y: 1.6, z: 1.6 }, casts: True })

sky : Stage.Light
sky = Ambient({ up: { x: 0.36, y: 0.39, z: 0.45 }, down: { x: 0.15, y: 0.13, z: 0.12 } })

# The models of the packs: here the built-in ones only.
library_config : Library.Config
library_config = { ..Library.defaults, sheets: 0 }

main = App.{ init!, view, game: game_loop }

game_loop : Frame.Loop(Model)
game_loop = Frame.loop(
	{ surface: "board", at: "play", labels: ["tick"], ui_every_ns: RoccoFrame.ui_every_ns },
	Lens.new(|m| m.play, |m, f| { ..m, play: f(m.play) }),
	frame_step,
	out,
)

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.run!(|io| RoccoGpu.run!(io, load!, |m, note| { ..m, note }))
	{
		play: {
			stage: Stage.new(picture),
			models: Models.new(16),
			library: Library.new(library_config).builtin(Models.built_in({})),
			water: Loading,
			list: Encoder.new({}),
			tank: tank({}),
			balls: balls({}),
			tick: 0,
		},
		note: "",
	}
}

# The ball as a sphere collider of the fluid.
collide : Fluid, Prop -> Fluid
collide = |sim, b| sim.sphere({ x: b.x, y: b.y, z: b.z, r: ball_radius, vx: b.vx, vy: 0, vz: 0 })

# One frame: move the ball, step the fluid, then draw the tank, the ball and the particles.
frame_step : Play, Frame.Input -> Play
frame_step = |play, input| {
	{ stage, models, library, water, list, tank: walls, balls: moving, tick } = play
	moved = moving.each(0, |b, _| Prop.move(b))
	begun = stage.turn().begin(Deep(camera), RoccoFrame.size(input)).light(sun).light(sky)
	empty = list.reset()
	match water {
		Loading => { stage: begun.finish(), models, library, water: Loading, list: empty, tank: walls, balls: moved, tick: tick + 1 }
		On({ fx: sim, handles, streams, a, b, poured }) => {
			collided = moved.fold(sim.clear_colliders(), |s, _, ball| collide(s, ball))
			(filled, p1) = if (poured) (collided, empty) else collided.emit(empty, dam)
			(stepped, p2) = filled.step(p1, step_dt)
			(drawn, solids) = models.begin(library, begun.eye_of()).batch(walls, 1).batch(moved, 1).draw(begun, handles)
			done = draw_water(solids, streams, handles, library, if (stepped.side() == A) a else b, stepped.filled()).records(p2.bytes()).finish()
			{ stage: done, models: drawn, library, water: On({ fx: stepped, handles, streams, a, b, poured: True }), list: p2, tank: walls, balls: moved, tick: tick + 1 }
		}
	}
}

draw_water : Stage, Streams.Handles, Models.Handles, Library, U64, U32 -> Stage
draw_water = |stage, streams, handles, library, group, filled|
	Streams.stream(
		stage,
		streams,
		handles,
		library,
		{ group, offset: 0, count: filled, layout: Sph.layout, look: particle_look, casts: False, origin: { x: 0, y: 0, z: 0 } },
	)

out : Play -> Frame.Out
out = |play| { commands: play.stage.commands(), changed: 1, run: Continue, on_arrival: False }

# The GPU objects: the stage, the built-in models, the fluid and the groups that draw it.
load! : Io(Model) => Try({}, GpuDevice.Error)
load! = |io| {
	screen = RoccoGpu.open!(io, "board")?
	{ config, parts } = RoccoGpu.stage!(screen, picture)?
	handles = RoccoGpu.models!(screen, config, parts, library_config)?
	streams = Streams.handles(RoccoGpu.make!(screen, Streams.kit(config))?)
	sim = match Sph.new!(screen.device, Gpu.on(screen.device), water_config, |b| b.id) {
		Ok(made) => made
		Err(Failed(e)) => return Err(e)
		Err(Refused(_)) => {
			io.write!(|m| { ..m, note: "fluid refused" })
			return Ok({})
		}
	}
	pair = sim.buffers()
	group = |made| made.groups.get(0) ?? 0
	a = group(RoccoGpu.make!(screen, Streams.stream_group(config, pair.a.id))?)
	b = group(RoccoGpu.make!(screen, Streams.stream_group(config, pair.b.id))?)
	pool = { fx: sim, handles, streams, a, b, poured: False }
	io.write!(|m| { ..m, play: { ..m.play, stage: Stage.new(config).install(parts), water: On(pool) } })
	Ok({})
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("style", "width: 800px; height: 600px; display: block")], []),
			el("p", [attr("id", "hud")], [Html.scope("play.tick", text_of(|m| "tick ${m.play.tick.to_str()}"))]),
			el("p", [attr("id", "note")], [Html.scope("note", text_of(|m| m.note))]),
		],
	)
