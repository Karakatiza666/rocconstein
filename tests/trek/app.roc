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
	stage: "../../packages/stage/main.roc",
	stream: "../../packages/stream/main.roc",
	terrain: "../../packages/terrain/main.roc",
	text: "../../packages/text/main.roc",
}

import Signals
import Trek
import World
import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, text, text_of]
import input.Actions
import math.Math
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame

# The game of examples/trek with a pilot in the place of the player: it runs along a wide bend, by
# the number of the step only. No step runs after the last one, which the flags give. The page
# shows the hash of the world there. run.sh copies this file beside the modules of the game.
Model : { kit : Kit(World.W, Signals.Act, Signals.Ev, Signals.Cue) }

kit : Lens(Model, Kit(World.W, Signals.Act, Signals.Ev, Signals.Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

spec : Kit.Spec(World.W, Signals.Act, Signals.Ev, Signals.Cue)
spec = { ..Trek.spec, game: { ..Trek.game, huds: [shown], phases: Trek.game.phases.take_first(behind_look).append(pilot).concat(Trek.game.phases.drop_first(behind_look)) } }

# The entries up to "look", which writes the stick that the pilot replaces: the cells, the ground,
# the contacts, and one for each of the two stores.
behind_look : U64
behind_look = 6

pilot : Game.Phase(World.W, Actions(Signals.Act), Signals.Ev, Signals.Cue, RoccoFrame.Lent)
pilot = Game.custom({
	name: "pilot",
	turn: |w, x| (w, x),
	ready: |w, x, tick| (w, x, tick <= last_step),
	run: |g, x, c| (g.edit(|w| { ..w, yaw: 0.9 * Math.sin(c.tick.to_f32() * 0.0007), pitch: -0.2, stick: { x: 0, y: if (c.tick == last_step) 0 else 1 } }), x),
})

# The text of the page changes with this number: at each metre, and at the last step, in which the
# stick is let go. So the page ends with the hash of the last step.
shown : Game.Hud(World.W)
shown = Game.hud("metres", |w| if (w.stick.y == 0) 1_000_000 else w.metres.floor_to_u64_try() ?? 0)

last_step : U64
last_step = 25200

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop, services: [Trek.maker] }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| { kit: Kit.start!(ctx, if (flags == "light") { ..spec, picture: Trek.light_picture } else spec, kit) }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "trek"), attr("tabindex", "0"), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block")], []),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| status(m.kit)))]),
			el("p", [attr("id", "state")], [Html.scope("kit.game.user.metres", text_of(|m| state(m.kit)))]),
		],
	)

status : Kit(w, a, ev, c) -> Str
status = |k|
	match k.status {
		Loading(_) => "loading"
		Ready => if (k.fault != "") k.fault else "ready"
		Failed(why) => "failed: ${why}"
	}

# The step, the metres, the crates and the hash of all bodies.
state : Kit(World.W, Signals.Act, Signals.Ev, Signals.Cue) -> Str
state = |k| {
	w = k.game.user
	hash = w.sim.fold_bodies(0xCBF2_9CE4_8422_2325.U64, |h, _, p| mixed(mixed(mixed(mixed(mixed(mixed(mixed(h, p.x), p.y), p.z), p.qx), p.qy), p.qz), p.qw))
	"${Game.tick(k.game).to_str()} ${w.metres.to_str()} ${w.crates.len().to_str()} ${w.ground.count().to_str()} ${hash.to_str()}"
}

# FNV-1a over the bits. The numbers are not put in a list, because the page runs this in a turn.
mixed : U64, F32 -> U64
mixed = |h, v| h.bitwise_xor(v.to_bits().to_u64()).times_wrap(0x100_0000_01B3)
