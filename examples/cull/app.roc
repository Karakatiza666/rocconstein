app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	cull: "../../packages/cull/main.roc",
	draw: "../../packages/draw/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../packages/core/main.roc",
	rbgpu: "../../packages/gpu/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
}

import core.App
import core.Controls
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, text_of]
import assets.Library
import assets.Look
import cull.Cull
import rbgpu.Rg
import draw.Models
import draw.Streams
import math.Camera
import math.Math
import math.Vec3
import rocco.RoccoFrame
import rocco.RoccoGpu
import stage.Stage

# GPU frustum culling with indirect draws (README.md of this folder): 262,144 shapes in a field,
# culled by `cull` against the camera frustum, with one LOD by distance (spheres near,
# cylinders, then cubes). The culling writes the arguments of one indirect draw for each LOD;
# the CPU never names the count in a draw. The counts are read back later for the page.

count : U32
count = 262144

columns : U32
columns = 512

lod1 : F32
lod1 = 30

lod2 : F32
lod2 = 70

config : Cull.Config
# `WhenReady`: a step does not wait for the counts of the step before it.
config = { capacity: count, counts: Bool.True, latency: WhenReady({ max: 4 }), max_steps: 1, stall_frames: 30, tag: 1 }

# The eye and the look of the fly camera.
Fly : { x : F32, y : F32, z : F32, yaw : F32, pitch : F32 }

start : Fly
start = { x: 0, y: 8, z: -60, yaw: 0, pitch: -0.15 }

# Units a second, radians a second for the arrows, radians for one CSS pixel of a drag.
move_speed : F32
move_speed = 25

turn_speed : F32
turn_speed = 1.5

drag_speed : F32
drag_speed = 0.004

# The GPU objects. `group` draws the records, and the list of each LOD chooses among them.
Scene : {
	store : Rg.Store(GpuDevice.Buffer),
	compiled : Rg.Compiled(Encoder.Pipeline),
	meshes : List(Cull.Mesh),
	handles : Models.Handles,
	lists : { a : U64, b : U64, c : U64 },
	args : U64,
	group : U64,
	# The shapes in the buffers, `count` of them.
	shapes : U32,
}

# The instances that the newest report draws, for each LOD.
Drawn : { a : U32, b : U32, c : U32 }

Play : {
	stage : Stage,
	library : Library,
	gpu : [Loading, On(Scene)],
	list : Encoder,
	fly : Fly,
	last_ns : U64,
	seen : U64,
	drawn : Drawn,
	# The count of the CPU oracle for the view of the last press of C; `checks` counts the presses.
	cpu : U32,
	checks : U32,
}

Model : { play : Play, note : Str }

# One pass into the canvas. 262,144 shapes cast no shadows.
picture : Stage.Config
picture = { ..Stage.light_solid, samples: 1, shadows: NoShadows, clear: { r: 0.03, g: 0.04, b: 0.09, a: 1 } }

# Colours of lights are linear.
sun : Stage.Light
sun = Sun({ toward: { x: 0.3, y: 1, z: 0.5 }, colour: { x: 1.6, y: 1.6, z: 1.6 }, casts: False })

sky : Stage.Light
sky = Ambient({ up: { x: 0.36, y: 0.39, z: 0.45 }, down: { x: 0.15, y: 0.13, z: 0.12 } })

# The models of the packs: here the built-in ones only.
library_config : Library.Config
library_config = { ..Library.defaults, sheets: 0 }

# The built-in models that the levels of detail draw.
ball_model : U32
ball_model = 1

cylinder_model : U32
cylinder_model = 4

box_model : U32
box_model = 0

main = App.{ init!, view, game: game_loop }

game_loop : Frame.Loop(Model)
game_loop = Frame.loop(
	{ surface: "board", at: "play", labels: ["drawn", "checks"], ui_every_ns: RoccoFrame.ui_every_ns },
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
			library: Library.new(library_config).builtin(Models.built_in({})),
			gpu: Loading,
			list: Encoder.new({}),
			fly: start,
			last_ns: 0,
			seen: 0,
			drawn: { a: 0, b: 0, c: 0 },
			cpu: 0,
			checks: 0,
		},
		note: "",
	}
}

# The camera after `dt` seconds of the keys and the drag: W, A, S, D walk, Space and Shift go up
# and down, the arrows turn, and a drag of the primary button looks around.
steer : Fly, Controls, F32 -> Fly
steer = |fly, controls, dt| {
	axis = |plus, minus| (if (controls.key_down(plus)) 1.0.F32 else 0) - (if (controls.key_down(minus)) 1.0.F32 else 0)
	drag = controls.mouse_delta()
	held = if (controls.button_down(Primary)) drag_speed else 0
	yaw = fly.yaw + axis(ArrowLeft, ArrowRight) * turn_speed * dt - drag.dx * held
	pitch = (fly.pitch + axis(ArrowUp, ArrowDown) * turn_speed * dt - drag.dy * held).max(-Camera.max_pitch).min(Camera.max_pitch)
	walk = axis(KeyW, KeyS) * move_speed * dt
	side = axis(KeyD, KeyA) * move_speed * dt
	rise = axis(Space, ShiftLeft) * move_speed * dt
	right = Camera.right(yaw)
	{
		x: fly.x + Math.sin(yaw) * walk + right.x * side,
		y: fly.y + rise,
		z: fly.z + Math.cos(yaw) * walk + right.z * side,
		yaw,
		pitch,
	}
}

camera_of : Fly -> Camera.Camera
camera_of = |f| Camera.fly({ x: f.x, y: f.y, z: f.z }, f.yaw, f.pitch)

view_of : Camera.Camera, { width : U32, height : U32 }, List(Cull.Mesh) -> Cull.View
view_of = |camera, size, meshes|
	Cull.view_of(camera, size.width.max(1).to_f32() / size.height.max(1).to_f32(), { count, lod1, lod2, meshes })

# One frame: the camera, one culling step when the answers are not too old, then the three
# indirect draws. A held step draws again what the last step left.
frame_step : Play, Frame.Input -> Play
frame_step = |play, input| {
	{ stage, library, gpu, list, fly, last_ns, seen, drawn, cpu, checks } = play
	dt = if (input.now_ns > last_ns) (input.now_ns - last_ns).min(50000000).to_u32_wrap().to_f32() * 0.000000001 else 0
	flown = steer(fly, input.controls, dt)
	camera = camera_of(flown)
	size = RoccoFrame.size(input)
	begun = stage.turn().begin(Deep(camera), size).light(sun).light(sky)
	match gpu {
		Loading => { stage: begun.finish(), library, gpu: Loading, list, fly: flown, last_ns: input.now_ns, seen, drawn, cpu, checks }
		On(scene) => {
			{ store, compiled, meshes, handles, lists, args, group, shapes } = scene
			(gated, gate) = store.turn(Vsync).take(input.readbacks).gate()
			(answered, run) = match gate {
				Ready({ view: newest, from: _, to: _ }) => (newest, Bool.True)
				Lost({ view: newest, step: _, from: _, to: _ }) => (newest, Bool.True)
				Hold => (seen, Bool.False)
			}
			fresh = list.reset()
			shot = view_of(camera, { width: size.width, height: size.height }, meshes)
			(stepped, computed) = if run {
				written = Cull.params(gated, fresh, shot)
				gated.step(compiled, written)
			} else {
				(gated, fresh)
			}
			found = match stepped.at_of(answered, 0) {
				Ok(at) => { a: stepped.u32_at(at + 4), b: stepped.u32_at(at + 24), c: stepped.u32_at(at + 44) }
				Err(_) => drawn
			}
			# The CPU oracle of the same view, only on a press of C (it allocates).
			(oracle, presses) = if input.controls.key_pressed(KeyC) {
				(Cull.cull(shot, bounds(shapes)).lists.fold(0.U32, |n, l| n + l.len().to_u32_wrap()), checks + 1)
			} else {
				(cpu, checks)
			}
			near = draw_lod(begun, handles, library, group, lists.a, args, 0)
			middle = draw_lod(near, handles, library, group, lists.b, args, 1)
			done = draw_lod(middle, handles, library, group, lists.c, args, 2).records(computed.bytes()).finish()
			{
				stage: done,
				library,
				gpu: On({ store: stepped, compiled, meshes, handles, lists, args, group, shapes }),
				list: computed,
				fly: flown,
				last_ns: input.now_ns,
				seen: answered,
				drawn: found,
				cpu: oracle,
				checks: presses,
			}
		}
	}
}

# The shapes of one LOD: `list` names their records, and the arguments are those that the
# culling wrote for it.
draw_lod : Stage, Models.Handles, Library, U64, U64, U64, U64 -> Stage
draw_lod = |stage, handles, library, group, list, args, lod|
	Streams.listed(
		stage,
		handles,
		library,
		{ model: ball_model, group, slots: { buffer: list, offset: Cull.list_at }, args: { buffer: args, offset: Cull.draw_at(lod) }, casts: False },
	)

out : Play -> Frame.Out
out = |play| { commands: play.stage.commands(), changed: 3, run: Continue, on_arrival: False }

# Shape `i`: its place in a grid of `columns` columns around the origin, and its size.
place : U32 -> { center : Vec3.Vec3, size : F32 }
place = |i| {
	col = i % columns
	row = i // columns
	{
		center: {
			x: (col.to_f32() - 45) * 2.5,
			y: ((i * 7) % 11).to_f32() * 0.6 - 3,
			z: (row.to_f32() - 45) * 2.5,
		},
		size: 0.35 + ((i * 13) % 5).to_f32() * 0.08,
	}
}

# The bounding sphere of each of `n` shapes: it holds the sphere, the cylinder and the cube of
# its size. `bounds` and the byte lists below take `n` from the running program: with constant
# inputs only, the compiler makes each list at compile time and puts it in the wasm (20 MB).
bounds : U32 -> List(Cull.Bound)
bounds = |n| {
	var $out = List.with_capacity(n.to_u64())
	var $i = 0.U32
	while $i < n {
		p = place($i)
		$out = $out.append({ center: p.center, radius: 1.75 * p.size })
		$i = $i + 1
	}
	$out
}

le : List(U8), U32 -> List(U8)
le = |b, w| b.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap())

# The bounds as the 16-byte records of stream 0 of `cull`.
bound_bytes : U32 -> List(U8)
bound_bytes = |n|
	bounds(n).fold(
		List.with_capacity(16 * n.to_u64()),
		|l, b| l |> le(b.center.x.to_bits()) |> le(b.center.y.to_bits()) |> le(b.center.z.to_bits()) |> le(b.radius.to_bits()),
	)

# The record of each shape, a ball of the built-in models with its own size and colour. The
# meshes of the other LODs read the same record.
records : Library, U32 -> List(U8)
records = |library, n| {
	var $out = List.with_capacity(48 * n.to_u64())
	var $i = 0.U32
	while $i < n {
		p = place($i)
		red = ($i % columns) * 255 // columns
		blue = ($i // columns) * 255 // (n // columns + 1)
		colour = 0xFF00_0000 + red + 0x100 * 180 + 0x10000 * blue
		look = Look.ball(p.size, colour)
		$out = Models.record($out, library, look, { x: p.center.x, y: p.center.y, z: p.center.z, qx: 0, qy: 0, qz: 0, qw: 1 })
		$i = $i + 1
	}
	$out
}

# The GPU objects: the stage, the built-in models, the culling and the group that draws.
load! : Io(Model) => Try({}, GpuDevice.Error)
load! = |io| {
	screen = RoccoGpu.open!(io, "board")?
	{ device, render: _, surface: _ } = screen
	{ config: stage_config, parts } = RoccoGpu.stage!(screen, picture)?
	handles = RoccoGpu.models!(screen, stage_config, parts, library_config)?
	made = match Cull.new!(device, config, |b| b.id) {
		Ok(m) => m
		Err(Failed(e)) => return Err(e)
		Err(Refused(_)) => return Err(Invalid("cull refused"))
	}
	store = made.store
	compiled = match Rg.compile!(Gpu.on(device), store, Cull.graph(config)) {
		Ok(c) => c
		Err(Failed(e)) => return Err(e)
		Err(Refused(_)) => return Err(Invalid("cull refused"))
	}
	library = io.read!(|m| m.play.library)
	# The shapes that stream 0 (16 bytes a shape) holds, at most `count`: a value that only the
	# running program has (see `bounds`).
	shapes = match store.current(0) {
		Ok(bound) => {
			held = (bound.buf.len // 16).to_u32_wrap().min(count)
			device.write!(bound.buf, 0, bound_bytes(held))?
			held
		}
		Err(_) => return Err(Invalid("cull refused"))
	}
	stored = device.upload!({ usage: [Storage], owner: App }, records(library, shapes))?
	group = RoccoGpu.make!(screen, Streams.listed_group(stage_config, stored.id))?.groups.get(0) ?? 0
	lists = match (made.lists.get(0), made.lists.get(1), made.lists.get(2)) {
		(Ok(a), Ok(b), Ok(c)) => { a: a.id, b: b.id, c: c.id }
		_ => return Err(Invalid("cull refused"))
	}
	on = On({
		store,
		compiled,
		meshes: [Streams.mesh_of(library, ball_model, 0), Streams.mesh_of(library, cylinder_model, 0), Streams.mesh_of(library, box_model, 0)],
		handles,
		lists,
		args: made.args.id,
		group,
		shapes,
	})
	io.write!(|m| { ..m, play: { ..m.play, stage: Stage.new(stage_config).install(parts), gpu: on } })
	Ok({})
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("tabindex", "0"), attr("style", "width: 100%; max-width: 800px; height: 600px; display: block")], []),
			el("p", [attr("id", "hud")], [Html.scope("play.drawn", text_of(|m| "drawn ${(m.play.drawn.a + m.play.drawn.b + m.play.drawn.c).to_str()} of ${count.to_str()} near ${m.play.drawn.a.to_str()} mid ${m.play.drawn.b.to_str()} far ${m.play.drawn.c.to_str()}"))]),
			el("p", [attr("id", "cpu")], [Html.scope("play.checks", text_of(|m| "checks ${m.play.checks.to_str()} cpu ${m.play.cpu.to_str()}"))]),
			el("p", [attr("id", "note")], [Html.scope("note", text_of(|m| m.note))]),
		],
	)
