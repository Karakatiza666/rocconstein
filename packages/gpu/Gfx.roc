## The render types of the engine. A package describes the GPU objects it needs as a `Kit` of
## plain data, one function of the platform adapter makes them, and `Made` returns their handles.
## The package imports no platform, so these types repeat the ones of roc-boink `core`. `Shape`
## and `Caps` have the structure of `Render.Shape` and `Render.Caps`, and the formats and usages
## have the tag names of `GpuDevice`, so a value passes to them with no conversion. A change
## here needs the same change there.
Gfx := [].{

	## The format of a colour target. `Screen` is the format of the target surface.
	Colour : [Screen, Rgba8, Rgba8Srgb, Rgba16Float, Rg11b10Float]

	## The shader stages that see one `Slot`.
	Stages : [VertexStage, FragmentStage, BothStages]

	Compare : [Less, LessEqual, Greater, GreaterEqual, Always]
	Blend : [Replace, Alpha, Premultiplied, Add]
	VertexFormat : [F32, F32x2, F32x3, F32x4, U32, U8x4, U8x4Norm, U16x2, U16x2Norm, I16x2Norm, I16x4Norm]

	## One resource of a bind group. A `Uniform` is `size` bytes, and with `dynamic` the command
	## list gives the offset. A `Storage` is a read-only buffer of items of `stride` bytes.
	## A `CompareSampler` samples a `TextureDepth` with a depth comparison.
	Slot : {
		binding : U32,
		stages : Gfx.Stages,
		kind : [Uniform({ size : U32, dynamic : Bool }), Storage({ stride : U32 }), Texture2d, Texture2dArray, TextureDepth, Sampler, CompareSampler],
	}

	Depth : [NoDepth, Depth({ compare : Gfx.Compare, write : Bool })]

	## `stride` and each `offset` are in bytes. `location` is the input of the WGSL vertex entry.
	VertexBuffer : { stride : U32, step : [PerVertex, PerInstance], attributes : List({ location : U32, format : Gfx.VertexFormat, offset : U32 }) }

	## A render pipeline: one WGSL module `source` with the entries `vertex` and `fragment`,
	## `buffers` in slot order and `groups` in group order. `contract` 1 means WGSL and this record.
	Shape : {
		contract : U32,
		source : Str,
		vertex : Str,

		## "" with an empty `color_targets` makes a depth-only pipeline.
		fragment : Str,
		buffers : List(Gfx.VertexBuffer),
		groups : List(List(Gfx.Slot)),
		topology : [Triangles, TriangleStrip, Lines, Points],
		cull : [None, Back, Front],
		depth : Gfx.Depth,
		color_targets : List({ format : Gfx.Colour, blend : Gfx.Blend }),

		## Samples of each pixel. 1 when absent.
		samples ?: U8,

		## Depth bias, against shadow acne. None when absent.
		bias ?: { constant : I32, slope : F32 },
	}

	## What the device can do. `bc` and `astc` are the compressed texture families, `rg11b10` says
	## that `Rg11b10Float` can be a colour target, and `texture_2d` and `layers` are the largest
	## side and layer count of a texture.
	Caps : { bc : Bool, astc : Bool, rg11b10 : Bool, timestamps : Bool, texture_2d : U32, layers : U32 }

	## `Screen` is the format of the surface that the texture follows. It is valid only in a
	## texture whose size is `Follow`, and pipelines that draw into it name the target `Screen`.
	Format : [Screen, Rgba8, Rgba8Srgb, Rgba16Float, R32Float, Depth32, R8, Rg8, Rg16Float, Bgra8, Bgra8Srgb, Rgba32Float, Depth24Stencil8, Rg11b10Float, Bc5, Bc7, Bc7Srgb, Astc4x4, Astc4x4Srgb, EacRg11]
	BufferUsage : [Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]

	## `Transient` goes with `Target` alone, for a picture that no pass keeps: each pass clears it and drops it at its
	## end. On a phone it takes no memory.
	TextureUsage : [Sampled, StorageWrite, Target, CopySrc, CopyDst, Transient]

	## A texture of a kit. `Fixed` is a size in texels. `Follow(scale)` is `scale` times the size
	## of the surface and changes with it, so it takes no `data`. `layers` 0 makes a plain 2D
	## texture, and 1 or more an array. An empty `data` uploads nothing.
	Texture : {
		size : [Fixed({ width : U32, height : U32 }), Follow(F32)],
		layers : U32,
		mips : U32,
		samples : U8,
		format : Gfx.Format,
		usage : List(Gfx.TextureUsage),
		data : List(U8),
	}

	## `lod_min` is the finest mip level that the sampler reads, 0 when absent.
	Sampler : { filter : [Nearest, Linear], wrap : [Clamp, Repeat, Mirror], compare : [NoCompare, LessEqual, GreaterEqual], anisotropy : U8, lod_min ?: F32 }

	## One entry of a bind group. `Buf`, `Tex` and `Samp` take an index into the lists of the same
	## kit, and the `Old` tags take a handle that another kit made. `Buf(b)` is the whole buffer,
	## and `BufPart(b, offset, size)` is `size` bytes from `offset`, where size 0 means to the end.
	Entry : [Buf(U64), BufPart(U64, U64, U64), Tex(U64), Samp(U64), OldBuf(U64), OldBufPart(U64, U64, U64), OldTex(U64), OldSamp(U64)]

	## The group `group` of the pipeline `shapes[shape]`, with one entry for each slot, in order.
	Group : { shape : U64, group : U32, entries : List(Gfx.Entry) }

	## The GPU objects of one engine package. A buffer with an empty `data` has `size` bytes.
	## A buffer with `data` has the length of `data`.
	Kit : {
		shapes : List(Gfx.Shape),
		buffers : List({ size : U64, usage : List(Gfx.BufferUsage), data : List(U8) }),
		textures : List(Gfx.Texture),
		samplers : List(Gfx.Sampler),
		groups : List(Gfx.Group),
	}

	## The handles of one kit, each list in the order of the same list of the kit.
	Made : { pipelines : List(U64), buffers : List(U64), textures : List(U64), samplers : List(U64), groups : List(U64) }

	## WGSL without the text of its comments. Each line stays in its place, so the line in a
	## shader error is that of the file. Call it in a top-level constant: the compiler then
	## leaves the comments out of the program. Block comments stay.
	wgsl : Str -> Str
	wgsl = |text| Str.join_with(text.split_on("\n").map(without_comment), "\n")

	## The empty kit, to update with the lists that a package needs.
	no_kit : Gfx.Kit
	no_kit = { shapes: [], buffers: [], textures: [], samplers: [], groups: [] }
}

# WGSL has no strings, so each `//` starts a comment.
without_comment : Str -> Str
without_comment = |line|
	match line.split_first("//") {
		Ok({ before, after: _ }) => before.trim_end()
		Err(_) => line
	}

expect Gfx.wgsl("// a\n  let x = 6 / 2; // b // c\n\n  y = x;\n") == "\n  let x = 6 / 2;\n\n  y = x;\n"

# A depth-only pipeline with each optional field set.
shadow_shape : Gfx.Shape
shadow_shape = {
	contract: 1,
	source: "",
	vertex: "vs",
	fragment: "",
	buffers: [{ stride: 8, step: PerVertex, attributes: [{ location: 0, format: I16x4Norm, offset: 0 }] }],
	groups: [[{ binding: 0, stages: VertexStage, kind: Uniform({ size: 64, dynamic: Bool.False }) }]],
	topology: Triangles,
	cull: Front,
	depth: Depth({ compare: GreaterEqual, write: Bool.True }),
	color_targets: [],
	samples: 4,
	bias: { constant: 2, slope: 1.5 },
}

expect {
	kit = { ..Gfx.no_kit, shapes: [shadow_shape], groups: [{ shape: 0, group: 0, entries: [OldBuf(7)] }] }
	kit.shapes.len() == 1 and kit.groups.len() == 1 and kit.buffers.is_empty() and kit.textures.is_empty() and kit.samplers.is_empty()
}

expect (shadow_shape.?samples ?? 1) == 4

# The colour of a multisampled pass that resolves to the surface.
expect {
	colour : Gfx.Texture
	colour = { size: Follow(1), layers: 0, mips: 1, samples: 4, format: Screen, usage: [Target, Transient], data: [] }
	{ ..Gfx.no_kit, textures: [colour] }.textures.map(|t| t.format) == [Screen]
}
