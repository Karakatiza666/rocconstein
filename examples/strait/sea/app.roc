app [Model, main] {
	areas: "../../../packages/areas/main.roc",
	assets: "../../../packages/assets/main.roc",
	coast: "../coast/main.roc",
	core: "../../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../../packages/draw/main.roc",
	game: "../../../packages/game/main.roc",
	html: "../../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../../packages/input/main.roc",
	math: "../../../packages/math/main.roc",
	navmesh: "../../../packages/navmesh/main.roc",
	pf: platform "../../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../../packages/core/main.roc",
	rocco: "../../../.tmp/rocco/main.roc",
	stage: "../../../packages/stage/main.roc",
	terrain: "../../../packages/terrain/main.roc",
}

import Sea
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_pointer_down, text, text_of]
import rocco.Kit

# The sea of Sea.roc on a page. The flags are the place that the camera looks at and its distance, as in "195 110 120".

Model : { kit : Kit(Sea.W, Sea.Act, {}, [Nothing]) }

kit : Lens(Model, Kit(Sea.W, Sea.Act, {}, [Nothing]))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Sea.spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| {
	words = flags.split_on(" ")
	number = |i, other| U32.from_str(words.get(i) ?? "").map_ok(|n| n.to_f32()) ?? other
	at = { x: number(0, Sea.usual.x), z: number(1, Sea.usual.z), far: number(2, Sea.usual.far) }
	{ kit: Kit.start!(ctx, { ..Sea.spec, start: |_| Sea.start(at) }, kit) }
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			Html.title(|_| "Strait"),
			el("canvas", [attr("data-gpu", "sea"), attr("tabindex", "0"), on_pointer_down({ capture: True, lock: False, samples: False }, |_, m| m), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block; touch-action: none")], []),
			el("p", [], [text("Drag the land, or W A S D. The wheel goes closer.")]),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| status(m.kit)))]),
		],
	)

status : Kit(Sea.W, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault != "") k.fault else "ready: ${Sea.report(Kit.world(k))}"
		Failed(why) => "failed: ${why}"
	}
