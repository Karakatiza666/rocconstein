app [Model, main] {
	areas: "../../packages/areas/main.roc",
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	input: "../../packages/input/main.roc",
	live: "../../.tmp/roc-boink/packages/live/main.roc",
	math: "../../packages/math/main.roc",
	mobile: "../../.tmp/roc-boink/packages/mobile/main.roc",
	navgrid: "../../packages/navgrid/main.roc",
	particles: "../../packages/particles/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/android/main.roc",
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
import core.Template
import core.View
import rocco.Kit
import rocco.RoccoFrame
import Banners
import Phone
import Realm

# The war on Android. The page is Phone.boink.
Model : Phone.Model

loop : Frame.Loop(Model)
loop = Kit.loop(Banners.on_phone(Realm.spec(Phone.setup_of(""))), "kit", Phone.kit_of)

main = App.{ init!, view, ops, game: loop }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Phone.init!(args, ctx)

view : View(Model)
view = Phone.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Phone.ops
