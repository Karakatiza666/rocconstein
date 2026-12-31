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
}

import assets.Look
import core.App
import core.Ctx
import Shapes
import assets.Look
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, text_of]
import input.Actions
import input.Bindings
import math.Camera
import rb.Game
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import stage.Stage

# A still scene for web.mjs: a leaf, a candle and a ball of skin with the sun behind them and to the right. The
# flag `solid` takes a picture without `through`.
Model : { kit : Kit(W, Act, Ev, Cue) }

W : {}

Act := [Nothing].{
	index : Act -> U64
	index = |_| 0
}

Ev : []

Cue : []

spec : Kit.Spec(W, Act, Ev, Cue)
spec = { canvas: "scene", picture: { ..Stage.solid, through: Stage.light_through }, keys: Bindings.new([("nothing", Act.Nothing)], []), game, start: |_| {}, show, models: Kit.draw_models, packs: Kit.packs([Shapes.pack]) }

game : Game.Spec(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
game = { step_ns: 16666667, max_steps: 4, events: 8, cues: { room: 8, window: 0 }, stores: [], phases: [], merge: |a, _| a, huds: [] }

show : W, Show -> Show
show = |_, s|
	s.eye(Deep(Camera.look_at({ x: 0, y: 1.1, z: -4.4 }, { x: 0, y: 0.85, z: 0 })))
		.light(Sun({ toward: { x: -0.7, y: 0.25, z: 0.67 }, colour: { x: 3, y: 2.9, z: 2.7 }, casts: True }))
		.light(Ambient({ up: { x: 0.1, y: 0.11, z: 0.13 }, down: { x: 0.05, y: 0.05, z: 0.05 } }))
		.model(Look.box(20, 0.1, 20, 0xFF60_6060), at(0, -0.1, 0))
		.model(Look.model(Shapes.leaf), at(-1.4, 0.9, 0))
		.model(Look.model(Shapes.wax), at(0, 0.7, 0))
		.model(Look.model(Shapes.skin), at(1.4, 0.85, 0))

at : F32, F32, F32 -> { x : F32, y : F32, z : F32, qx : F32, qy : F32, qz : F32, qw : F32 }
at = |x, y, z| { x, y, z, qx: 0, qy: 0, qz: 0, qw: 1 }

kit : Lens(Model, Kit(W, Act, Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| { kit: Kit.start!(ctx, if (flags == "solid") { ..spec, picture: Stage.solid } else spec, kit) }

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
