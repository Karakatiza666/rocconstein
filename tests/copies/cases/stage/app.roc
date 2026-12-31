app [Model, main] {
	math: "../../../../packages/math/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	stage: "../../../../packages/stage/main.roc",
}

import pf.App
import math.Camera
import stage.Stage

# The cases of `stage`, in the order of bounds.txt.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | hdr | the passes of `Hdr` with 3 cascades, 32 lamps, a room of `n` records, 100 draws that need a sort, a side write and records of an encoder |
# | 1 | direct | the same with `Direct` |
# | 2 | flat | the same with `Flat` |
# | 3 | dropped | `Flat` with a frame buffer that is too small for the `n` records |
# | 4 | arrival | a turn with no `begin` |
# | 5 | encoder | `Flat` with records of an encoder and no side write |
# | 6 | veil | as `hdr`, with a veil of 4,004 cells that is written each turn |
# | 7 | lamps | `Direct` with 256 lamps |

Model : { stage : Stage, records : List(U8), bytes : U32, n : U64 }

main : App(Model)
main = App.{ cases: 8, init, turn }

init : U64, U64 -> Model
init = |case, n| {
	config = if case == 0 {
		Stage.solid
	} else if case == 1 or case == 7 {
		Stage.light_solid
	} else if case == 3 {
		{ ..Stage.flat, frame_bytes: 16384 }
	} else if case == 6 {
		{ ..Stage.solid, veil: Stage.veil_over({ x: 0, z: 0, cell: 2, width: 1001, height: 4 }) }
	} else {
		Stage.flat
	}
	{ stage: Stage.new(config).install(Stage.no_parts), records: List.repeat(0, 4004), bytes: 0, n }
}

turn : Model, U64 -> Model
turn = |{ stage, records, bytes: _, n }, case| {
	s0 = stage.turn()
	s1 = if case == 4 {
		s0
	} else {
		lamps(s0
			.begin(Deep(Camera.look_at({ x: 0, y: 2, z: -9 }, { x: 0, y: 0, z: 0 })), { width: 1600, height: 900, scale: 2 })
			.light(Sun({ toward: { x: 1, y: 2, z: 0 }, colour: { x: 1, y: 1, z: 1 }, casts: True })), 0, if (case == 7) 256 else 32)
	}
	(s2, room) = s1.room(32, |b| fill(b, n))
	s3 = draws(s2, 0, room.offset.to_u32_wrap())
	written = if (case == 5) s3 else s3.write({ buffer: 9, offset: 64 }, |b| b.two(1, 2).f32(3))
	s4 = (if (case == 6) written.veil(records) else written).records(records).finish()
	expected_drop = if (case == 3) 1 else 0
	stats = s4.stats()
	if stats.dropped != expected_drop {
		crash "stage: a room was dropped, or none was"
	}
	{ stage: s4, records, bytes: stats.bytes, n }
}

lamps : Stage, U32, U32 -> Stage
lamps = |s, i, count|
	if i == count {
		s
	} else {
		at = { x: (i % 32).to_f32() - 16, y: 1, z: 4 }
		lamp = if (i % 2 == 0) Point({ at, range: 5, colour: { x: 1, y: 1, z: 1 } }) else Spot({ at, range: 5, colour: { x: 1, y: 1, z: 1 }, toward: { x: 0, y: -1, z: 0 }, inner: 0.3, outer: 0.5 })
		lamps(s.light(lamp), i + 1, count)
	}

fill : Stage.Bytes, U64 -> Stage.Bytes
fill = |b, n| if (n == 0) b else fill(b.two(1, 2).two(3, 4).two(5, 6).two(7, 8), n - 1)

draws : Stage, U32, U32 -> Stage
draws = |s, i, first|
	if i == 100 {
		s
	} else {
		one = |d| d.pipeline(5).group(2, 6).draw({ vertices: 6, instances: i, first_vertex: 0, first_instance: first })
		next = if (i % 4 == 0) s.draw(Screen, one) else if (i % 4 == 1) s.draw(Casters, one) else s.draw(Blend(i.to_f32()), one)
		draws(next, i + 1, first)
	}
