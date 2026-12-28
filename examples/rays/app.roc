app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	field: "field/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../packages/core/main.roc",
	rbgpu: "../../packages/gpu/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
}

import assets.Library
import assets.Look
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
import field.Field
import rbgpu.Rg
import draw.Gizmo
import draw.Models
import draw.Streams
import math.Camera
import rocco.RoccoFrame
import rocco.RoccoGpu
import stage.Stage

# Ray casts on the GPU (README.md of this folder): 16,384 boxes move, a linear BVH over them is
# built every 8th step and refit on the others, and 4,096 rays from a moving eye are cast through
# it. The boxes and a marker at each hit are GPU buffers that the draw reads. A report (the hit
# count and one ray of each row of the fan) is read back for the count on the page and for those
# 64 rays, drawn as lines (red to a hit, grey to the ground).

size : Field.Size
size = { boxes: 16384, side: 64 }

line_count : U32
line_count = size.side

# The tree is built again at the first step of each period, and refit at the others.
build_period : U64
build_period = 8

# The boxes and the markers are records that the kernels write: `Streams.listed` draws them with
# a fixed list of slots and fixed arguments.
Instances : { group : U64, slots : U64, args : U64 }

Scene : {
	store : Rg.Store(GpuDevice.Buffer),
	made : Box(Made),
}

# What no frame changes is in a `Box`, so that the model that each turn allocates stays small.
Made : {
	build : Rg.Compiled(Encoder.Pipeline),
	refit : Rg.Compiled(Encoder.Pipeline),
	handles : Models.Handles,
	lines : Gizmo.Handles,
	boxes : Instances,
	markers : Instances,
}

Play : {
	stage : Stage,
	models : Models,
	library : Library,
	gizmo : Gizmo,
	rays : [Loading, On(Scene)],
	list : Encoder,
	step : U64,
	seen : U64,
	hits : U32,
}

Model : { play : Play, note : Str }

# One pass into the canvas, with one sample, so that a marker of a few pixels keeps its colour,
# and no shadows: the scene is data.
picture : Stage.Config
picture = { ..Stage.light_solid, samples: 1, shadows: NoShadows, clear: { r: 0.03, g: 0.04, b: 0.09, a: 1 } }

library_config : Library.Config
library_config = { ..Library.defaults, sheets: 0 }

camera : Camera.Camera
camera = Camera.look_at({ x: 0, y: 58, z: 62 }, { x: 0, y: 0, z: 4 })

sun : Stage.Light
sun = Sun({ toward: { x: 0.3, y: 1, z: 0.5 }, colour: { x: 0.85, y: 0.85, z: 0.85 }, casts: False })

sky : Stage.Light
sky = Ambient({ up: { x: 0.11, y: 0.11, z: 0.11 }, down: { x: 0.11, y: 0.11, z: 0.11 } })

# The built-in plane, 68 by 68.
floor_look : Look
floor_look = { ..Look.box(34, 1, 34, 0xFF40_3830), model: 3 }

main = App.{ init!, view, game: game_loop }

game_loop : Frame.Loop(Model)
game_loop = Frame.loop(
	{ surface: "board", at: "play", labels: ["step", "hits"], ui_every_ns: RoccoFrame.ui_every_ns },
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
			models: Models.new(8),
			library: Library.new(library_config).builtin(Models.built_in({})),
			gizmo: Gizmo.new(line_count.to_u64()),
			rays: Loading,
			list: Encoder.new({}),
			step: 0,
			seen: 0,
			hits: 0,
		},
		note: "",
	}
}

# One frame: one step of the graph when the answers are not too old, then the draw.
frame_step : Play, Frame.Input -> Play
frame_step = |play, input| {
	{ stage, models, library, gizmo, rays, list, step, seen, hits } = play
	begun = stage.turn().begin(Deep(camera), RoccoFrame.size(input)).light(sun).light(sky)
	match rays {
		Loading => { stage: begun.finish(), models, library, gizmo, rays: Loading, list, step, seen, hits }
		On(scene) => {
			{ store, made } = scene
			{ build, refit, handles, lines, boxes, markers } = Box.unbox(made)
			(gated, gate) = store.turn(Vsync).take(input.readbacks).gate()
			# A held step draws again what the last step left, with the lines of the last report.
			(answered, run) = match gate {
				Ready({ view: newest, from: _, to: _ }) => (newest, Bool.True)
				Lost({ view: newest, step: _, from: _, to: _ }) => (newest, Bool.True)
				Hold => (seen, Bool.False)
			}
			fresh = list.reset()
			next = gated.next_step()
			(stepped, computed) = if (run) {
				written = Field.params(gated, fresh, size, next.to_u32_wrap())
				# A `match` with both calls: nightly-2026-12-16 copies the lists of the store
				# when an `if` expression is the argument of `step`.
				match next % build_period {
					1 => gated.step(build, written)
					_ => gated.step(refit, written)
				}
			} else {
				(gated, fresh)
			}
			(drawn, solids) = models.begin(library, begun.eye_of()).one(floor_look, floor_pose).draw(begun, handles)
			(traced, found) = match stepped.at_of(answered, 0) {
				Ok(at) => (lines_of(gizmo.clear().width(1), stepped, at, answered.to_u32_wrap()), stepped.u32_at(at))
				Err(_) => (gizmo.clear(), hits)
			}
			listed = draw_listed(draw_listed(solids, handles, library, boxes), handles, library, markers)
			{
				stage: Gizmo.draw(listed, lines, traced).records(computed.bytes()).finish(),
				models: drawn,
				library,
				gizmo: traced,
				rays: On({ store: stepped, made }),
				list: computed,
				step: if (run) next else step,
				seen: answered,
				hits: found,
			}
		}
	}
}

floor_pose : Store.Pose3
floor_pose = { x: 0, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }

draw_listed : Stage, Models.Handles, Library, Instances -> Stage
draw_listed = |stage, handles, library, i|
	Streams.listed(stage, handles, library, { model: 0, group: i.group, slots: { buffer: i.slots, offset: 0 }, args: { buffer: i.args, offset: 0 }, casts: False })

# One ray of each row of the fan, as a line from the eye of the step that the report is of.
lines_of : Gizmo, Rg.Store(GpuDevice.Buffer), U64, U32 -> Gizmo
lines_of = |gizmo, store, at, step| {
	(ex, ey, ez) = Field.eye(step)
	var $g = gizmo
	var $k = 0.U32
	while $k < size.side {
		record = at + 8 * (1 + $k).to_u64()
		hit = store.u32_at(record) != 0xFFFF_FFFF
		t = store.f32_at(record + 4)
		(tx, ty, tz) = Field.target(size, Field.sampled(size, $k))
		to = { x: ex + (tx - ex) * t, y: ey + (ty - ey) * t, z: ez + (tz - ez) * t }
		colour = if (hit) 0xFF30_30FF else 0xFF80_8080
		$g = $g.line({ x: ex, y: ey, z: ez }, to, colour)
		$k = $k + 1
	}
	$g
}

out : Play -> Frame.Out
out = |play| { commands: play.stage.commands(), changed: 3, run: Continue, on_arrival: False }

# The GPU objects: the stage, the built-in models, the lines and the graphs of the rays.
load! : Io(Model) => Try({}, GpuDevice.Error)
load! = |io| {
	screen = RoccoGpu.open!(io, "board")?
	{ device, render: _, surface: _ } = screen
	{ config, parts } = RoccoGpu.stage!(screen, picture)?
	handles = RoccoGpu.models!(screen, config, parts, library_config)?
	lines = Gizmo.handles(parts, RoccoGpu.make!(screen, Gizmo.kit(config))?)
	compiler = Gpu.on(device)
	store = match Rg.new!(device, Field.spec(size), |b| b.id) {
		Ok(made) => made
		Err(Failed(e)) => return Err(e)
		Err(Refused(_)) => {
			io.write!(|m| { ..m, note: "rays refused" })
			return Ok({})
		}
	}
	build = match Rg.compile!(compiler, store, Field.build_graph(size)) {
		Ok(made) => made
		Err(Failed(e)) => return Err(e)
		Err(Refused(_)) => {
			io.write!(|m| { ..m, note: "rays refused" })
			return Ok({})
		}
	}
	refit = match Rg.compile!(compiler, store, Field.refit_graph(size)) {
		Ok(made) => made
		Err(Failed(e)) => return Err(e)
		Err(Refused(_)) => {
			io.write!(|m| { ..m, note: "rays refused" })
			return Ok({})
		}
	}
	id_of = |stream|
		match store.current(stream) {
			Ok(c) => c.id
			Err(_) => 0
		}
	library = Library.new(library_config).builtin(Models.built_in({}))
	boxes = instances!(screen, config, library, id_of(Field.box_instances), size.boxes)?
	markers = instances!(screen, config, library, id_of(Field.marker_instances), Field.rays(size))?
	on = On({ store, made: Box.box({ build, refit, handles, lines, boxes, markers }) })
	io.write!(|m| { ..m, play: { ..m.play, stage: Stage.new(config).install(parts), rays: on } })
	Ok({})
}

# The group of the records in `buffer`, the list of their slots and the arguments of a draw of
# `count` boxes.
instances! : RoccoGpu.Screen(Model), Stage.Config, Library, U64, U32 => Try(Instances, GpuDevice.Error)
instances! = |screen, config, library, buffer, count| {
	made = RoccoGpu.make!(screen, Streams.listed_group(config, buffer))?
	mesh = Streams.mesh_of(library, 0, 0)
	slots = screen.device.upload!({ usage: [Vertex], owner: App }, words(slots_of(count, 0, [])))?
	args = screen.device.upload!({ usage: [Indirect], owner: App }, words([mesh.index_count, count, mesh.first_index, mesh.base_vertex.to_u32_wrap(), 0]))?
	Ok({ group: made.groups.get(0) ?? 0, slots: slots.id, args: args.id })
}

# Slot 1 + 3 * i names record i of a buffer of records only (README of `draw`).
slots_of : U32, U32, List(U32) -> List(U32)
slots_of = |count, i, list| if (i < count) slots_of(count, i + 1, list.append(1 + 3 * i)) else list

words : List(U32) -> List(U8)
words = |list|
	list.fold([], |l, w| l.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap()))

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("style", "width: 100%; max-width: 800px; height: 600px; display: block")], []),
			el("p", [attr("id", "hud")], [Html.scope("play.hits", text_of(|m| "boxes ${size.boxes.to_str()} rays ${Field.rays(size).to_str()} hits ${m.play.hits.to_str()}"))]),
			el("p", [attr("id", "step")], [Html.scope("play.step", text_of(|m| "step ${m.play.step.to_str()}"))]),
			el("p", [attr("id", "note")], [Html.scope("note", text_of(|m| m.note))]),
		],
	)
