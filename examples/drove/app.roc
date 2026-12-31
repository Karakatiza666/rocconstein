app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	flocks: "flocks/main.roc",
	game: "../../packages/game/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
	stream: "../../packages/stream/main.roc",
	terrain: "../../packages/terrain/main.roc",
	troops: "../../packages/troops/main.roc",
}

import Pasture
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, on_pointer_down, text, text_of]
import rocco.Kit

# The flocks of Pasture.roc on a page. The flags are for tests: the number of the interruption that comes first, the
# steps that run before the first picture, and the place and the distance of the camera, as in "3 1600 191 260 90".

Model : { kit : Kit(Pasture.W, Pasture.Act, {}, [Nothing]) }

kit : Lens(Model, Kit(Pasture.W, Pasture.Act, {}, [Nothing]))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Pasture.spec, "kit", kit)

main = App.{ init!, view, game: loop, services: [Pasture.maker] }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| {
	at = start_of(flags)
	{ kit: Kit.start!(ctx, { ..Pasture.spec, start: |_| Pasture.start(at) }, kit) }
}

start_of : Str -> Pasture.Start
start_of = |flags| {
	words = flags.split_on(" ")
	number = |i, other| U64.from_str(words.get(i) ?? "") ?? other
	usual = Pasture.usual
	place = |i, other| number(i, other.floor_to_u64_try() ?? 0).to_f32()
	{ kind: number(0, 0) % 7, skip: number(1, 0), eye: { x: place(2, usual.eye.x), z: place(3, usual.eye.z), far: place(4, usual.eye.far) } }
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "drove"), attr("tabindex", "0"), on_pointer_down({ capture: True, lock: False, samples: False }, |_, m| m), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block; touch-action: none")], []),
			el("p", [], [text("1: all cross the ridge. 2: a wolf. 3: thunder. 4: rocks close the pass. 5: the bridge. 6: snow. 7: all change their goals. P: the script plays")]),
			el("p", [], [text("Hold the left button: the dog. Right button: choose a flock, then send it. W A S D, Q, E and the wheel move the camera")]),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| status(m.kit)))]),
		],
	)

status : Kit(Pasture.W, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault != "") k.fault else "ready: ${Pasture.report(Kit.world(k))}"
		Failed(why) => "failed: ${why}"
	}
