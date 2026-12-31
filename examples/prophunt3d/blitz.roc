app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	net: "../../packages/net/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/blitz/main.roc",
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
import core.View
import html.Html exposing [attr, el]
import pf.Args
import pf.WebSocket
import rocco.Kit
import Hunt
import Page

# app.roc in a window of Blitz. The first argument is the address of the relay.
Model : Page.Model

main = App.{ init!, view, game }

game : Frame.Loop(Model)
game = Kit.loop(Hunt.spec, "kit", Page.kit)

init! : Str, Ctx(Model) => Model
init! = |args, ctx| {
	Kit.online!(ctx, Hunt.spec, Page.kit, { url: |m| m.relay, open!: |io, url| WebSocket.connect!(io, { url: url }) })
	Page.init(Kit.start!(ctx, Hunt.spec, Page.kit), Args.first_or(args, "ws://127.0.0.1:8787/relay"))
}

view : View(Model)
view = el("main", [], [Html.title(|_| "Prop hunt"), el("canvas", [attr("data-gpu", "hunt"), attr("tabindex", "0"), Html.on_pointer_down({ capture: False, lock: True, samples: False }, |_, m| m)], []), Page.view])
