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
	save: "../../packages/save/main.roc",
	scene: "../../packages/scene/main.roc",
	sound: "../../packages/sound/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import Cove
import CoveSave
import Signals
import World
import core.App
import core.Ctx
import core.Frame
import core.Io
import core.Lens
import core.Saves
import core.View
import html.Html exposing [attr, el, on_click_with, on_pointer_down, text, text_of]
import rocco.Kit
import rocco.RoccoFrame

# The game of Cove.roc with a save and a load. The buttons write the save `cove` to the storage
# of the browser and read it again. A write is spread over frames. `#note` says what the last one
# did, and after a load it holds the state of the player and the things as bits, which `#saved` holds
# for the save, for the test.
Model : CoveSave.Model

kit : Lens(Model, Kit(World.W, Signals.Act, Signals.Ev, Signals.Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

whole : Lens(Model, Model)
whole = Lens.new(|m| m, |m, f| f(m))

loop : Frame.Loop(Model)
loop = Frame.loop(RoccoFrame.spec(Cove.spec.canvas, "kit", Cove.spec.game), whole, CoveSave.turn, |m| Kit.out(m.kit))

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, Cove.spec, kit), file: Idle, note: "", saved: "" }

save! : Io(Model) => Try({}, [Canceled])
save! = |io| {
	ready = io.read!(|m| m.kit.status == Ready and CoveSave.whole(Kit.world(m.kit)))
	if !ready {
		io.write!(|m| { ..m, note: "the game is not ready to save" })
		return Ok({})
	}
	io.write!(|m| { ..m, file: Wanted, note: "saving" })
	bytes = written!(io)?
	note = match Kit.save!(io.focus(kit), "cove", bytes.0) {
		Ok({}) => "saved ${bytes.0.len().to_str()} bytes"
		Err(e) => Saves.message(e)
	}
	io.write!(|m| { ..m, note, saved: bytes.1 })
	Ok({})
}

# The file that the frames wrote. A frame does not wake `when!`, so the task looks each 16 ms.
written! : Io(Model) => Try((List(U8), Str), [Canceled])
written! = |io|
	match io.read!(|m| m.file) {
		Written(bytes, seen) => {
			io.write!(|m| { ..m, file: Idle })
			Ok((bytes, seen))
		}
		_ => {
			io.sleep!(16)?
			written!(io)
		}
	}

load! : Io(Model) => Try({}, [Canceled])
load! = |io| {
	if io.read!(|m| m.kit.status != Ready) {
		io.write!(|m| { ..m, note: "the game is not ready to load" })
		return Ok({})
	}
	match Saves.read!(io, "cove") {
		Ok(bytes) => io.write!(|m| loaded(m, bytes))
		Err(e) => io.write!(|m| { ..m, note: Saves.message(e) })
	}
	Ok({})
}

loaded : Model, List(U8) -> Model
loaded = |m, bytes|
	match Kit.reload(m.kit, Cove.spec, |game| CoveSave.load(game, bytes)) {
		Ok(k) => { ..m, kit: k, file: Idle, note: "loaded ${CoveSave.line(Kit.world(k))}" }
		Err(NotASave) => { ..m, note: "not a save of this game" }
		Err(Damaged(why)) => { ..m, note: "the save is damaged: ${why}" }
	}

button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
button = |label, task!|
	el(
		"button",
		[
			attr("id", label),
			on_click_with(
				|m, ctx| {
					ctx.run!(task!)
					m
				},
			),
		],
		[text(label)],
	)

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "cove"), attr("tabindex", "0"), on_pointer_down({ capture: False, lock: True, samples: False }, |_, m| m), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block")], []),
			el("p", [], [text("WASD: run, Shift: walk, Space: jump, F or a click: sword. A click holds the mouse, Escape gives it back")]),
			button("save", save!),
			button("load", load!),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| status(m.kit)))]),
			el("p", [attr("id", "note")], [text_of(|m| m.note)]),
			el("p", [attr("id", "saved")], [text_of(|m| m.saved)]),
		],
	)

status : Kit(w, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault != "") k.fault else "ready"
		Failed(why) => "failed: ${why}"
	}
