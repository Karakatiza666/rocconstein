app [Model, main] {
	areas: "../../../packages/areas/main.roc",
	assets: "../../../packages/assets/main.roc",
	core: "../../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../../packages/draw/main.roc",
	html: "../../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../../packages/input/main.roc",
	pf: platform "../../../.tmp/roc-boink/platforms/dvui/main.roc",
	rb: "../../../packages/core/main.roc",
	rocco: "../../../.tmp/rocco/main.roc",
	scene: "../../../packages/scene/main.roc",
	stage: "../../../packages/stage/main.roc",
	text: "../../../packages/text/main.roc",
}

import Road
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el]
import rocco.Kit

# The road of Road.roc in a window of DVUI.

Model : { kit : Kit(Road.W, Road.Act, {}, [Nothing]) }

kit : Lens(Model, Kit(Road.W, Road.Act, {}, [Nothing]))
kit = Lens.new(|m| m.kit, |m, f| { kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Road.spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| { kit: Kit.start!(ctx, Road.spec, kit) }

view : View(Model)
view =
	el("window", [attr("title", "Road"), attr("size", "976 360")], [el("canvas", [attr("data-gpu", "road"), attr("css", "width: 960px; height: 320px")], [])])
