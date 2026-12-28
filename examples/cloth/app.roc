app [Model, main] {
	assets: "../../packages/assets/main.roc",
	cloth: "../../packages/cloth/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
}

import assets.Library
import assets.Look
import cloth.Cloth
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
import html.Html exposing [attr, el, text_of]
import draw.Models
import draw.Streams
import math.Camera
import math.Math
import phys.Phys
import phys.Sim
import rb.Store
import rocco.RoccoFrame
import rocco.RoccoGpu
import stage.Stage

# A curtain of `cloth` in a 3D scene (README.md of this folder): pinned at the top, moved
# by a gusty wind, and pushed by a ball. The ball is a kinematic body of an `phys` world;
# the cloth mirrors it each step (`Cloth.mirror_all`). The cloth steps on the GPU, and
# `Streams.mesh` of `draw` draws its position and normal buffers. The floor and the ball are
# models. One step a frame.

step_dt : F32
step_dt = 0.016666668

# 32 by 24 vertices, 0.1 apart, the top at y = 2.6, held at every fourth top vertex and at
# the last one.
cloth_config : Cloth.Config
cloth_config = {
	..Cloth.config(32, 24),
	origin: { x: -1.55, y: 2.6, z: 0 },
	pins: [0, 4, 8, 12, 16, 20, 24, 28, 31],
	substeps: 8,
	ground: Ground(0),
}

ball_radius : F32
ball_radius = 0.4

ball_shape : Phys.Shape
ball_shape = Sphere({ r: ball_radius })

# Where the ball is at step `tick`: it swings across the curtain and through it.
ball_at : U32 -> Phys.Pose
ball_at = |tick| {
	t = tick.to_f32() * step_dt
	{ ..Phys.identity, x: 1.1 * Math.sin(0.9 * t), y: 1.1, z: 0.8 * Math.sin(1.7 * t) }
}

# The wind of step `tick`, toward +z with gusts and a little sideways.
wind_at : U32 -> { x : F32, y : F32, z : F32 }
wind_at = |tick| {
	t = tick.to_f32() * step_dt
	{ x: 1.5 * Math.sin(0.6 * t), y: 0, z: 2.5 + 2 * Math.sin(2.3 * t) }
}

Prop := { x : F32, y : F32, z : F32, look : Look }.{
	pose3 : Prop -> Store.Pose3
	pose3 = |p| { x: p.x, y: p.y, z: p.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	alive : Prop -> Bool
	alive = |_p| True

	look : Prop -> Look
	look = |p| p.look

	at : Prop, Phys.Pose -> Prop
	at = |p, to| { x: to.x, y: to.y, z: to.z, look: p.look }
}

floor_look : Look
floor_look = Look.box(6, 0.05, 6, 0xFF70_6050)

ball_look : Look
ball_look = Look.ball(ball_radius, 0xFF30_D040)

# The curtain: red.
cloth_colour : U32
cloth_colour = 0xFF30_30D0

camera : Camera.Camera
camera = Camera.look_at({ x: 0, y: 1.6, z: 5.5 }, { x: 0, y: 1.3, z: 0 })

Fx : Cloth(GpuDevice.Buffer, Encoder.Pipeline)

# The load task makes the cloth; the first frame after it writes the first positions
# (`placed`). One variant for both states: with a second variant of the same payload, the
# compiler keeps the lists of the cloth shared, and each step allocates.
Drape : [Loading, On(Curtain)]

Curtain : { fx : Fx, set : Box(Gear), placed : Bool }

# What draws the curtain. It is in a box, so that a turn does not copy it into the new model.
Gear : { handles : Models.Handles, streams : Streams.Handles, a : { positions : U64, normals : U64 }, b : { positions : U64, normals : U64 }, indices : U64, count : U32 }

Play : {
	stage : Stage,
	models : Models,
	library : Library,
	list : Encoder,
	drape : Drape,
	world : Sim(Inline),
	bodies : List((Phys.Body, Phys.Shape)),
	floor : Store(Prop),
	ball : Store(Prop),
	tick : U32,
}

Model : { play : Play, note : Str }

# The picture: one pass into the canvas with 4 samples, after a shadow pass that reaches
# past the floor.
picture : Stage.Config
picture = { ..Stage.light_solid, shadows: Cascades({ count: 1, size: 1024, far: 8 }), clear: { r: 0.55, g: 0.7, b: 0.9, a: 1 } }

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

# The world of the ball: one kinematic body.
start_world : {} -> (Sim(Inline), Phys.Body)
start_world = |{}| {
	world = Sim.start(Phys.config(4), Inline.new([])) ?? crash "the world does not take this config"
	(with_ball, added) = world.add({ kind: Kinematic, shape: ball_shape, material: 0, layer: 1, mask: 1, report: False, bullet: False, at: ball_at(0) })
	(with_ball, added ?? crash "no room for the ball")
}

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.run!(|io| RoccoGpu.run!(io, load!, |m, note| { ..m, note }))
	(world, body) = start_world({})
	start = ball_at(0)
	{
		play: {
			stage: Stage.new(picture),
			models: Models.new(8),
			library: Library.new(library_config).builtin(Models.built_in({})),
			list: Encoder.new({}),
			drape: Loading,
			world,
			bodies: [(body, ball_shape)],
			floor: Store.with_capacity3(1).spawn3({ x: 0, y: -0.05, z: 0, look: floor_look }).0,
			ball: Store.with_capacity3(1).spawn3({ x: start.x, y: start.y, z: start.z, look: ball_look }).0,
			tick: 0,
		},
		note: "",
	}
}

# One step of the ball's world: the drive of step `tick`, and the newest results.
world_step : Sim(Inline), List((Phys.Body, Phys.Shape)), U32 -> Sim(Inline)
world_step = |world, bodies, tick| {
	(gated, _) = world.turn(Vsync).take({}).gate()
	driven =
		match bodies.first() {
			Ok((body, _)) => gated.drive(body, Place(ball_at(tick)))
			Err(_) => gated
		}
	(sealed, _) = driven.seal({})
	sealed.take({})
}

# One frame: the ball, the cloth step, then the scene with the curtain.
frame_step : Play, Frame.Input -> Play
frame_step = |play, input| {
	{ stage, models, library, list, drape, world, bodies, floor, ball, tick } = play
	next = world_step(world, bodies, tick)
	at =
		match bodies.first() {
			Ok((body, _)) => next.pose(body) ?? ball_at(tick)
			Err(_) => ball_at(tick)
		}
	moved = ball.each(at, |p, to| Prop.at(p, to))
	begun = stage.turn().begin(Deep(camera), RoccoFrame.size(input)).light(sun).light(sky)
	empty = list.reset()
	match drape {
		Loading => {
			{ stage: begun.finish(), models, library, list: empty, drape: Loading, world: next, bodies, floor, ball: moved, tick: tick + 1 }
		}
		On({ fx, set, placed }) => {
			{ handles, streams, a, b, indices, count } = Box.unbox(set)
			# The first positions, once. `init` writes into the pen and keeps the cloth.
			first = if (placed) empty else fx.init(empty)
			(stepped, computed) = fx.mirror_all(next, bodies).set_wind(wind_at(tick)).step(first, step_dt)
			(drawn, solids) = models.begin(library, begun.eye_of()).batch(floor, 1).batch(moved, 1).draw(begun, handles)
			groups = if (stepped.side() == A) a else b
			done = draw_curtain(solids, streams, handles, groups, indices, count).records(computed.bytes()).finish()
			drape2 = On({ fx: stepped, set, placed: True })
			{ stage: done, models: drawn, library, list: computed, drape: drape2, world: next, bodies, floor, ball: moved, tick: tick + 1 }
		}
	}
}

# The curtain mesh: the buffers of the last step, with the fixed index buffer.
draw_curtain : Stage, Streams.Handles, Models.Handles, { positions : U64, normals : U64 }, U64, U32 -> Stage
draw_curtain = |stage, streams, handles, groups, indices, count|
	Streams.mesh(
		stage,
		streams,
		handles,
		{
			groups,
			positions: Cloth.layout,
			normals: Cloth.layout,
			indices: { buffer: indices, format: Index16, count },
			colour: cloth_colour,
			casts: True,
		},
	)

out : Play -> Frame.Out
out = |play| { commands: play.stage.commands(), changed: 1, run: Continue, on_arrival: False }

# The GPU objects: the stage, the built-in models, the cloth and the groups that draw it.
load! : Io(Model) => Try({}, GpuDevice.Error)
load! = |io| {
	screen = RoccoGpu.open!(io, "board")?
	{ device, render: _, surface: _ } = screen
	{ config, parts } = RoccoGpu.stage!(screen, picture)?
	handles = RoccoGpu.models!(screen, config, parts, library_config)?
	streams = Streams.handles(RoccoGpu.make!(screen, Streams.kit(config))?)
	fx = match Cloth.new!(device, Gpu.on(device), cloth_config, |b| b.id) {
		Ok(made) => made
		Err(Failed(e)) => return Err(e)
		Err(_) => {
			io.write!(|m| { ..m, note: "cloth refused" })
			return Ok({})
		}
	}
	indices = device.upload!({ usage: [Index], owner: App }, Cloth.indices(cloth_config))?
	pair = fx.buffers()
	normals = match fx.normals() {
		Ok(n) => n.id
		Err(NoStream) => return Err(Invalid("the cloth has no normals"))
	}
	group_a = RoccoGpu.make!(screen, Streams.mesh_groups(config, { positions: pair.a.id, normals }))?
	group_b = RoccoGpu.make!(screen, Streams.mesh_groups(config, { positions: pair.b.id, normals }))?
	two = |made| { positions: made.groups.get(0) ?? 0, normals: made.groups.get(1) ?? 0 }
	curtain = { fx, set: Box.box({ handles, streams, a: two(group_a), b: two(group_b), indices: indices.id, count: Cloth.index_count(cloth_config) }), placed: False }
	io.write!(|m| { ..m, play: { ..m.play, stage: Stage.new(config).install(parts), drape: On(curtain) } })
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
