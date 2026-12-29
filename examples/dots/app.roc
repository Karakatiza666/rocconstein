app [Model, main] {
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	sound: "../../packages/sound/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, attr_of, class_of, el, on_click_with, show, text, text_of]
import rocco.Kit
import Dots
import Words

Model : { kit : Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue) }

kit : Lens(Model, Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue))
kit = Lens.new(|m| m.kit, |m, f| { kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(Dots.spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| {
	ctx.latest!("words", |io| translate!(io, English))
	{ kit: Kit.start!(ctx, Dots.spec, kit) }
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			Html.title(|_| "Dots"),
			el("canvas", [attr("data-gpu", "dots"), attr("tabindex", "0")], []),
			Html.scope("kit", el("div", [class_of(|m| if (Dots.menu_open(m.kit)) "menu open" else "menu")], [show(|m| Dots.menu_open(m.kit), menu)])),
		],
	)

menu : View(Model)
menu =
	el(
		"nav",
		[],
		[
			el("h1", [], [text_of(|m| if (m.kit.paused) said(m, "paused") else if (m.kit.world().part == Over) said(m, "over") else "DOTS")]),
			el("p", [attr("id", "status")], [text_of(status)]),
			show(
				|m| m.kit.status == Ready,
				el("button", [attr("id", "play"), attr("autofocus", ""), on_click_with(tell("play"))], [text_of(|m| said(m, if (m.kit.paused) "resume" else if (m.kit.world().part == Over) "again" else "play"))]),
			),
			el("div", [], [language("en", "English", English), language("ar", "العربية", Arabic), language("hi", "हिन्दी", Hindi)]),
		],
	)

said : Model, Str -> Str
said = |m, key| m.kit.world().language.text(key)

status : Model -> Str
status = |m|
	match m.kit.status {
		Loading(_) => "…"
		Ready => m.kit.fault
		Failed(why) => why
	}

# The buttons tell the game what to do, as the keys do (`Dots.spec` has `told`).
tell : Str -> (Model, Ctx(Model) => Model)
tell = |text| |m, ctx| {
	Frame.tell!(ctx, text)
	m
}

language : Str, Str, Words.Language -> View(Model)
language = |code, name, it|
	el(
		"button",
		[attr("lang", code), attr_of("aria-pressed", |m| if (m.kit.world().language == it) "true" else "false"), on_click_with(tell(code))],
		[text(name)],
	)

# Makes the texts again when the game has another language than `shown`.
translate! : Io(Model), Words.Language => Try({}, [Canceled])
translate! = |io, shown| {
	it = io.when!(
		|m| {
			language1 = m.kit.world().language
			if (m.kit.status == Ready and language1 != shown) Ok(language1) else Err(Same)
		},
	)?
	k = io.focus(kit)
	match Kit.words!(k, Dots.spec, |key| it.text(key)) {
		Ok({}) => {}
		Err(why) => k.write!(|x| { ..x, fault: why })
	}
	translate!(io, it)
}
