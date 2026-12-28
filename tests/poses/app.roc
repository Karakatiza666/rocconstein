app [Model, main] {
	anim: "../../packages/anim/main.roc",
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

import Bars
import anim.Anim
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
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import stage.Stage

# Two stores of actors with different models and clips, for the pixel checks of web.mjs. The flag
# `one` shows both through `Show.actors`, in the one draw of `Kit`. Without it each store has a
# `Models.draw` of its own in the same turn. The flag `light` takes the picture for phones.
Model : { kit : Kit(W, Act, Ev, Cue) }

W : { lefts : Store(Left), rights : Store(Right), one_draw : Bool }

Left := { x : F32, anim : Anim }.{
	pose3 : Left -> Store.Pose3
	pose3 = |l| at(l.x, 0)

	look : Left -> Look
	look = |_| Look.model(Bars.left)

	anim : Left -> Anim
	anim = |l| l.anim
}

Right := { x : F32, anim : Anim }.{
	pose3 : Right -> Store.Pose3
	pose3 = |r| at(r.x, 0)

	look : Right -> Look
	look = |_| Look.model(Bars.right)

	anim : Right -> Anim
	anim = |r| r.anim
}

Act := [Nothing].{
	index : Act -> U64
	index = |_| 0
}

Ev : []

Cue : []

spec : Kit.Spec(W, Act, Ev, Cue)
spec = { canvas: "poses", picture: Stage.solid, keys: Bindings.new([("nothing", Act.Nothing)], []), game, start: |_| start(False), show, models: Kit.draw_models, packs: Kit.packs([Bars.pack]) }

game : Game.Spec(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
game = { step_ns: 16666667, max_steps: 4, events: 8, cues: { room: 8, window: 0 }, stores: [], phases: [], merge: |a, _| a, huds: [] }

start : Bool -> W
start = |one_draw| {
	one_draw,
	lefts: Store.with_capacity3(1).spawn3(Left.({ x: -2, anim: Anim.start(Bars.left_pose) })).0,
	rights: Store.with_capacity3(1).spawn3(Right.({ x: 2, anim: Anim.start(Bars.right_pose) })).0,
}

scene : Show -> Show
scene = |s|
	s.eye(Deep(Camera.look_at({ x: 0, y: 8, z: -9 }, { x: 0, y: 0, z: 0 })))
		.light(Sun({ toward: { x: 0, y: 1, z: 0.01 }, colour: { x: 2, y: 2, z: 2 }, casts: True }))
		.light(Ambient({ up: { x: 0.3, y: 0.3, z: 0.3 }, down: { x: 0.3, y: 0.3, z: 0.3 } }))
		.model(Look.box(20, 0.1, 20, 0xFF30_B030), at(0, -0.1))

show : W, Show -> Show
show = |w, s| if (w.one_draw) scene(s).actors(w.lefts).actors(w.rights) else two_draws(w, s)

two_draws : W, Show -> Show
two_draws = |w, s| {
	seen = scene(s).actors(w.lefts).parts()
	(drawn, stage) = seen.models.draw(seen.stage, seen.art.models())
	Show.make({ ..seen, stage, models: drawn.begin(seen.library, stage.eye_of()) }).actors(w.rights)
}

at : F32, F32 -> Store.Pose3
at = |x, y| { x, y, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }

kit : Lens(Model, Kit(W, Act, Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| {
	asked = { ..spec, start: |_| start(flags == "one") }
	{ kit: Kit.start!(ctx, if (flags == "light") { ..asked, picture: Stage.light_solid } else asked, kit) }
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "poses"), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block")], []),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| status(m.kit)))]),
		],
	)

status : Kit(w, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault != "") k.fault else "ready"
		Failed(why) => "failed: ${why}"
	}
