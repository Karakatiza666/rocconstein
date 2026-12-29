app [Model, main] {
	assets: "../../../../packages/assets/main.roc",
	draw: "../../../../packages/draw/main.roc",
	math: "../../../../packages/math/main.roc",
	pf: platform "../../platform/main.roc",
	rb: "../../../../packages/core/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	stage: "../../../../packages/stage/main.roc",
	text: "../../../../packages/text/main.roc",
}

import pf.App
import assets.Pack
import draw.Draw
import draw.Pen
import math.Camera
import rb.Store
import stage.Stage
import text.Book

# The cases of the 2D modules of `draw`, in the order of bounds.txt.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | sprites | `batch` of `n` sprites, one half of them pixel art of a pack |
# | 1 | sprites3 | `batch3` of `n` sprites |
# | 2 | text | `n` / 5 glyphs, 2,000 of 10,000, in texts, numbers and labels |
# | 3 | labels3 | a text and a number over each of `n` entities in 3D |
# | 4 | full | `n` sprites and texts in a frame buffer that is too small |

Model : { rocks : Store(Rock), stage : Stage, art : Draw.Handles, bytes : U32, n : U64 }

words : Book.Spec
words = { ..Book.tiny, images: [Book.icon("jump", ButtonA), Book.pixels(Book.packed("hero", { id: 65536 }))], words: [{ key: "gold", font: "tiny" }, { key: "press", font: "tiny" }], labels: { count: 1, width: 64, height: 32, font: "tiny" } }

jump : Book.Image
jump = Book.image(words, "jump")

hero : Book.Image
hero = Book.image(words, "hero")

packs : Pack.Index
packs = { packs: [{ name: "p", ids: 0, needs: [], files: [{ variant: Any, path: "p", size: 1024 }], blocks: [], models: [], sounds: [], fonts: [], clips: [], data: [], images: [{ sheet: 0, layer: 0, x: 0, y: 0, width: 16, height: 16 }], sheets: [{ width: 16, height: 16, layers: 1, variants: [{ variant: Plain, format: Rgba8, levels: 1, layers: [{ file: 0, at: 0, len: 1024, size: 1024, codec: Raw }] }] }] }] }

gold : Book.Word
gold = Book.word(words, "gold")

press : Book.Word
press = Book.word(words, "press")

slot : Book.Image
slot = Book.label(words, 0)

style : Pen.Style
style = { ink: Book.ink(words, "tiny"), size: 16, unit: Px, colour: 0xFFFF_FFFF, align: Middle }

text_of : Str -> Str
text_of = |key| if (key == "gold") "Gold: {n}" else "Press {jump}"

Rock := { x : F32, hits : I64 }.{
	pose : Rock -> Store.Pose
	pose = |r| { x: r.x, y: 1, angle: r.x }

	draw : Rock, Pen, Store.Pose -> Pen
	draw = |r, pen, at| if (r.hits % 2 == 0) pen.sprite({ image: hero, w: 2, h: 2, tint: 0xFFFF_FFFF }, at) else pen.glow({ image: Book.white, w: 1, h: 2, tint: 0xFF00_FFFF }, at)

	pose3 : Rock -> Store.Pose3
	pose3 = |r| { x: r.x, y: 1, z: 2, qx: 0, qy: 0, qz: 0, qw: 1 }

	draw3 : Rock, Pen, Store.Pose3 -> Pen
	draw3 = |r, pen, at|
		if r.hits < 0 {
			pen.sprite3({ image: jump, w: 2, h: 2, tint: 0xFFFF_FFFF }, at)
		} else {
			pen.text(press, style, { x: at.x, y: at.y, z: at.z }).number({ value: r.hits, decimals: 1, plus: Bool.True }, style, { x: at.x, y: at.y + 1, z: at.z })
		}
}

main : App(Model)
main = App.{ cases: 5, init, turn }

init : U64, U64 -> Model
init = |case, n| {
	sheets = Book.jobs(words, text_of).map(
		|j| match j {
			Host(r) | Tiny(r) => Book.tiny_sheet(r).sheet
			File(f) => Book.tiny_sheet(f.request).sheet
		},
	)
	built = match Book.build(words, text_of, sheets, [], packs) {
		Ok(b) => b
		Err(_) => {
			crash "draw: no book"
		}
	}
	art = Draw.handles(Stage.no_parts, built, { pipelines: [5, 6], buffers: [7, 8], textures: [9, 10], samplers: [11], groups: [12] })
	frame_bytes = if (case == 4) 65536 else 65536 + 1024 * n
	{ rocks: spawn(Store.with_capacity3(n), n, if (case == 1) -1 else 1), stage: Stage.new({ ..Stage.flat, frame_bytes }).install(Stage.no_parts), art, bytes: 0, n }
}

spawn : Store(Rock), U64, I64 -> Store(Rock)
spawn = |rocks, n, sign|
	if n == 0 {
		rocks
	} else {
		spawn(rocks.spawn3(Rock.{ x: n.to_f32(), hits: sign * n.to_i64_wrap() }).0, n - 1, sign)
	}

turn : Model, U64 -> Model
turn = |{ rocks, stage, art, bytes: _, n }, case| {
	s0 = stage.turn().begin(Deep(Camera.look_at({ x: 0, y: 2, z: -9 }, { x: 0, y: 0, z: 0 })), { width: 1600, height: 900, scale: 2 })
	s1 = if case == 0 {
		Draw.batch(s0, art, Blend(1), rocks, 0.5)
	} else if case == 1 {
		Draw.batch3(s0, art, Blend(1), rocks, 0.5)
	} else if case == 2 {
		Draw.paint(s0, art, Screen, n // 100, lines)
	} else if case == 3 {
		Draw.batch3(s0, art, Over, rocks, 0.5)
	} else {
		Draw.paint(Draw.batch(s0, art, Over, rocks, 0.5), art, Screen, n, lines)
	}
	s2 = Draw.show_as(s1, art, jump, slot).finish()
	stats = s2.stats()
	# Too few bytes say that a case draws nothing. A `press` has 6 glyphs, and a number 4 or more.
	least = if (case == 0 or case == 1) 32 * n else if (case == 2) 32 * n // 5 else if (case == 3) 32 * 10 * n else 30000
	if stats.bytes.to_u64() < least or stats.dropped > 0 {
		crash "draw: a case draws too little"
	}
	{ rocks, stage: s2, art, bytes: stats.bytes, n }
}

# 20 glyphs in each step: "Gold:" and 4 digits, "Press" and an icon, a number of 4, and a label.
lines : Pen, U64 -> Pen
lines = |pen, i|
	if i == 0 {
		pen
	} else {
		at = { x: 100, y: i.to_f32(), z: 0 }
		lines(pen.count(gold, { value: 1250, decimals: 0, plus: Bool.False }, style, at).text(press, style, at).number({ value: 125, decimals: 1, plus: Bool.False }, style, at).label(slot, style, at), i - 1)
	}
