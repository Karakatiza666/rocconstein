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
import rocco.Kit
import Act
import Battle
import Cue
import Page
import Realm

# The war in the browser. The page is Page.boink, and its flags choose the computer: "easy", "hard", "watch".
Model : Page.Model

spec : Kit.Spec(Realm.W, Act, Battle.Ev, Cue)
spec = Realm.spec(Page.setup_of(""))

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", Page.kit_of)

keep : Ctx.Keep(Model)
keep = Kit.keep(spec, Page.kit_of)

main = App.{ init!: Page.init!, view: Page.view, ops: Page.ops, game: loop, keep }
