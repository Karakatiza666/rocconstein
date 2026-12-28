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

import Town
import Signals
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_pointer_down, text, text_of]
import rocco.Kit

# The town of Town.roc on a page.
Model : { kit : Kit(Town.W, Signals.Act, Signals.Ev, Signals.Cue) }

kit : Lens(Model, Kit(Town.W, Signals.Act, Signals.Ev, Signals.Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Town.spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, Town.spec, kit) }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "town"), attr("tabindex", "0"), on_pointer_down({ capture: False, lock: True, samples: False }, |_, m| m), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block")], []),
			el("p", [], [text("WASD: walk, arrows or the mouse: look. A click holds the mouse, Escape gives it back")]),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| status(m.kit)))]),
			el("p", [attr("id", "halts")], [Html.scope("kit.game.user.halts", text_of(|m| "halted ${m.kit.game.user.halts.to_str()} times"))]),
		],
	)

status : Kit(w, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault != "") k.fault else "ready"
		Failed(why) => "failed: ${why}"
	}
