app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	mobile: "../../.tmp/roc-boink/packages/mobile/main.roc",
	net: "../../packages/net/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/android/main.roc",
	phys: "../../packages/phys/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	round: "round/main.roc",
	snapshots: "../../packages/snapshots/main.roc",
	sound: "../../packages/sound/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Template
import core.View
import pf.WebSocket
import rocco.Kit
import Hunt
import Phone

# The match of prop hunt on Android. The page is Phone.boink. The start argument is the address of the relay.
Model : Phone.Model

main = App.{ init!, view, ops, game }

game : Frame.Loop(Model)
game = Kit.loop(Hunt.spec, "kit", Phone.kit_of)

init! : Str, Ctx(Model) => Model
init! = |args, ctx| {
	Kit.online!(ctx, Hunt.spec, Phone.kit_of, { url: |m| m.relay, open!: |io, url| WebSocket.connect!(io, { url: url }) })
	Phone.init!(args, ctx)
}

view : View(Model)
view = Phone.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Phone.ops
