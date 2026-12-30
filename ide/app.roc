app [Model, main] {
	core: "../.tmp/roc-boink/packages/core/main.roc",
	dvui: "../.tmp/roc-boink/packages/dvui/main.roc",
	pf: platform "../.tmp/roc-boink/platforms/dvui/main.roc",
	rocl: "../.tmp/roc-boink/packages/rocl/main.roc",
	session: "session/main.roc",
}

import core.App
import core.Ctx
import core.View
import Window

# The IDE of rocconstein. The first argument is the folder of a game. README.md says how to run
# it, and what a new panel uses.
Model : Window.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Window.init!(args, ctx)

view : View(Model)
view = Window.view
