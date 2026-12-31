app [Model, main] {
	draw: "../../../../packages/draw/main.roc",
	game: "../../../../packages/game/main.roc",
	input: "../../../../packages/input/main.roc",
	math: "../../../../packages/math/main.roc",
	pf: platform "../../platform/main.roc",
	rb: "../../../../packages/core/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	stage: "../../../../packages/stage/main.roc",
}

import pf.App
import draw.Canvas
import draw.Draw
import draw.Marks
import game.Overhead
import input.Gesture
import rb.Store
import stage.Stage

# The cases of the tools of a view from above, in the order of bounds.txt.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | gesture | `Gesture.step` of one and two fingers and of the mouse |
# | 1 | camera | `Overhead.step` with a pan, `ground` and `camera` |
# | 2 | pick | `Overhead.pick` of `n` entities into a kept list, and `pick_at` |
# | 3 | marks | `n` rings, a draped frame and `Marks.draw`, then a write and a draw of a `Canvas` |

Block := { words : List(U32) }.{
	more_word : Block, U64 -> U32
	more_word = |b, i| b.words.get(i) ?? 0
}

Unit := { x : F32, z : F32 }.{
	pose3 : Unit -> Store.Pose3
	pose3 = |u| { x: u.x, y: 0, z: u.z, qx: 0, qy: 0, qz: 0, qw: 1 }
}

Model : {
	n : U64,
	turn : U64,
	blocks : { a : Block, b : Block },
	gesture : Gesture,
	over : Overhead,
	units : Store(Unit),
	ids : List(Store.Id),
	marks : Marks,
	handles : Marks.Handles,
	map : Canvas.Handles,
	pixels : List(U8),
	stage : Stage,
	seen : U64,
}

main : App(Model)
main = App.{ cases: 4, init, turn }

size : Overhead.Size
size = { width: 800, height: 600, scale: 1 }

# A surface with the focus and two fingers at `x` and 800 - `x`, which hold on.
fingers : F32 -> Block
fingers = |x| {
	var $words = List.repeat(0, 186)
	for (at, value) in [(36, 2), (41, 800), (42, 600), (43, 0x3F80_0000), (86, 1 + 0x100), (87, x.to_bits()), (88, F32.to_bits(300)), (94, 2 + 0x100), (95, (800 - x).to_bits()), (96, F32.to_bits(300))] {
		$words = $words.set(at, value) ?? []
	}
	{ words: $words }
}

init : U64, U64 -> Model
init = |_, n| {
	config = { ..Stage.flat, frame_bytes: 65536 + 40 * n }
	{
		n,
		turn: 0,
		blocks: { a: fingers(300), b: fingers(200) },
		gesture: Gesture.new(Gesture.tuning),
		over: Overhead.new(Overhead.config, { x: 256, z: 256 }, 60),
		units: spawn(Store.with_capacity3(n), n),
		ids: List.with_capacity(n),
		marks: Marks.new(n + 8),
		handles: Marks.handles(Stage.no_parts, { pipelines: [3, 4, 5], buffers: [], textures: [], samplers: [], groups: [6] }, { ..Draw.no_handles, group: 8 }),
		map: { pipeline: 9, group: 10, texture: 11, records: 12, width: 64, height: 64 },
		pixels: List.repeat(0, 4 * 64 * 64),
		stage: Stage.new(config).install(Stage.no_parts),
		seen: 0,
	}
}

spawn : Store(Unit), U64 -> Store(Unit)
spawn = |store, n|
	if n == 0 {
		store
	} else {
		spawn(store.spawn3(Unit.({ x: 226 + (n % 100).to_f32() * 0.6, z: 251 + (n // 100 % 100).to_f32() * 0.1 })).0, n - 1)
	}

flat : F32, F32 -> F32
flat = |_, _| 0

turn : Model, U64 -> Model
turn = |m, case|
	match case {
		0 => gestured(m)
		1 => looked(m)
		2 => picked(m)
		_ => marked(m)
	}

gestured : Model -> Model
gestured = |{ n, turn: t, blocks, gesture, over, units, ids, marks, handles, map, pixels, stage, seen }| {
	block = if (t % 2 == 0) blocks.a else blocks.b
	stepped = Gesture.step(gesture, block, 16_000_000)
	count = seen + (if (stepped.event == None) 0 else 1)
	{ n, turn: t + 1, blocks, gesture: stepped.gesture, over, units, ids, marks, handles, map, pixels, stage, seen: count }
}

looked : Model -> Model
looked = |{ n, turn: t, blocks, gesture, over, units, ids, marks, handles, map, pixels, stage, seen }| {
	x = 400 + (t % 100).to_f32()
	held = Hold({ from: { x, y: 300 }, to: { x: x + 3, y: 301 } })
	moved = over.step({ ..Overhead.still(size, 0.016), hold: held, turn: 0.01 }, flat)
	count = seen + (match moved.ground({ x, y: 200 }, size, flat) {
		Ground(_) => 1
		Sky => 0
	}) + (if (moved.camera().near > 0) 1 else 0)
	{ n, turn: t + 1, blocks, gesture, over: moved, units, ids, marks, handles, map, pixels, stage, seen: count }
}

picked : Model -> Model
picked = |{ n, turn: t, blocks, gesture, over, units, ids, marks, handles, map, pixels, stage, seen }| {
	found = over.pick({ from: { x: 0, y: 0 }, to: { x: 800, y: 600 }, size, alpha: 1, lift: 0 }, units, ids.clear())
	if found.len() == 0 {
		crash "view: the pick finds nothing"
	}
	count = seen + found.len() + (match over.pick_at({ at: { x: 400, y: 300 }, radius: 20, size, alpha: 1, lift: 0 }, units) {
		Hit(_) => 1
		Miss => 0
	})
	{ n, turn: t + 1, blocks, gesture, over, units, ids: found, marks, handles, map, pixels, stage, seen: count }
}

marked : Model -> Model
marked = |{ n, turn: t, blocks, gesture, over, units, ids, marks, handles, map, pixels, stage, seen }| {
	drawn = rings(marks.clear(), 0, n).draped(flat, { x: 4, z: 4 }, 0, { x: 3, z: 2 }, Frame, 0xFF00_00FF)
	s1 = Marks.draw(stage.turn(), handles, drawn)
	s2 = Canvas.write(s1, map, { x: 0, y: 0, width: 64, height: 64 }, pixels)
	s3 = Canvas.draw(s2, map, { x: 8, y: 8, width: 64, height: 64 }).finish()
	if s3.stats().dropped > 0 {
		crash "view: a room was dropped"
	}
	{ n, turn: t + 1, blocks, gesture, over, units, ids, marks: drawn, handles, map, pixels, stage: s3, seen }
}

rings : Marks, U64, U64 -> Marks
rings = |marks, i, n|
	if i == n {
		marks
	} else {
		rings(marks.ring({ x: (i % 100).to_f32(), y: 0, z: (i // 100).to_f32() }, { x: 0, y: 1, z: 0 }, 0.5, 0xFF00_FF00), i + 1, n)
	}
