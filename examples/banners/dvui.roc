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
	pf: platform "../../.tmp/roc-boink/platforms/dvui/main.roc",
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
import core.View
import pf.Args
import rocco.Kit
import Act
import Battle
import Cue
import Menu
import Realm
import War
import Window

# The war in a window of DVUI. It opens with the menu, or at once with the level in the first argument: "easy", "normal" or "hard".
Model : Window.Model

main = App.{ init!, view, game, keep }

spec : War.Setup -> Kit.Spec(Realm.W, Act, Battle.Ev, Cue)
spec = Realm.spec

game : Frame.Loop(Model)
game = Kit.loop(spec(setup_of("")), "kit", Window.kit)

keep : Ctx.Keep(Model)
keep = Kit.keep(spec(setup_of("")), Window.kit)

init! : Str, Ctx(Model) => Model
init! = |args, ctx|
	match Args.first_or(args, "") {
		"" => Window.init!(Menu.show_of(Menu.first), Menu.first, ctx)
		level => Window.init!(setup_of(level), Menu.closed, ctx)
	}

setup_of : Str -> War.Setup
setup_of = |level| { seed: 1, levels: [Person, if (level == "easy") Easy else if (level == "hard") Hard else Normal], swap: False }

view : View(Model)
view = Window.view
