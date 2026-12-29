app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	input: "../../packages/input/main.roc",
	mobile: "../../.tmp/roc-boink/packages/mobile/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/android/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	sound: "../../packages/sound/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.Template
import core.View
import rocco.Kit
import Dots
import Phone

# The game on Android. The page is Phone.boink, and the game is the one of app.roc.
Model : Phone.Model

kit : Lens(Model, Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue))
kit = Phone.whole

loop : Frame.Loop(Model)
loop = Kit.loop(Dots.spec, "kit", kit)

main = App.{ init!, view, ops, game: loop }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Phone.init!(args, ctx)

view : View(Model)
view = Phone.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Phone.ops
