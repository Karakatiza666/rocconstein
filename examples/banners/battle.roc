app [Model, main] {
	areas: "../../packages/areas/main.roc",
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	live: "../../.tmp/roc-boink/packages/live/main.roc",
	math: "../../packages/math/main.roc",
	navgrid: "../../packages/navgrid/main.roc",
	particles: "../../packages/particles/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	ranks: "../../packages/ranks/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	save: "../../packages/save/main.roc",
	scene: "../../packages/scene/main.roc",
	sound: "../../packages/sound/main.roc",
	stage: "../../packages/stage/main.roc",
	terrain: "../../packages/terrain/main.roc",
	text: "../../packages/text/main.roc",
	troops: "../../packages/troops/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import html.Html exposing [attr, el, text, text_of]
import rocco.Kit
import Act
import Banners
import Battle
import Cue
import World

# A battle with no towns on a page. The flags choose it: "stress" has 10,000 men, "skirmish" 600, and "watch" two computers.

Model : { kit : Kit(Banners.W, Act, Battle.Ev, Cue) }

kit : Lens(Model, Kit(Banners.W, Act, Battle.Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

spec : Kit.Spec(Banners.W, Act, Battle.Ev, Cue)
spec = Banners.spec(World.battle)

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

keep : Ctx.Keep(Model)
keep = Kit.keep(spec, kit)

main = App.{ init!, view, game: loop, keep }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| {
	base = if (flags.contains("stress")) World.stress else if (flags.contains("skirmish")) World.skirmish else World.battle
	setup = if (flags.contains("watch")) { ..base, players: [Computer, Computer] } else base
	{ kit: Kit.start!(ctx, Banners.spec(setup), kit) }
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el(
				"div",
				[attr("style", "position: relative")],
				[
					el("canvas", [attr("data-gpu", "banners"), attr("tabindex", "0"), attr("style", "width: 100%; aspect-ratio: 16 / 9; display: block")], []),
					el("p", [attr("id", "result"), attr("role", "status"), attr("style", "position: absolute; inset: 12% 0 auto; margin: 0; text-align: center; pointer-events: none; font: 600 2.4rem Georgia, serif; color: #fff; text-shadow: 0 2px 6px #000")], [Html.scope("kit", text_of(|m| Banners.result(Kit.world(m.kit))))]),
					el("p", [attr("id", "chosen"), attr("style", "position: absolute; inset: auto 0 2%; margin: 0; text-align: center; pointer-events: none; font: 500 1rem system-ui, sans-serif; color: #fff; text-shadow: 0 1px 3px #000")], [Html.scope("kit", text_of(|m| Banners.chosen(Kit.world(m.kit))))]),
				],
			),
			el("p", [], [text("Drag or click: select. Double click: all of a kind. Right click: go there or attack, drag it for the way they look. Z, C, V: line, column, square. X: stop. H: hold. 1 to 4: groups, with Ctrl to keep one. WASD or the edge: move. Wheel: zoom. Q, E: turn.")]),
			el("p", [attr("id", "status")], [Html.scope("kit", text_of(|m| status(m)))]),
		],
	)

status : Model -> Str
status = |m| Banners.status(m.kit)
