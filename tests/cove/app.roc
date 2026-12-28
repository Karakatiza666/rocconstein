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
import core.Lens
import core.View
import draw.Pen
import html.Html exposing [attr, el, text_of]
import input.Actions
import input.Bindings
import math.Camera
import rb.Game
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import stage.Stage
import text.Book

# A still scene for the pixel checks of web.mjs, which has the same places: a red box in the air
# above a green floor, and a grey box with a blue sprite in front, a yellow one behind, and a
# purple one behind it that is drawn over all. The flag `light` takes the picture for phones.
Model : { kit : Kit(W, Act, Ev, Cue) }

W : {}

Act := [Nothing].{
	index : Act -> U64
	index = |_| 0
}

Ev : []

Cue : []

spec : Kit.Spec(W, Act, Ev, Cue)
spec = { canvas: "scene", picture: Stage.solid, keys: Bindings.new([("nothing", Act.Nothing)], []), game, start: |_| {}, show, models: Kit.draw_models }

game : Game.Spec(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
game = { step_ns: 16666667, max_steps: 4, events: 8, cues: { room: 8, window: 0 }, stores: [], phases: [], merge: |a, _| a, huds: [] }

show : W, Show -> Show
show = |w, s|
	s.eye(Deep(Camera.look_at({ x: 0, y: 8, z: -9 }, { x: 0, y: 0, z: 0 })))
		.light(Sun({ toward: { x: 0.6, y: 0.8, z: 0 }, colour: { x: 2, y: 2, z: 2 }, casts: True }))
		.light(Ambient({ up: { x: 0.3, y: 0.3, z: 0.3 }, down: { x: 0.1, y: 0.1, z: 0.1 } }))
		.model(Look.box(20, 0.1, 20, 0xFF30_B030), at(0, -0.1, 0))
		.model(Look.box(0.7, 0.7, 0.7, 0xFF20_20D0), at(2.5, 3, 0))
		.model(Look.box(1, 1, 1, 0xFF80_8080), at(-3, 1, 0))
		.paint(Blend(1), w, |pen, _| square(square(pen, 0xFFFF_2020, at(-3, 1, -1.7)), 0xFF20_FFFF, at(-3, 0.6, 2.5)))
		.paint(Over, w, |pen, _| square(pen, 0xFFC0_20C0, at(-3, 1.6, 0.5)))

square : Pen, U32, { x : F32, y : F32, z : F32, qx : F32, qy : F32, qz : F32, qw : F32 } -> Pen
square = |pen, tint, place| pen.sprite3({ image: Book.white, w: 0.6, h: 0.6, tint }, place)

at : F32, F32, F32 -> { x : F32, y : F32, z : F32, qx : F32, qy : F32, qz : F32, qw : F32 }
at = |x, y, z| { x, y, z, qx: 0, qy: 0, qz: 0, qw: 1 }

kit : Lens(Model, Kit(W, Act, Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| { kit: Kit.start!(ctx, if (flags == "light") { ..spec, picture: Stage.light_solid } else spec, kit) }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "scene"), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block")], []),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| if (m.kit.status == Ready) "ready" else "waiting"))]),
		],
	)
