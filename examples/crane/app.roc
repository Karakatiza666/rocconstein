app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	scene: "../../packages/scene/main.roc",
	stage: "../../packages/stage/main.roc",
}

import Machines
import Yard
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_pointer_down, text, text_of]
import rocco.Kit

# The yard of Yard.roc on a page.
Model : { kit : Kit(Yard.W, Yard.Act, {}, Yard.Cue) }

kit : Lens(Model, Kit(Yard.W, Yard.Act, {}, Yard.Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Yard.rules, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, Yard.rules, kit) }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "yard"), attr("tabindex", "0"), on_pointer_down({ capture: False, lock: True, samples: False }, |_, m| m), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block")], []),
			el("p", [], [text("WASD: walk, Space: jump. Arrows: turn the crane and tip its boom, E and Q: platform up and down. A click holds the mouse, Escape gives it back")]),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| if (m.kit.status == Ready) "ready" else m.kit.fault))]),
			el("p", [attr("id", "where")], [Html.scope("kit", text_of(places))]),
		],
	)

# The place of the walker and of the platform in cm, for tests/crane.
places : Model -> Str
places = |{ kit: { game: { user, .. }, .. }, .. }| {
	at = Machines.crane.pose(user.crane, Machines.platform)
	cm = |x| (x * 100).to_i32_wrap().to_str()
	"walker ${cm(user.at.x)} ${cm(user.at.y)} ${cm(user.at.z)} platform ${cm(at.x)} ${cm(at.y)} ${cm(at.z)}"
}
