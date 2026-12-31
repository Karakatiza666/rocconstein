import anim.Anim
import assets.Library
import assets.Look
import core.Frame
import core.GpuDevice
import core.Io
import core.Writer
import draw.Models
import math.Camera
import rb.Store
import rocco.RoccoFrame
import rocco.RoccoGpu
import stage.Stage
import world.Eye
import world.Panel
import world.Plan
import world.Shown

## The picture of the world on the GPU: the models under a sun. World.boink draws its lines and
## labels over the picture.
## Packs.roc fills `library`.
Scene := {
	gpu : [Loading, On(On), NoGpu(Str)],
	stage : Stage,
	models : Models,
	library : Library,
}.{

	Item : { look : Look, at : Store.Pose3 }

	## `config`, `room`: for the loads of packs.
	On : { handles : Models.Handles, config : Stage.Config, room : Library.Config }

	## What the canvas shows: the level of the world panel, or an asset of the preview. `Says`: the
	## preview has nothing to draw, and maybe a sentence.
	Focus : [Level, Asset(Stand), Says(Str)]

	## A model or a prefab with a camera around it. `held`: the pointer of a turn.
	Stand : { eye : Eye, items : List(Scene.Item), anim : [Still, Plays(Anim)], held : [Free, Held(Panel.Point)] }

	## The world panel in the model of the window. The frame loop owns it: it draws a frame after
	## each write below `world`, and then sleeps. `has_news`: the last frame changed what the page
	## shows.
	World : { scene : Scene, focus : Focus, panel : Panel, plan : Plan, has_news : Bool }

	world : {} -> World
	world = |{}| { scene: Scene.new({}), focus: Level, panel: Panel.new({}), plan: Plan.new({}), has_news: False }

	## The name of the canvas.
	canvas : Str
	canvas = "world"

	spec : Frame.Spec
	spec = { surface: Scene.canvas, at: "world", labels: [], ui_every_ns: 0 }

	frame : World, Frame.Input -> World
	frame = |{ scene, focus, panel, plan, has_news: _ }, input| {
		scale = input.surface.scale.max(0.1)
		size = { width: input.surface.width.to_f32() / scale, height: input.surface.height.to_f32() / scale }
		# After a sleep the gap is long.
		seconds = input.gap_ns.min(50000000).to_u32_wrap().to_f32() / 1000000000
		match focus {
			Level => {
				is_resized = size != panel.size
				sized = if (is_resized) panel.resized(size) else panel
				next = sized.step(seconds)
				{ scene: scene.draw(sun, next.eye.camera(), if (plan.is_on) [] else next.models(), Still, input), focus, panel: next, plan, has_news: is_resized or panel.is_flying() }
			}
			Says(_) => { scene, focus, panel, plan, has_news: False }
			Asset(s) => {
				anim = match s.anim {
					Plays(a) => Plays(a.advance(seconds))
					Still => Still
				}
				{ scene: scene.draw(front_sun, s.eye.camera(), s.items, anim, input), focus: Asset({ ..s, anim }), panel, plan, has_news: False }
			}
		}
	}

	out : World -> Frame.Out
	out = |w| {
		moves = match w.focus {
			Level => w.panel.is_flying()
			Asset({ anim: Plays(_), .. }) => True
			_ => False
		}
		{ commands: w.scene.stage.commands(), changed: if (w.has_news) anything else 0, run: if (moves) Continue else Idle, on_arrival: False }
	}

	## Things in the middle of the picture. The camera is in front of a model.
	stand : List(Shown), [Still, Plays(Anim)] -> Stand
	stand = |things, anim| {
		eye: { ..Eye.start, yaw: Eye.start.yaw + 3.14159, pitch: -0.35 }.fit(things),
		items: things.keep_oks(
			|s|
				match s.drawn {
					Model(look) => Ok({ look, at: s.at })
					_ => Err(NotDrawn)
				},
		),
		anim,
		held: Free,
	}

	## The pointer in the preview: a drag turns the asset.
	pressed : Focus, Panel.Point -> Focus
	pressed = |focus, at|
		match focus {
			Asset(s) => Asset({ ..s, held: Held(at) })
			other => other
		}

	pointed : Focus, Panel.Point -> Focus
	pointed = |focus, at|
		match focus {
			Asset({ held: Held(last), eye, items, anim }) => Asset({ eye: eye.turn({ x: at.x - last.x, y: at.y - last.y }), items, anim, held: Held(at) })
			_ => focus
		}

	released : Focus -> Focus
	released = |focus|
		match focus {
			Asset(s) => Asset({ ..s, held: Free })
			other => other
		}

	zoomed : Focus, F32 -> Focus
	zoomed = |focus, steps|
		match focus {
			Asset(s) => Asset({ ..s, eye: s.eye.zoom(steps) })
			other => other
		}

	is_drawn : Focus -> Bool
	is_drawn = |focus|
		match focus {
			Says(_) => False
			_ => True
		}

	## The library with no pack, for the same buffers.
	emptied : Scene -> Library
	emptied = |s|
		match s.gpu {
			On(on) => Library.restart(s.library, on.room).builtin(Models.built_in({}))
			_ => empty(room)
		}

	## The models of the packs that are loaded.
	known : Scene -> Shown.Known
	known = |{ library, .. }|
		|number|
			match library.bounds({ id: number }) {
				Ok({ radius, .. }) if library.row_of(number) != 0 => Loaded(
					{
						radius
					},
				)
				_ => NotLoaded
			}

	new : {} -> Scene
	new = |{}| {
		gpu: Loading,
		stage: Stage.new(picture),
		models: Models.new(1024),
		library: empty(room),
	}

	## The task that makes the GPU objects for the canvas.
	open! : Io({}), Writer(Scene) => Try({}, [Canceled])
	open! = |io, scene|
		match load!(io) {
			Ok(on) => {
				scene.write!(|s| { ..s, gpu: On({ handles: on.handles, config: on.config, room: on.room }), stage: Stage.new(on.config).install(on.parts), library: empty(on.room) })
				Ok({})
			}
			Err(Canceled) => Err(Canceled)
			Err(e) => {
				scene.write!(|s| { ..s, gpu: NoGpu(GpuDevice.message(e)) })
				Ok({})
			}
		}

	## `anim` moves the first item.
	draw : Scene, Stage.Light, Camera.Camera, List(Scene.Item), [Still, Plays(Anim)], Frame.Input -> Scene
	draw = |{ gpu, stage, models, library }, light, camera, items, anim, input| {
		begun = stage.turn().begin(Deep(camera), RoccoFrame.size(input)).light(light).light(sky)
		match gpu {
			On(parts) => {
				empty_frame = models.begin(library, begun.eye_of())
				all = match (anim, items) {
					(Plays(a), [first, .. as rest]) => rest.fold(empty_frame.actor(first.look, a.shown(1), first.at).0, |m, item| m.one(item.look, item.at))
					_ => items.fold(empty_frame, |m, item| m.one(item.look, item.at))
				}
				(drawn, done) = all.draw(begun, parts.handles)
				{ gpu: On(parts), stage: done.finish(), models: drawn, library }
			}
			other => { gpu: other, stage: begun.finish(), models, library }
		}
	}
}

# The bit of `Frame.Out.changed` for all that has no label.
anything : U64
anything = 0x8000_0000_0000_0000

load! : Io({}) => Try({ handles : Models.Handles, config : Stage.Config, room : Library.Config, parts : Stage.Parts }, GpuDevice.Error)
load! = |io| {
	screen = RoccoGpu.open!(io, Scene.canvas)?
	{ config, parts } = RoccoGpu.stage!(screen, picture)?
	variant = if (config.caps.bc) Bc else if (config.caps.astc) Astc else Plain
	fitted = { ..room, variant }
	handles = RoccoGpu.models!(screen, config, parts, fitted)?
	Ok({ handles, config, room: fitted, parts })
}

empty : Library.Config -> Library
empty = |config| Library.new(config).builtin(Models.built_in({}))

# One pass, so that the panel costs little beside the text editor.
picture : Stage.Config
picture = { ..Stage.light_solid, clear: { r: 0.62, g: 0.72, b: 0.82, a: 1 } }

room : Library.Config
room = Library.defaults

sun : Stage.Light
sun = Sun({ toward: { x: 0.45, y: 0.8, z: -0.4 }, colour: { x: 2.1, y: 2, z: 1.8 }, casts: True })

# For an asset, which the camera sees from the other side.
front_sun : Stage.Light
front_sun = Sun({ toward: { x: -0.45, y: 0.8, z: 0.4 }, colour: { x: 2.1, y: 2, z: 1.8 }, casts: True })

sky : Stage.Light
sky = Ambient({ up: { x: 0.5, y: 0.56, z: 0.65 }, down: { x: 0.28, y: 0.26, z: 0.24 } })
