import gpu.Gfx
import stage.Stage
import "canvas.wgsl" as canvas_file : Str

canvas_source : Str
canvas_source = Gfx.wgsl(canvas_file)

## A picture that the game writes byte by byte and shows on the screen, such as a minimap. The
## bytes go to the GPU only: a game that changes a part of the picture writes that part.
##
## ```roc
## # In a load task
## handles = Canvas.handles(parts, RoccoGpu.make!(gpu, Canvas.kit(config, { width: 256, height: 256 }))?, { width: 256, height: 256 })
## # In a frame
## s2 = s1
## 	|> Canvas.write(handles, { x: 0, y: 0, width: 256, height: 256 }, land)
## 	|> Canvas.draw(handles, { x: 12, y: 12, width: 192, height: 192 })
## ```
##
## The bytes are r, g, b, a of each pixel, sRGB with straight alpha, row by row from the top.
Canvas := [].{

	Size : { width : U32, height : U32 }

	Handles : { pipeline : U64, group : U64, texture : U64, records : U64, width : U32, height : U32 }

	## Handles before the load. Nothing is written or drawn with them.
	no_handles : Canvas.Handles
	no_handles = { pipeline: 0, group: 0, texture: 0, records: 0, width: 0, height: 0 }

	kit : Stage.Config, Canvas.Size -> Gfx.Kit
	kit = |config, { width, height }| {
		fit = Stage.fit_of(config, Screen, Premultiplied)
		shape = {
			contract: 1,
			source: Str.concat(fit.prelude, canvas_source),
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
		picture = { size: Fixed({ width, height }), layers: 0, mips: 1, samples: 1, format: Rgba8, usage: [Sampled, CopyDst], data: [] }
		{
			..Gfx.no_kit,
			shapes: [shape],
			textures: [picture],
			samplers: [{ filter: Linear, wrap: Clamp, compare: NoCompare, anisotropy: 1 }],
			groups: [{ shape: 0, group: 1, entries: [Tex(0), Samp(0)] }],
		}
	}

	## `size` is that of the `kit`.
	handles : Stage.Parts, Gfx.Made, Canvas.Size -> Canvas.Handles
	handles = |parts, made, { width, height }| {
		{
			pipeline: made.pipelines.get(0) ?? 0,
			group: made.groups.get(0) ?? 0,
			texture: made.textures.get(0) ?? 0,
			records: parts.records,
			width,
			height,
		}
	}

	## Write the pixels of a rectangle of the picture. `bytes` has 4 bytes for each of them. A
	## rectangle that leaves the picture, or bytes of another length, write nothing. It also
	## works on a turn that draws nothing.
	write : Stage, Canvas.Handles, { x : U32, y : U32, width : U32, height : U32 }, List(U8) -> Stage
	write = |stage, set, { x, y, width, height }, bytes| {
		inside = x <= set.width and width <= set.width - x and y <= set.height and height <= set.height - y
		if set.texture == 0 or !inside or bytes.len() == 0 or bytes.len() != 4 * width.to_u64() * height.to_u64() {
			stage
		} else {
			stage.write_texture({ texture: set.texture, x, y, width, height, bytes_per_row: 4 * width }, bytes)
		}
	}

	## Show the picture in a rectangle of the screen, in CSS pixels from the top left corner, in
	## the phase `Screen`.
	draw : Stage, Canvas.Handles, { x : F32, y : F32, width : F32, height : F32 } -> Stage
	draw = |stage, set, { x, y, width, height }| {
		if set.pipeline == 0 {
			stage
		} else {
			(s1, room) = stage.room(32, |b| b.f32(x).f32(y).f32(width).f32(height).f32(0).f32(0).f32(0).f32(0))
			if room.bytes == 0 {
				s1
			} else {
				quad = { vertices: 4, instances: 1, first_vertex: 0, first_instance: (room.offset // 32).to_u32_wrap() }
				s1.draw(Screen, |d| d.pipeline(set.pipeline).group(1, set.group).group(2, set.records).draw(quad))
			}
		}
	}
}

slots : List(Gfx.Slot)
slots = [{ binding: 0, stages: FragmentStage, kind: Texture2d }, { binding: 1, stages: FragmentStage, kind: Sampler }]

# ------------------------------------------------------------ tests

small : Canvas.Handles
small = { pipeline: 3, group: 4, texture: 5, records: 6, width: 4, height: 2 }

idle : Stage
idle = Stage.new(Stage.flat).turn()

# Whether the turn of `stage` writes a texture.
writes : Stage -> Bool
writes = |stage| stage.finish().commands().len() > 4

pixels : U64 -> List(U8)
pixels = |n| List.repeat(7, 4 * n)

expect writes(Canvas.write(idle, small, { x: 0, y: 0, width: 4, height: 2 }, pixels(8)))
expect writes(Canvas.write(idle, small, { x: 3, y: 1, width: 1, height: 1 }, pixels(1)))

# The rows of the bytes are those of the rectangle, not of the picture.
expect {
	written = Canvas.write(idle, small, { x: 1, y: 1, width: 2, height: 1 }, pixels(2))
	written.finish().commands() == idle.write_texture({ texture: 5, x: 1, y: 1, width: 2, height: 1, bytes_per_row: 8 }, pixels(2)).finish().commands()
}

# A rectangle that leaves the picture, bytes of another length and an empty picture write nothing.
expect !writes(Canvas.write(idle, small, { x: 1, y: 0, width: 4, height: 1 }, pixels(4)))
expect !writes(Canvas.write(idle, small, { x: 0, y: 2, width: 1, height: 1 }, pixels(1)))
expect !writes(Canvas.write(idle, small, { x: 5, y: 0, width: 4294967295, height: 1 }, pixels(1)))
expect !writes(Canvas.write(idle, small, { x: 0, y: 0, width: 2, height: 1 }, pixels(1)))
expect !writes(Canvas.write(idle, small, { x: 0, y: 0, width: 1, height: 1 }, pixels(2)))
expect !writes(Canvas.write(idle, small, { x: 0, y: 0, width: 0, height: 0 }, []))
expect !writes(Canvas.write(idle, Canvas.no_handles, { x: 0, y: 0, width: 0, height: 0 }, []))

# A picture is one draw of the phase `Screen`, and nothing before the load.
expect {
	open = Stage.new({ ..Stage.flat, frame_bytes: 8192 }).install(Stage.no_parts).turn().begin(Field({ width: 10, height: 10 }), { width: 10, height: 10, scale: 1 })
	rect = { x: 1, y: 2, width: 3, height: 4 }
	Canvas.draw(open, small, rect).finish().stats().items == 1 and Canvas.draw(open, Canvas.no_handles, rect).finish().stats().items == 0
}

expect {
	kit = Canvas.kit(Stage.solid, { width: 256, height: 128 })
	kit.textures.map(|t| (t.size, t.format)) == [(Fixed({ width: 256, height: 128 }), Rgba8)] and kit.shapes.len() == 1
}
