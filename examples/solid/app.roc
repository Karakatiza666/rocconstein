app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import assets.Look
import core.App
import core.Ctx
import core.Frame
import core.GpuDevice
import core.Io
import core.Lens
import core.View
import draw.Gizmo
import draw.Models
import draw.Pen
import draw.Streams
import html.Html exposing [attr, el, text_of]
import input.Actions
import input.Bindings
import math.Camera
import math.Math
import math.Quat
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoGpu
import rocco.Show
import stage.Stage
import text.Book

# Lit meshes in 3D (README.md of this folder): a floor, the five built-in models that turn, a ring
# of 240 small cubes that goes round, and in the middle a green cube in front of a larger magenta
# cube (the depth probe of tests/solid). The camera stands still. Also the other draws of `draw`: a
# stream of yellow spheres from a GPU buffer, a cyan flag from position and normal buffers (seen
# from its back), a red line, and a 2D sprite on top. `Kit` runs the game. A second task makes the
# GPU buffers of the stream and the flag and puts them into the world.

# An entity in 3D: its place, the axis and the angle of its turn, the turn a second, its look.
Prop := { x : F32, y : F32, z : F32, axis : { x : F32, y : F32, z : F32 }, angle : F32, spin : F32, orbit : F32, look : Look }.{
	pose3 : Prop -> Store.Pose3
	pose3 = |p| {
		q = Quat.from_axis_angle(p.axis, p.angle)
		{ x: p.x, y: p.y, z: p.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w }
	}

	alive : Prop -> Bool
	alive = |_p| True

	look : Prop -> Look
	look = |p| p.look

	# Turn by `spin` a second; with an `orbit`, also go round the y axis at that speed.
	step : Prop, Game.Ctx(Actions(Act)) -> Prop
	step = |p, c| {
		turn = p.orbit * c.dt
		cs = Math.cos(turn)
		sn = Math.sin(turn)
		{ ..p, x: p.x * cs + p.z * sn, z: p.z * cs - p.x * sn, angle: p.angle + p.spin * c.dt }
	}
}

# The game takes no input, and `Kit` needs a type of actions.
Act := [Nothing].{
	index : Act -> U64
	index = |_| 0
}

# The buffers of the stream and the flag, the pipelines and groups that draw them, and the line.
Extra : {
	streams : Streams.Handles,
	lines : Gizmo.Handles,
	line : Gizmo,
	stream : U64,
	flag : { positions : U64, normals : U64 },
	indices : U64,
}

W : { props : Store(Prop), ring : Store(Prop), probe : Store(Prop), extra : [Loading, On(Extra)] }

props : Game.Lens(W, Store(Prop), b, c)
props = |w, b, f| {
	(a, c) = f(w.props, b)
	({ ..w, props: a }, c)
}

ring : Game.Lens(W, Store(Prop), b, c)
ring = |w, b, f| {
	(a, c) = f(w.ring, b)
	({ ..w, ring: a }, c)
}

probe : Game.Lens(W, Store(Prop), b, c)
probe = |w, b, f| {
	(a, c) = f(w.probe, b)
	({ ..w, probe: a }, c)
}

up : { x : F32, y : F32, z : F32 }
up = { x: 0, y: 1, z: 0 }

prop : F32, F32, F32, F32, Look -> Prop
prop = |x, y, z, spin, look| { x, y, z, axis: { x: 0.3, y: 1, z: 0.2 }, angle: 0, spin, orbit: 0, look }

cube : F32, F32, F32, U32 -> Look
cube = |hx, hy, hz, colour| Look.box(hx, hy, hz, colour)

ring_size : U64
ring_size = 240

# Cube `i` of the ring: radius 7, at height 4.5, a colour from its place.
ring_cube : U64 -> Prop
ring_cube = |i| {
	a = 6.2831853 * i.to_f32() / ring_size.to_f32()
	shade = (i * 255 // ring_size).to_u32_wrap()
	{ x: 7 * Math.cos(a), y: 4.5, z: 7 * Math.sin(a), axis: { x: 1, y: 0.5, z: 0 }, angle: a, spin: 2, orbit: 0.4, look: cube(0.15, 0.15, 0.15, 0xFF20_0000 + shade + 0x100 * (255 - shade)) }
}

spawn_ring : Store(Prop), U64 -> Store(Prop)
spawn_ring = |s, i| if (i < ring_size) spawn_ring(s.spawn3(ring_cube(i)).0, i + 1) else s

# The first world: the probe cubes, the floor and the turning models, and the ring.
world : {} -> W
world = |{}| {
	probe0 = Store.with_capacity3(2)
		.spawn3(prop(0, 1, 3, 0, cube(0.5, 0.5, 0.5, 0xFF00_FF00))).0
		.spawn3(prop(0, 1, -2, 0, cube(1.5, 1.5, 1.5, 0xFFFF_00FF))).0
	# The built-in plane is model 3 and the cylinder model 4.
	floor = { ..prop(0, -1, 0, 0, { ..cube(12, 1, 12, 0xFF50_6070), model: 3 }), axis: up }
	props0 = Store.with_capacity3(8)
		.spawn3(floor).0
		.spawn3(prop(-4.5, 0.2, 0, 0.7, Look.ball(0.8, 0xFF20_80FF))).0
		.spawn3(prop(4.5, 0.2, 0, -0.9, Look.capsule(0.4, 0.6, 0xFF30_C0FF))).0
		.spawn3(prop(-4.5, 0.2, -4, 1.1, { ..cube(0.6, 0.9, 0.6, 0xFFFF_A040), model: 4 })).0
		.spawn3(prop(4.5, 0.2, -4, 0.5, cube(0.7, 0.4, 0.9, 0xFF40_40E0))).0
	{ props: props0, ring: spawn_ring(Store.with_capacity3(ring_size), 0), probe: probe0, extra: Loading }
}

game : Game.Spec(W, Actions(Act), {}, [Nothing], RoccoFrame.Lent)
game = {
	step_ns: 8333333,
	max_steps: 4,
	events: 1,
	cues: { room: 1, window: 0 },
	stores: [Game.store3("props", props), Game.store3("ring", ring), Game.store3("probe", probe)],
	phases: [Game.each("props", props, Prop.step), Game.each("ring", ring, Prop.step)],
	huds: [],
	merge: Actions.merge,
}

camera : Camera.Camera
camera = Camera.look_at({ x: 0, y: 1, z: 10 }, { x: 0, y: 1, z: 0 })

# One pass into the canvas with 4 samples. No shadows.
picture : Stage.Config
picture = { ..Stage.light_solid, tone: Clamp, shadows: NoShadows, clear: { r: 0.55, g: 0.7, b: 0.9, a: 1 } }

spec : Kit.Spec(W, Act, {}, [Nothing])
spec = { canvas: "board", picture, keys: Bindings.new([], []), game, start: world, show, models: Kit.draw_models }

# The stream: 4 spheres, records of 32 bytes (position, 4 bytes not read, quaternion).
stream_count : U32
stream_count = 4

stream_records : List(F32)
stream_records = [-2.0, -1.0, 1.0, 2.0].fold([], |l, x| l.concat([x, 3, 2, 0, 0, 0, 0, 1]))

stream_layout : Streams.Layout
stream_layout = { stride: 32, position: Xyz(0), rotation: Quat(16), only: All }

# The flag: a square facing the camera, 16 bytes a vertex. Its triangles turn clockwise seen
# from the camera, and its normals point away from it, so the camera sees the back.
flag_layout : { offset : U64, stride : U32, at : U32 }
flag_layout = { offset: 0, stride: 16, at: 0 }

flag_positions : List(F32)
flag_positions = [-4.2, 1.7, 0, 0, -2.8, 1.7, 0, 0, -2.8, 2.7, 0, 0, -4.2, 2.7, 0, 0]

flag_normals : List(F32)
flag_normals = [0, 0, -1, 0, 0, 0, -1, 0, 0, 0, -1, 0, 0, 0, -1, 0]

# Six 16-bit indices: 0 2 1, 0 3 2.
flag_indices : List(U8)
flag_indices = [0, 0, 2, 0, 1, 0, 0, 0, 3, 0, 2, 0]

bytes_of : List(F32) -> List(U8)
bytes_of = |xs|
	xs.fold(
		[],
		|l, x| {
			w = x.to_bits()
			l.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap())
		},
	)

show : W, Show -> Show
show = |w, s|
	s.eye(Deep(camera))
		.light(Sun({ toward: { x: 0.3, y: 1, z: 0.5 }, colour: { x: 0.77, y: 0.77, z: 0.77 }, casts: False }))
		.light(Ambient({ up: { x: 0.05, y: 0.05, z: 0.05 }, down: { x: 0.05, y: 0.05, z: 0.05 } }))
		.models(w.probe)
		.models(w.props)
		.models(w.ring)
		.paint(Screen, {}, |pen, _| pen.disc({ image: Book.white, w: 48, h: 48, tint: 0xFF00_00FF }, { x: 40, y: 560, angle: 0 }))
		|> draw_extra(w)

# The stream, the flag and the line, when their task is done.
draw_extra : Show, W -> Show
draw_extra = |s, w|
	match w.extra {
		Loading => s
		On(x) => {
			parts = s.parts()
			streamed = Streams.stream(
				parts.stage,
				x.streams,
				parts.art.models(),
				parts.library,
				{ group: x.stream, offset: 0, count: stream_count, layout: stream_layout, look: Look.ball(0.35, 0xFF00_FFFF), casts: False },
			)
			flagged = Streams.mesh(
				streamed,
				x.streams,
				parts.art.models(),
				{ groups: x.flag, positions: flag_layout, normals: flag_layout, indices: { buffer: x.indices, format: Index16, count: 6 }, colour: 0xFFFF_FF00, casts: False },
			)
			Show.make({ ..parts, stage: Gizmo.draw(flagged, x.lines, x.line) })
		}
	}

Model : { kit : Kit(W, Act, {}, [Nothing]), note : Str }

kit : Lens(Model, Kit(W, Act, {}, [Nothing]))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.run!(|io| RoccoGpu.run!(io, extra!, |m, note| { ..m, note }))
	{ kit: Kit.start!(ctx, spec, kit), note: "" }
}

# The buffers of the stream and the flag. It waits for `Kit`, whose frame buffer the line uses.
extra! : Io(Model) => Try({}, GpuDevice.Error)
extra! = |io| {
	parts = io.when!(|m| if (m.kit.status == Ready) Ok(m.kit.stage.installed()) else Err(Waits))?
	screen = RoccoGpu.open!(io, "board")?
	{ device, render: _, surface: _ } = screen
	config = Stage.fit(picture, screen.render.caps!()?)
	streams = Streams.handles(RoccoGpu.make!(screen, Streams.kit(config))?)
	lines = Gizmo.handles(parts, RoccoGpu.make!(screen, Gizmo.kit(config))?)
	stored = |data| device.upload!({ usage: [Storage], owner: App }, bytes_of(data))
	records = stored(stream_records)?
	positions = stored(flag_positions)?
	normals = stored(flag_normals)?
	indices = device.upload!({ usage: [Index], owner: App }, flag_indices)?
	stream_group = RoccoGpu.make!(screen, Streams.stream_group(config, records.id))?
	flag = RoccoGpu.make!(screen, Streams.mesh_groups(config, { positions: positions.id, normals: normals.id }))?
	line = Gizmo.new(1).width(2).line({ x: -1.5, y: 3.8, z: 2 }, { x: 1.5, y: 3.8, z: 2 }, 0xFF00_00FF)
	extra = On(
		{
			streams,
			lines,
			line,
			stream: stream_group.groups.get(0) ?? 0,
			flag: { positions: flag.groups.get(0) ?? 0, normals: flag.groups.get(1) ?? 0 },
			indices: indices.id,
		},
	)
	io.write!(|m| { ..m, kit: with_extra(m.kit, extra) })
	Ok({})
}

with_extra : Kit(W, Act, {}, [Nothing]), [Loading, On(Extra)] -> Kit(W, Act, {}, [Nothing])
with_extra = |k, extra| { ..k, game: { ..k.game, user: { ..k.game.user, extra } } }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("style", "width: 100%; max-width: 800px; height: 600px; display: block")], []),
			el("p", [attr("id", "hud")], [Html.scope("kit.game.user.ring", text_of(|m| "ring ${m.kit.game.user.ring.len().to_str()} props ${m.kit.game.user.props.len().to_str()}"))]),
			el("p", [attr("id", "note")], [Html.scope("note", text_of(|m| "${m.note}${m.kit.fault}"))]),
		],
	)
