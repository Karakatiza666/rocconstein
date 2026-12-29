app [Model, main] {
	anim: "../../packages/anim/main.roc",
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	mobile: "../../.tmp/roc-boink/packages/mobile/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/android/main.roc",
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
import Phone
import core.App
import core.Ctx
import core.Frame
import core.Template
import core.View
import rocco.Kit
import rocco.RoccoFrame

# The game on Android with a save and a load. The page is Phone.boink.
Model : Phone.Model

loop : Frame.Loop(Model)
loop = Frame.loop(RoccoFrame.spec(Cove.spec.canvas, "kit", Cove.spec.game), Phone.whole, CoveSave.turn, |m| Kit.out(m.kit))

main = App.{ init!, view, ops, game: loop }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Phone.init!(args, ctx)

view : View(Model)
view = Phone.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Phone.ops
