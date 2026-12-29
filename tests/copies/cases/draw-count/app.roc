app [Model, main] {
	draw: "../../../../packages/draw/main.roc",
	pf: platform "../../platform/main.roc",
	rb: "../../../../packages/core/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	stage: "../../../../packages/stage/main.roc",
	text: "../../../../packages/text/main.roc",
}

import pf.App
import draw.Draw
import draw.Pen
import rb.Store
import stage.Stage
import text.Book

# `n` sprites, then one call of `Pen.count`, as a game with one score has it. The program has no
# other call, because nightly-2026-12-16 compiles a function with one call in another way, and it
# copied the frame there. The folders draw-number, draw-text and draw-count have one call each.

Model : { rocks : Store(Rock), stage : Stage, art : Draw.Handles, n : U64 }

words : Book.Spec
words = { ..Book.tiny, words: [{ key: "gold", font: "tiny" }] }

gold : Book.Word
gold = Book.word(words, "gold")

style : Pen.Style
style = { ink: Book.ink(words, "tiny"), size: 16, unit: Px, colour: 0xFFFF_FFFF, align: Start }

at : Pen.At
at = { x: 10, y: 24, z: 0 }

Rock := { x : F32 }.{
	pose : Rock -> Store.Pose
	pose = |r| { x: r.x, y: 1, angle: 0 }

	draw : Rock, Pen, Store.Pose -> Pen
	draw = |_, pen, place| pen.sprite({ image: Book.white, w: 1, h: 2, tint: 0xFF00_FFFF }, place)
}

main : App(Model)
main = App.{ cases: 1, init, turn }

init : U64, U64 -> Model
init = |_, n| {
	text_of = |_| "Gold{n}"
	sheets = Book.jobs(words, text_of).map(
		|j| match j {
			Host(r) | Tiny(r) => Book.tiny_sheet(r).sheet
			File(f) => Book.tiny_sheet(f.request).sheet
		},
	)
	built = match Book.build(words, text_of, sheets, [], Book.no_packs) {
		Ok(b) => b
		Err(_) => {
			crash "draw: no book"
		}
	}
	art = Draw.handles(Stage.no_parts, built, { pipelines: [5, 6], buffers: [7, 8], textures: [9, 10], samplers: [11], groups: [12] })
	{ rocks: spawn(Store.with_capacity(n), n), stage: Stage.new({ ..Stage.flat, frame_bytes: 65536 + 64 * n }).install(Stage.no_parts), art, n }
}

spawn : Store(Rock), U64 -> Store(Rock)
spawn = |rocks, n| if (n == 0) rocks else spawn(rocks.spawn(Rock.{ x: n.to_f32() }).0, n - 1)

turn : Model, U64 -> Model
turn = |{ rocks, stage, art, n }, _| {
	s0 = stage.turn().begin(Field({ width: 640, height: 360 }), { width: 1280, height: 720, scale: 2 })
	s1 = Draw.batch(s0, art, Blend(1), rocks, 0.5)
	s2 = Draw.paint(s1, art, Screen, 125, mark).finish()
	stats = s2.stats()
	# The sprites and the 7 glyphs.
	if stats.bytes.to_u64() < 32 * (n + 7) or stats.dropped > 0 {
		crash "draw: the frame lacks a sprite or a glyph"
	}
	{ rocks, stage: s2, art, n }
}

mark : Pen, I64 -> Pen
mark = |pen, n| pen.count(gold, { value: n, decimals: 0, plus: Bool.False }, style, at)
