import gpu.Gfx
import stage.Stage
import "floor.wgsl" as floor_file : Str

floor_source : Str
floor_source = Gfx.wgsl(floor_file)

## A ground for a 2D world whose colour comes from a paint function on the GPU, such as the areas
## of a map with exact edges (`Areas.Built.picture` of the package `areas`). A `layer` is a
## record with the bytes `data` that the function reads and its WGSL `source`, which declares `fn paint_ground(p, base,
## rough, foot, flatness)` and reads `paint : array<u32>`.
##
## ```roc
## # In a load task
## handles = Floor.handles(parts, RoccoGpu.make!(gpu, Floor.kit(config, layer))?, layer)
## # In a frame, before the sprites
## stage1 = Floor.draw(stage, handles, { x: 0, y: 0, width: 48, height: 48 })
## ```
Floor := [].{

	Handles : { pipeline : U64, group : U64, buffer : U64, records : U64, bytes : U64 }

	## Handles before the load. Nothing is written or drawn with them.
	no_handles : Floor.Handles
	no_handles = { pipeline: 0, group: 0, buffer: 0, records: 0, bytes: 0 }

	kit : Stage.Config, { data : List(U8), source : Str, .. } -> Gfx.Kit
	kit = |config, { data, source, .. }| {
		fit = Stage.fit_of(config, Opaque, Replace)
		slots = [{ binding: 0, stages: FragmentStage, kind: Storage({ stride: 4 }) }]
		shape = {
			contract: 1,
			source: fit.prelude.concat(Gfx.wgsl(source)).concat(floor_source),
			vertex: "vertex",
			fragment: "fragment",
			buffers: [],
			groups: [fit.group0, slots, fit.records],
			topology: TriangleStrip,
			cull: None,
			depth: fit.depth,
			color_targets: fit.color_targets,
			samples: fit.samples,
			bias: fit.bias,
		}
		{
			..Gfx.no_kit,
			shapes: [shape],
			buffers: [{ size: data.len(), usage: [Storage, CopyDst], data }],
			groups: [{ shape: 0, group: 1, entries: [Buf(0)] }],
		}
	}

	handles : Stage.Parts, Gfx.Made, { data : List(U8), source : Str, .. } -> Floor.Handles
	handles = |parts, made, { data, .. }| {
		pipeline: made.pipelines.get(0) ?? 0,
		group: made.groups.get(0) ?? 0,
		buffer: made.buffers.get(0) ?? 0,
		records: parts.records,
		bytes: data.len(),
	}

	## Write a part of the data again, at byte `offset`, which is a multiple of 4: a new picture
	## of the same size, or rows of amounts. Bytes that do not fit the buffer write nothing.
	write : Stage, Floor.Handles, U64, List(U8) -> Stage
	write = |stage, set, offset, bytes|
		if set.buffer == 0 or bytes.is_empty() or offset > set.bytes or bytes.len() > set.bytes - offset {
			stage
		} else {
			stage.write({ buffer: set.buffer, offset }, |b| b.list(bytes))
		}

	Rect : { x : F32, y : F32, width : F32, height : F32 }

	## Draw the ground in a rectangle of the world, under all that comes after the phase `Opaque`.
	## The paint at a point is that of the same point of the world.
	draw : Stage, Floor.Handles, Floor.Rect -> Stage
	draw = |stage, set, rect| Floor.view(stage, set, rect, rect)

	## `draw`, with the rectangle `of` of the paint in the rectangle `rect` of the world: a part of
	## a map at another zoom, or a small map.
	view : Stage, Floor.Handles, Floor.Rect, Floor.Rect -> Stage
	view = |stage, set, rect, of|
		if set.pipeline == 0 {
			stage
		} else {
			(s1, room) = stage.room(32, |b| b.f32(rect.x).f32(rect.y).f32(rect.width).f32(rect.height).f32(of.x).f32(of.y).f32(of.width).f32(of.height))
			if room.bytes == 0 {
				s1
			} else {
				quad = { vertices: 4, instances: 1, first_vertex: 0, first_instance: (room.offset // 32).to_u32_wrap() }
				s1.draw(Opaque, |d| d.pipeline(set.pipeline).group(1, set.group).group(2, set.records).draw(quad))
			}
		}
}

# ------------------------------------------------------------ tests

small : Floor.Handles
small = { pipeline: 3, group: 4, buffer: 5, records: 6, bytes: 16 }

idle : Stage
idle = Stage.new(Stage.flat).turn()

# Whether the turn of `stage` writes.
writes : Stage -> Bool
writes = |stage| stage.finish().commands().len() > 4

expect writes(Floor.write(idle, small, 8, [1, 2, 3, 4, 5, 6, 7, 8]))

# Past the end, no bytes and before the load: nothing.
expect !writes(Floor.write(idle, small, 12, [1, 2, 3, 4, 5, 6, 7, 8]))
expect !writes(Floor.write(idle, small, 20, [1, 2, 3, 4]))
expect !writes(Floor.write(idle, small, 0, []))
expect !writes(Floor.write(idle, Floor.no_handles, 0, [1, 2, 3, 4]))

# One draw in the phase `Opaque`, and none before the load.
expect {
	open = Stage.new({ ..Stage.flat, frame_bytes: 8192 }).install(Stage.no_parts).turn().begin(Field({ width: 10, height: 10 }), { width: 10, height: 10, scale: 1 })
	rect = { x: 0, y: 0, width: 10, height: 10 }
	Floor.draw(open, small, rect).finish().stats().items == 1 and Floor.draw(open, Floor.no_handles, rect).finish().stats().items == 0
}

expect {
	kit = Floor.kit(Stage.flat, { data: [0, 0, 0, 0], source: "fn paint_ground() {}" })
	kit.buffers.map(|b| b.data.len()) == [4] and kit.shapes.len() == 1
}
