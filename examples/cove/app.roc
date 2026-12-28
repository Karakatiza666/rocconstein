app [Model, main] {
	anim: "../../packages/anim/main.roc",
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
	sound: "../../packages/sound/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import Cove
import Signals
import World
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_pointer_down, text, text_of]
import rocco.Kit

# The game of Cove.roc on a page. The flag `light` takes the picture for phones.
Model : { kit : Kit(World.W, Signals.Act, Signals.Ev, Signals.Cue) }

kit : Lens(Model, Kit(World.W, Signals.Act, Signals.Ev, Signals.Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Cove.spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| { kit: Kit.start!(ctx, if (flags == "light") { ..Cove.spec, picture: Cove.light_picture } else Cove.spec, kit) }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "cove"), attr("tabindex", "0"), on_pointer_down({ capture: False, lock: True, samples: False }, |_, m| m), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block")], []),
			el("p", [], [text("WASD: run, Shift: walk, Space: jump, F or a click: sword. A click holds the mouse, Escape gives it back")]),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| status(m.kit)))]),
			el("p", [attr("id", "loot")], [Html.scope("kit.game.user.loot", text_of(|m| "coins ${m.kit.game.user.loot.to_str()}"))]),
		],
	)

status : Kit(w, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault != "") k.fault else "ready"
		Failed(why) => "failed: ${why}"
	}
