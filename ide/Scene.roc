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
import world.Panel

## The picture of the world on the GPU: the models under a sun. World.boink draws its lines and
## labels over the picture.
Scene := {
	gpu : [Loading, On(Models.Handles), NoGpu(Str)],
	stage : Stage,
	models : Models,
	library : Library,
}.{

	Item : { look : Look, at : Store.Pose3 }

	## The world panel in the model of the window. The frame loop owns it: it draws a frame after
	## each write below `world`, and then sleeps. `has_news`: the last frame changed what the page
	## shows.
	World : { scene : Scene, panel : Panel, has_news : Bool }

	world : {} -> World
	world = |{}| { scene: Scene.new({}), panel: Panel.new({}), has_news: False }

	## The name of the canvas.
	canvas : Str
	canvas = "world"

	spec : Frame.Spec
	spec = { surface: Scene.canvas, at: "world", labels: [], ui_every_ns: 0 }

	frame : World, Frame.Input -> World
	frame = |{ scene, panel, has_news: _ }, input| {
		scale = input.surface.scale.max(0.1)
		size = { width: input.surface.width.to_f32() / scale, height: input.surface.height.to_f32() / scale }
		is_resized = size != panel.size
		sized = if (is_resized) panel.resized(size) else panel
		# After a sleep the gap is long.
		next = sized.step((input.gap_ns.min(50000000).to_u32_wrap().to_f32() / 1000000000))
		{ scene: scene.draw(next.eye.camera(), next.models(), input), panel: next, has_news: is_resized or panel.is_flying() }
	}

	out : World -> Frame.Out
	out = |w| {
		commands: w.scene.stage.commands(),
		changed: if (w.has_news) anything else 0,
		run: if (w.panel.is_flying()) Continue else Idle,
		on_arrival: False,
	}

	new : {} -> Scene
	new = |{}| {
		gpu: Loading,
		stage: Stage.new(picture),
		models: Models.new(1024),
		library: Library.new(room).builtin(Models.built_in({})),
	}

	## The task that makes the GPU objects for the canvas.
	open! : Io({}), Writer(Scene) => Try({}, [Canceled])
	open! = |io, scene|
		match load!(io) {
			Ok(on) => {
				scene.write!(|s| { ..s, gpu: On(on.handles), stage: on.stage })
				Ok({})
			}
			Err(Canceled) => Err(Canceled)
			Err(e) => {
				scene.write!(|s| { ..s, gpu: NoGpu(GpuDevice.message(e)) })
				Ok({})
			}
		}

	draw : Scene, Camera.Camera, List(Scene.Item), Frame.Input -> Scene
	draw = |{ gpu, stage, models, library }, camera, items, input| {
		begun = stage.turn().begin(Deep(camera), RoccoFrame.size(input)).light(sun).light(sky)
		match gpu {
			On(handles) => {
				all = items.fold(models.begin(library, begun.eye_of()), |m, item| m.one(item.look, item.at))
				(drawn, done) = all.draw(begun, handles)
				{ gpu: On(handles), stage: done.finish(), models: drawn, library }
			}
			other => { gpu: other, stage: begun.finish(), models, library }
		}
	}
}

# The bit of `Frame.Out.changed` for all that has no label.
anything : U64
anything = 0x8000_0000_0000_0000

load! : Io({}) => Try({ handles : Models.Handles, stage : Stage }, GpuDevice.Error)
load! = |io| {
	screen = RoccoGpu.open!(io, Scene.canvas)?
	{ config, parts } = RoccoGpu.stage!(screen, picture)?
	handles = RoccoGpu.models!(screen, config, parts, room)?
	Ok({ handles, stage: Stage.new(config).install(parts) })
}

# One pass, so that the panel costs little beside the text editor.
picture : Stage.Config
picture = { ..Stage.light_solid, clear: { r: 0.62, g: 0.72, b: 0.82, a: 1 } }

# Only the built-in models.
room : Library.Config
room = { ..Library.defaults, sheets: 0 }

sun : Stage.Light
sun = Sun({ toward: { x: 0.45, y: 0.8, z: -0.4 }, colour: { x: 2.1, y: 2, z: 1.8 }, casts: True })

sky : Stage.Light
sky = Ambient({ up: { x: 0.5, y: 0.56, z: 0.65 }, down: { x: 0.28, y: 0.26, z: 0.24 } })
