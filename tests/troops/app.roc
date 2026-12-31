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
	troops: "../../packages/troops/main.roc",
}

import Foot
import Horse
import anim.Anim
import assets.Handle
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
import troops.Fallen
import troops.Troop
import troops.Troops

# Six figures in the middle of their clips, for the pixel checks of web.mjs. The flag `actors` draws
# them with `Models.actors`, `troops` with `Troops.batch`, and `fallen` with `Troops.fallen`. The
# pictures must be equal. The word `shadows` in the flags lets the sun cast
# them, and `light` takes the picture for phones.
Model : { kit : Kit(W, Act, Ev, Cue) }

W : { men : Store(Man), fallen : Fallen, how : How, casts : Bool }

How : [Actors, Crowd, Bodies]

Man := { x : F32, z : F32, turn : (F32, F32), figure : Handle.Model, clip : Handle.Clip, at : F32 }.{
	pose3 : Man -> Store.Pose3
	pose3 = |m| { x: 8 + m.x, y: 0, z: 8 + m.z, qx: 0, qy: m.turn.0, qz: 0, qw: m.turn.1 }

	look : Man -> Look
	look = |m| Look.model(m.figure)

	anim : Man -> Anim
	# A step of no length behind it: a picture between two steps shows this time.
	anim = |m| Anim.start(m.clip).advance(m.at).advance(0)

	troop : Man -> Troop
	troop = |m| Troop.start(m.figure, m.clip, picture_time - m.at)
}

# The time of the picture in seconds. The troops get it in place of the time of the game.
picture_time : F32
picture_time = 8

# All stand in one square of the fallen, near the point (8, 8). Its middle is so near that the bodies have
# their finest level, as those of `Models.actors`.
men : List(Man)
men = [
	{ x: -2.5, z: 0, turn: (0, 1), figure: Foot.pikeman, clip: Foot.walk, at: 0.33 },
	{ x: -1.5, z: 0, turn: (0.6, 0.8), figure: Foot.musketeer, clip: Foot.aim, at: 0.21 },
	{ x: -0.5, z: 0, turn: (1, 0), figure: Foot.officer, clip: Foot.run, at: 0.17 },
	{ x: 0.5, z: 0, turn: (-0.6, 0.8), figure: Foot.drummer, clip: Foot.drum, at: 0.4 },
	{ x: 1.5, z: 0, turn: (0.28, -0.96), figure: Foot.peasant, clip: Foot.work, at: 0.52 },
	{ x: 3, z: 0, turn: (0.8, 0.6), figure: Horse.rider, clip: Horse.run, at: 0.14 },
	{ x: -1.5, z: 2.5, turn: (0.6, -0.8), figure: Foot.musketeer, clip: Foot.fall, at: 5 },
].map(|m| Man.(m))

Act := [Nothing].{
	index : Act -> U64
	index = |_| 0
}

Ev : []

Cue : []

spec : Kit.Spec(W, Act, Ev, Cue)
spec = { canvas: "troops", picture: Stage.solid, keys: Bindings.new([("nothing", Act.Nothing)], []), game, start: |_| start(Actors, True), show, models: Kit.draw_models, packs: Kit.packs([Foot.pack, Horse.pack]), troops: Kit.troops({ figures: 16, fallen: 16 }) }

game : Game.Spec(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
game = { step_ns: 16666667, max_steps: 4, events: 8, cues: { room: 8, window: 0 }, stores: [], phases: [], merge: |a, _| a, huds: [] }

start : How, Bool -> W
start = |how, casts| {
	how,
	casts,
	men: men.fold(Store.with_capacity3(16), |s, m| s.spawn3(m).0),
	fallen: men.fold(Fallen.new(16), |f, m| f.add(m.troop(), m.pose3())),
}

show : W, Show -> Show
show = |w, s| {
	seen = s
		.eye(Deep(Camera.look_at({ x: 8, y: 5, z: 2 }, { x: 8, y: 0.8, z: 8.4 })))
		.light(Sun({ toward: { x: 0.4, y: 1, z: -0.5 }, colour: { x: 2, y: 2, z: 2 }, casts: w.casts }))
		.light(Ambient({ up: { x: 0.3, y: 0.3, z: 0.3 }, down: { x: 0.3, y: 0.3, z: 0.3 } }))
		.model(Look.box(20, 0.1, 20, 0xFF30_B030), { x: 8, y: -0.1, z: 8, qx: 0, qy: 0, qz: 0, qw: 1 })
		.parts()
	still = Show.make({ ..seen, extra: seen.extra.edit(|p| { ..p, crowds: p.crowds.map(|c| c.begin(picture_time)) }) })
	match w.how {
		Actors => still.actors(w.men)
		Crowd => still.troops(w.men)
		Bodies => still.fallen(w.fallen)
	}
}

kit : Lens(Model, Kit(W, Act, Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| {
	how = if (flags.contains("troops")) Crowd else if (flags.contains("fallen")) Bodies else Actors
	asked = { ..spec, start: |_| start(how, flags.contains("shadows")) }
	{ kit: Kit.start!(ctx, if (flags.contains("light")) { ..asked, picture: Stage.light_solid } else asked, kit) }
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "troops"), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block")], []),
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
