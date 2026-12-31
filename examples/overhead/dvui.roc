app [Model, main] {
	anim: "../../packages/anim/main.roc",
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/dvui/main.roc",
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
import html.Html exposing [attr, el, text_of]
import rocco.Kit

# The camp of Camp.roc in a window of DVUI: app.roc with the platform and the view of the desktop.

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
		"window",
		[attr("title", "Camp"), attr("size", "976 700")],
		[
			el("canvas", [attr("data-gpu", "camp"), attr("css", "width: 960px; height: 600px")], []),
			el("label", [attr("id", "status")], [Html.scope("kit", text_of(|m| status(m.kit)))]),
			el("label", [attr("id", "hud")], [Html.scope("kit", text_of(|m| Camp.report(m.kit.game.user)))]),
		],
	)

status : Kit(w, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault != "") k.fault else "ready"
		Failed(why) => "failed: ${why}"
	}
