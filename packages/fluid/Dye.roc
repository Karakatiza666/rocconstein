import math.Vec3
import rbgpu.Gfx
import rbgpu.Words
import stage.Stage
import Smoke
import "dye.wgsl" as source : Str

## The dye of a `Smoke` as a rectangle on a `Stage`, smooth between the cells. Its colours are
## sRGB and add up like light. The README shows a frame.
Dye :: [].{

	## The GPU objects: the pipelines for a world phase and for `Over` and `Screen`, and a group
	## for each dye buffer.
	Handles : { world : U64, over : U64, records : U64, a : U64, b : U64 }

	## `at`: the top left corner. `right` and `down`: the edges from there. They are in units of
	## the phase. `gain`: a factor of the colours. `cover`: how much the dye hides what is behind
	## it. With 0 it only adds light.
	Sheet : { at : Vec3.Vec3, right : Vec3.Vec3, down : Vec3.Vec3, gain : F32, cover : F32 }

	## The objects that draw a dye from its two buffers (`Smoke.buffers`).
	kit : Stage.Config, { a : U64, b : U64 } -> Gfx.Kit
	kit = |config, buffers| {
		group = |id| { shape: 0, group: 1, entries: [OldBuf(id)] }
		{ ..Gfx.no_kit, shapes: [shape(config, Blend(0)), shape(config, Over)], groups: [group(buffers.a), group(buffers.b)] }
	}

	handles : Stage.Parts, Gfx.Made -> Dye.Handles
	handles = |parts, made| {
		pipeline = |i| made.pipelines.get(i) ?? 0
		group = |i| made.groups.get(i) ?? 0
		{ world: pipeline(0), over: pipeline(1), records: parts.records, a: group(0), b: group(1) }
	}

	## Handles before the load. Nothing is drawn with them.
	no_handles : Dye.Handles
	no_handles = { world: 0, over: 0, records: 0, a: 0, b: 0 }

	## Draw the dye after the last step, seen from both sides, in any phase but `Casters`. In
	## `Opaque` it is not sorted with other things that you can see through.
	draw : Stage, Dye.Handles, Smoke(b, p), Stage.Phase, Dye.Sheet -> Stage
	draw = |stage, h, smoke, phase, sheet| {
		pipeline = match phase {
			Casters => 0
			Over | Screen => h.over
			_ => h.world
		}
		if pipeline == 0 {
			stage
		} else {
			(s1, room) = put_sheet(stage, sheet, smoke.grid())
			if room.bytes == 0 {
				s1
			} else {
				cells = if (smoke.side() == A) h.a else h.b
				first = (room.offset // sheet_bytes).to_u32_wrap()
				s1.draw(phase, |d| d.pipeline(pipeline).group(1, cells).group(2, h.records).draw({ vertices: 4, instances: 1, first_vertex: 0, first_instance: first }))
			}
		}
	}
}

# The 4 records of a rectangle in dye.wgsl.
sheet_bytes : U64
sheet_bytes = 64

put_sheet : Stage, Dye.Sheet, { cols : U32, rows : U32 } -> (Stage, Stage.Room)
put_sheet = |stage, sheet, grid|
	stage.room(sheet_bytes, |b| edge(edge(edge(b, sheet.at).u32(grid.cols), sheet.right).u32(grid.rows), sheet.down).f32(sheet.gain).f32(sheet.cover).u32(0).u32(0).u32(0))

edge : Stage.Bytes, Vec3.Vec3 -> Stage.Bytes
edge = |b, v| b.f32(v.x).f32(v.y).f32(v.z)

shape : Stage.Config, Stage.Phase -> Gfx.Shape
shape = |config, phase| {
	fit = Stage.fit_of(config, phase, Premultiplied)
	{
		contract: 1,
		source: Str.concat(fit.prelude, source),
		vertex: "vertex",
		fragment: "fragment",
		buffers: [],
		groups: [fit.group0, [{ binding: 0, stages: FragmentStage, kind: Storage({ stride: 16 }) }], fit.records],
		topology: TriangleStrip,
		cull: None,
		depth: fit.depth,
		color_targets: fit.color_targets,
		samples: fit.samples,
		bias: fit.bias,
	}
}

# ------------------------------------------------------------ tests

flat : Stage.Config
flat = { ..Stage.flat, frame_bytes: 8192 }

frame : (Stage -> Stage) -> List(U32)
frame = |f| Words.words_of(f(Stage.new(flat).install(Stage.no_parts).turn().begin(Plane({ x: 0, y: 0, zoom: 1 }), { width: 100, height: 100, scale: 1 })).finish().commands())

# Where `part` starts in `list`.
found : List(U32), List(U32) -> Bool
found = |list, part| list.map_with_index(|_, i| list.sublist({ start: i, len: part.len() }) == part).contains(Bool.True)

test_handles : Dye.Handles
test_handles = { world: 60, over: 61, records: 62, a: 63, b: 64 }

test_sheet : Dye.Sheet
test_sheet = { at: { x: 1, y: 2, z: 3 }, right: { x: 4, y: 5, z: 6 }, down: { x: 7, y: 8, z: 9 }, gain: 10, cover: 11 }

# One draw of the record, with the pipeline of the phase and the group of the newest dye.
expect {
	smoke = (Smoke.on_cpu(Smoke.config(12, 13)) ?? crash "smoke")
	(stepped, _) = smoke.fx.step(smoke.cpu, 0.1)
	list = frame(|s| Dye.draw(s, test_handles, smoke.fx, Blend(1), test_sheet))
	later = frame(|s| Dye.draw(s, test_handles, stepped, Screen, test_sheet))
	f = |x| F32.to_bits(x)
	draw = |pipeline, cells| [0x0002_0103, pipeline, 0x0004_0104, 1, cells, 0, 0x0004_0104, 2, 62, 0, 0x0005_0107, 4, 1, 0, 8]
	found(list, [f(1), f(2), f(3), 12, f(4), f(5), f(6), 13, f(7), f(8), f(9), f(10), f(11), 0, 0, 0])
		and found(list, draw(60, 63))
		and found(later, draw(61, 64))
}

# Nothing to draw: no objects yet, or the phase of the shadows.
expect {
	smoke = (Smoke.on_cpu(Smoke.config(4, 4)) ?? crash "smoke").fx
	empty = frame(|s| s)
	frame(|s| Dye.draw(s, Dye.no_handles, smoke, Over, test_sheet)) == empty
		and frame(|s| Dye.draw(s, test_handles, smoke, Casters, test_sheet)) == empty
}

# The kit has the groups of both buffers, on the slots of the first pipeline.
expect {
	kit = Dye.kit(flat, { a: 7, b: 8 })
	made = { pipelines: [1, 2], buffers: [], textures: [], samplers: [], groups: [3, 4] }
	h = Dye.handles(Stage.no_parts, made)
	kit.shapes.len() == 2 and kit.groups.map(|g| (g.group, g.entries)) == [(1, [OldBuf(7)]), (1, [OldBuf(8)])] and (h.world, h.over, h.a, h.b) == (1, 2, 3, 4)
}
