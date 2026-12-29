app [Model, main] {
	assets: "../../../packages/assets/main.roc",
	core: "../../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../../packages/phys-cpu/main.roc",
	draw: "../../../packages/draw/main.roc",
	game: "../../../packages/game/main.roc",
	html: "../../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../../packages/input/main.roc",
	math: "../../../packages/math/main.roc",
	pf: platform "../../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../../packages/phys/main.roc",
	rb: "../../../packages/core/main.roc",
	rocco: "../../../.tmp/rocco/main.roc",
	scene: "../../../packages/scene/main.roc",
	sound: "../../../packages/sound/main.roc",
	stage: "../../../packages/stage/main.roc",
	text: "../../../packages/text/main.roc",
}

import Labels
import Signals
import assets.Look
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import draw.Models
import draw.Pen
import html.Html exposing [attr, el, text_of]
import input.Actions
import math.Camera
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import stage.Stage
import text.Book

# A scene for web.mjs: two names at the same depth, one of them with a wall before it, a walker
# with a name, and large words on the screen.

Walker := { x : F32, way : F32 }.{
	alive : Walker -> Bool
	alive = |_| True

	pose3 : Walker -> Store.Pose3
	pose3 = |w| { x: w.x, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }

	look : Walker -> Look
	# Thin, so that its middle on the screen does not move with the sides that show.
	look = |_| Look.box(0.2, 0.6, 0.01, 0xFF00_00FF)

	draw3 : Walker, Pen, Store.Pose3 -> Pen
	draw3 = |_, pen, at| pen.text(latin, name_style, { x: at.x, y: 1.1, z: at.z })

	step : Walker, Game.Ctx(i) -> Walker
	step = |w, c| {
		x = w.x + w.way * c.dt
		{ x, way: if (x > 0.4) -0.9 else if (x < -0.4) 0.9 else w.way }
	}
}

W : { walkers : Store(Walker) }

walkers : Game.Lens(W, Store(Walker), b, c)
walkers = |w, b, f| {
	(a, c) = f(w.walkers, b)
	({ ..w, walkers: a }, c)
}

game : Game.Spec(W, Actions(Signals.Act), Signals.Ev, Signals.Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 4,
	cues: { room: 4, window: 0 },
	stores: [Game.store3("walkers", walkers)],
	phases: [Game.each("walkers", walkers, Walker.step)],
	huds: [],
	merge: Actions.merge,
}

spec : Kit.Spec(W, Signals.Act, Signals.Ev, Signals.Cue)
spec = { canvas: "walls", picture: { ..Stage.solid, clear: { r: 0.05, g: 0.05, b: 0.05, a: 1 } }, keys: Signals.keys, game, start: |_| { walkers: Store.with_capacity3(1).spawn3({ x: 0, way: 0.9 }).0 }, show, models: Kit.draw_models, words: book }

# The book of the town, with an ink that has no largest size.
book : Book.Spec
book = { ..Labels.book, inks: Labels.book.inks.append({ name: "large", font: "body", outline: 0, outline_colour: 0, soft: 0, min_px: 0, max_px: 0 }) }

show : W, Show -> Show
show = |w, s|
	s.eye(Deep(Camera.look_at({ x: 0, y: 2, z: -8 }, { x: 0, y: 1.5, z: 0 })))
		.light(Sun({ toward: { x: 0.5, y: 0.8, z: -0.45 }, colour: { x: 1, y: 1, z: 1 }, casts: False }))
		.light(Ambient({ up: { x: 0.5, y: 0.5, z: 0.5 }, down: { x: 0.5, y: 0.5, z: 0.5 } }))
		.model(Look.box(1.6, 1.5, 0.05, 0xFF30_6030), { x: 3.2, y: 1.5, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 })
		.models(w.walkers)
		.labels(Show.near_labels, w.walkers)
		.paint(Blend(0), 0.U64, static_names)
		.hud(0, words)

static_names : Pen, U64 -> Pen
static_names = |pen, _| {
	behind = pen.text(latin, name_style, { x: 3.2, y: 2.3, z: 1 })
	behind.text(latin, name_style, { x: -3.2, y: 2.3, z: 1 })
}

# Words of the three scripts at 32 CSS pixels, one under the other, above the scene.
words : Pen, U64 -> Pen
words = |pen, _| {
	style = { ink: Book.ink(book, "large"), size: 32, unit: Px, colour: 0xFFFF_FFFF, align: Start }
	pen.text(latin, style, { x: 20, y: 40, z: 0 })
		.text(Book.word(Labels.book, "Walter Watson"), style, { x: 20, y: 80, z: 0 })
		.text(Book.word(Labels.book, "سارة"), style, { x: 20, y: 120, z: 0 })
		.text(Book.word(Labels.book, "अनया"), style, { x: 20, y: 160, z: 0 })
}

latin : Book.Word
latin = Book.word(Labels.book, "AVATAR Tova")

name_style : Pen.Style
name_style = { ..Labels.white, size: 0.35 }

Model : { kit : Kit(W, Signals.Act, Signals.Ev, Signals.Cue) }

kit : Lens(Model, Kit(W, Signals.Act, Signals.Ev, Signals.Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, spec, kit) }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "walls"), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block")], []),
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
