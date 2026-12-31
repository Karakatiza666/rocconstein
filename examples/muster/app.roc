app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
	troops: "../../packages/troops/main.roc",
}

import Field
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, text, text_of]
import rocco.Kit
import stage.Stage

# The battle of Field.roc on a page. The flags are the number of the men, the number of the bodies and the camera
# (near, middle, far or above), as in "10000 6000 far". The word `solid` takes the picture for large models near the
# camera, `light` the one for phones, and `once` one sample for each pixel.

Model : { kit : Kit(Field.W, Field.Act, {}, [Nothing]) }

kit : Lens(Model, Kit(Field.W, Field.Act, {}, [Nothing]))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Field.spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| {
	size = size_of(flags)
	like = |c| { ..Field.spec.picture, picture: c.picture, samples: c.samples, shadows: c.shadows }
	full = if (flags.contains("light")) like(Stage.light_solid) else if (flags.contains("solid")) like(Stage.solid) else Field.spec.picture
	picture = if (flags.contains("once")) { ..full, samples: 1 } else full
	{ kit: Kit.start!(ctx, { ..Field.spec, picture, start: |_| Field.start(size) }, kit) }
}

size_of : Str -> Field.Size
size_of = |flags| {
	words = flags.split_on(" ")
	number = |i, other| U32.from_str(words.get(i) ?? "") ?? other
	eye = if (flags.contains("near")) Field.near else if (flags.contains("far")) Field.far else if (flags.contains("above")) Field.above else Field.middle
	{ men: number(0, 10000), bodies: number(1, 6000), eye }
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "muster"), attr("tabindex", "0"), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block")], []),
			el("p", [], [text("1, 2 and 3 choose the camera.")]),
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
