app [Model, main] {
	anim: "../../packages/anim/main.roc",
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import Camp
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, text, text_of]
import rocco.Kit

# The camp of Camp.roc on a page.

Model : { kit : Kit(Camp.W, Camp.Act, {}, [Nothing]) }

kit : Lens(Model, Kit(Camp.W, Camp.Act, {}, [Nothing]))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Camp.spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| { kit: Kit.start!(ctx, Camp.spec, kit) }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "camp"), attr("tabindex", "0"), attr("style", "width: 100%; max-width: 960px; aspect-ratio: 16 / 10; display: block")], []),
			el("button", [attr("data-control", "0")], [text("Build (B)")]),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| status(m.kit)))]),
			el("p", [attr("id", "hud")], [Html.scope("kit", text_of(|m| Camp.report(m.kit.game.user)))]),
			el("p", [], [text("Drag: select. Double click: all of a kind. Right click: go there. WASD, the arrows or the edge of the picture: move. Wheel: zoom. Q, E: turn. Touch: one finger moves, two zoom and turn, a long press starts a box.")]),
		],
	)

status : Kit(w, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault != "") k.fault else "ready"
		Failed(why) => "failed: ${why}"
	}
