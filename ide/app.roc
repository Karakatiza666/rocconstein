app [Model, main] {
	anim: "../packages/anim/main.roc",
	areas: "../packages/areas/main.roc",
	assets: "../packages/assets/main.roc",
	core: "../.tmp/roc-boink/packages/core/main.roc",
	draw: "../packages/draw/main.roc",
	dvui: "../.tmp/roc-boink/packages/dvui/main.roc",
	math: "../packages/math/main.roc",
	pf: platform "../.tmp/roc-boink/platforms/dvui/main.roc",
	preview: "preview/main.roc",
	rb: "../packages/core/main.roc",
	rocco: "../.tmp/rocco/main.roc",
	rocl: "../.tmp/roc-boink/packages/rocl/main.roc",
	save: "../packages/save/main.roc",
	session: "session/main.roc",
	stage: "../packages/stage/main.roc",
	world: "world/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.View
import Scene
import Window

# The IDE of rocconstein. The first argument is the folder of a game. README.md says how to run
# it, and what a new panel uses.
Model : Window.Model

main = App.{ init!, view, game: loop }

# The picture of the world panel.
loop : Frame.Loop(Model)
loop = Frame.loop(Scene.spec, Lens.new(|m| m.world, |m, f| { ..m, world: f(m.world) }), Scene.frame, Scene.out)

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Window.init!(args, ctx)

view : View(Model)
view = Window.view
