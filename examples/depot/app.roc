app [Model, main] {
	areas: "../../packages/areas/main.roc",
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	scene: "../../packages/scene/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import Walk
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, text, text_of]
import rocco.Kit

# The walker of Walk.roc on a page.

Model : { kit : Kit(Walk.W, Walk.Act, {}, [Nothing]) }

kit : Lens(Model, Kit(Walk.W, Walk.Act, {}, [Nothing]))
kit = Lens.new(|m| m.kit, |m, f| { kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Walk.spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| { kit: Kit.start!(ctx, Walk.spec, kit) }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "depot"), attr("tabindex", "0"), attr("style", "width: 100%; max-width: 640px; aspect-ratio: 1; display: block")], []),
			el("p", [attr("id", "hud")], [Html.scope("kit", text_of(|m| Walk.report(m.kit.game.user)))]),
			el("p", [], [text("WASD or the arrows: walk. Space: a crater ahead. The red floor opens the door of the hall.")]),
		],
	)
