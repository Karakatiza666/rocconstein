app [Model, main] {
	core: "../../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../../packages/draw/main.roc",
	html: "../../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../../packages/input/main.roc",
	pf: platform "../../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../../packages/core/main.roc",
	rocco: "../../../.tmp/rocco/main.roc",
	stage: "../../../packages/stage/main.roc",
	text: "../../../packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Io
import core.Lens
import core.View
import draw.Pen
import html.Html exposing [attr, el, on_click_run, text, text_of]
import input.Actions
import input.Bindings
import rb.Game
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import stage.Stage
import text.Book

# One text per row, in the fonts of the browser, for tests/dots/words.mjs: the first run of
# `Book.build` on the sheets of a real text engine. The button changes the texts.
Act := [Nothing].{
	index : Act -> U64
	index = |_| 0
}

In : Actions(Act)

Model : { kit : Kit({}, Act, {}, {}) }

kit : Lens(Model, Kit({}, Act, {}, {}))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(spec, "kit", kit)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| { kit: Kit.start!(ctx, spec, kit) }

spec : Kit.Spec({}, Act, {}, {})
spec = { canvas: "board", picture: Stage.flat, keys, game, start: |_| {}, show, words, text_of: first }

keys : Bindings(Act)
keys = Bindings.new([("nothing", Nothing)], [{ name: "none", modal: False, bindings: [] }])

game : Game.Spec({}, In, {}, {}, RoccoFrame.Lent)
game = { step_ns: 16666667, max_steps: 4, events: 1, cues: { room: 1, window: 0 }, stores: [], phases: [], huds: [], merge: Actions.merge }

host : Str, U32 -> Book.Font
host = |name, weight| { name, source: Host({ family: "sans-serif", weight, chars: FromWords }), px: 48, spread: 6 }

plain : Str, Str -> Book.Ink
plain = |name, font| { name, font, outline: 0, outline_colour: 0, soft: 0, min_px: 0, max_px: 0 }

row_keys : List(Str)
row_keys = ["latin", "caps", "arabic", "arabic_n", "hindi", "emoji", "cjk", "marks", "tiny", "icons"]

words : Book.Spec
words = {
	..Book.tiny,
	images: [Book.icon("a", ButtonA), Book.icon("stick", Stick)],
	fonts: [host("body", 400), host("bold", 700), { name: "tiny", source: Tiny, px: 30, spread: 6 }],
	inks: [plain("body", "body"), { ..plain("hit", "bold"), outline: 0.1, outline_colour: 0xFF00_00C0 }, plain("tiny", "tiny")],
	words: row_keys.map(|key| { key, font: if (key == "tiny") "tiny" else "body" }),
}

first : Str -> Str
first = |key|
	match key {
		"latin" => "Hamburgefonstiv, 1,234 €"
		"caps" => "AVATAR To. Ty “quoted”"
		"arabic" => "اضغط للبدء"
		"arabic_n" => "النقاط: {n} نقطة"
		"hindi" => "शुरू करने के लिए दबाएँ"
		"emoji" => "Level {n} 🚀 👩‍🚀 ❤️ 🇫🇷"
		"cjk" => "スコア：高得点 得分"
		"marks" => "Ñandú Ångström ệ ǖ"
		"tiny" => "TINY: the {a} font"
		_ => "Press {a} or move {stick}!"
	}

second : Str -> Str
second = |key| if (key == "latin") "Another language" else first(key)

show : {}, Show -> Show
show = |_, s|
	s.eye(Field({ width: 960, height: 600 })).hud(
		{},
		|pen, _| {
			var $pen = pen
			var $y = 50.F32
			for key in row_keys {
				word = Book.word(words, key)
				at = { x: 30, y: $y, z: 0 }
				lined = $pen.sprite({ image: Book.white, w: 900, h: 1, tint: 0xFF60_4030 }, { x: 480, y: $y, angle: 0 })
				$pen = if (key == "arabic_n" or key == "emoji") {
					lined.count(word, { value: 90210, decimals: 0, plus: False }, style("body", 34), at)
				} else {
					lined.text(word, style("body", 34), at)
				}
				$y = $y + 52
			}
			$pen.number({ value: 1234, decimals: 1, plus: True }, style("hit", 40), { x: 700, y: 50, z: 0 })
		},
	)

style : Str, F32 -> Pen.Style
style = |ink, size| { ink: Book.ink(words, ink), size, unit: Px, colour: 0xFFFF_FFFF, align: Start }

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("style", "width: 960px; height: 600px; display: block")], []),
			el("button", [attr("id", "second"), on_click_run(|m| m, change!)], [text("second")]),
			el("p", [attr("id", "status")], [Html.scope("kit.status", text_of(status))]),
		],
	)

change! : Io(Model) => Try({}, [Canceled])
change! = |io| {
	_ = Kit.words!(io.focus(kit), spec, second)
	Ok({})
}

status : Model -> Str
status = |m|
	match m.kit.status {
		Loading(_) => "loading"
		Ready => if (m.kit.fault == "") "ready" else m.kit.fault
		Failed(why) => "failed: ${why}"
	}
