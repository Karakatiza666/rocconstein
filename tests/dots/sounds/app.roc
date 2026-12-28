app [Model, main] {
	assets: "../../../packages/assets/main.roc",
	core: "../../../.tmp/roc-boink/packages/core/main.roc",
	html: "../../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../../packages/input/main.roc",
	pf: platform "../../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../../packages/core/main.roc",
	rocco: "../../../.tmp/rocco/main.roc",
	sound: "../../../packages/sound/main.roc",
	stage: "../../../packages/stage/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, text_of]
import input.Actions
import input.Bindings
import rb.Game
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import sound.Sound
import sound.Speakers
import stage.Stage
import Art

# The step says when a sound plays, for tests/dots/sounds.mjs: the low click in each 24th step, and
# the high one 7 steps after it.
Act := [Nothing].{
	index : Act -> U64
	index = |_| 0
}

In : Actions(Act)

Cue := [Low, High].{
	index : Cue -> U64
	index = |c|
		match c {
			Low => 0
			High => 1
		}

	sound : Cue -> Speakers.Say
	sound = |c|
		match c {
			Low => Say(Sound.of(Art.low), Here)
			High => Say(Sound.of(Art.high), Here)
		}
}

Model : { kit : Kit({}, Act, {}, Cue) }

kit : Lens(Model, Kit({}, Act, {}, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, spec, kit) }

spec : Kit.Spec({}, Act, {}, Cue)
spec = { canvas: "board", picture: Stage.flat, keys, game, start: |_| {}, show: |_, s| s, packs: Kit.packs([Art.pack]), sounds: Speakers.take }

keys : Bindings(Act)
keys = Bindings.new([("nothing", Nothing)], [{ name: "none", modal: False, bindings: [] }])

game : Game.Spec({}, In, {}, Cue, RoccoFrame.Lent)
game = { step_ns: 16666667, max_steps: 4, events: 1, cues: { room: 16, window: 0 }, stores: [], phases: [Game.run("clicks", clicks)], huds: [], merge: Actions.merge }

clicks : Game.World({}, {}, Cue), Game.Ctx(In) -> Game.World({}, {}, Cue)
clicks = |g, c|
	match c.tick % 24 {
		0 => g.cue(0, Low)
		7 => g.cue(0, High)
		_ => g
	}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("style", "width: 320px; height: 200px; display: block")], []),
			el("p", [attr("id", "status")], [Html.scope("kit.status", text_of(|m| match m.kit.status {
				Loading(_) => "loading"
				Ready => "ready"
				Failed(why) => "failed: ${why}"
			}))]),
		],
	)
