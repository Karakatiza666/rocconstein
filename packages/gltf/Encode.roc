import assets.Pack
import Coat
import Mesh
import Png

## The input for the encoders of meshes, animations and sounds, and what they give back. The encoders
## are the tools `boink-pack` and `boink-sound` of roc-boink (hostlib/pack/tool.zig and
## hostlib/opus/main.zig, which have the formats), because Roc code in a plugin is too slow for them.
## An encoder may round what a player cannot see or hear.
Encode :: [].{

	## One run of a tool.
	Run : { tool : Str, args : List(Str), input : List(U8) }

	## What the tool must know of a model: its row in the pack, the numbers of its vertices and
	## indices, and the texels that the texture coordinates of each of its materials span.
	Shape : { row : Pack.Model, vertices : U32, indices : U32, spans : List({ wide : F64, high : F64 }) }

	## `first_joint` is the first row of a skeleton for the clip.
	Motion : { row : Pack.Clip, first_joint : U32 }

	## The models are in the order of their vertices and indices in the blocks.
	mesh : { vertices : List(U8), skinned : List(U8), indices : List(U8) }, List(Encode.Shape) -> Encode.Run
	mesh = |{ vertices, skinned, indices }, shapes| {
		numbers = [size(shapes), size(vertices), size(skinned), size(indices)].concat(shapes.join_map(mesh_numbers))
		{ tool: packs, args: ["mesh"], input: bytes_of(numbers).concat(vertices).concat(skinned).concat(indices) }
	}

	## The clips are in the order of their keys. The encoder measures the error of a clip at the
	## vertices of the models.
	motion : { keys : List(U8), joints : List(U8), skinned : List(U8) }, List(Encode.Shape), List(Encode.Motion) -> Encode.Run
	motion = |{ keys, joints, skinned }, shapes, clips| {
		models = shapes.keep_if(|s| s.row.skinned)
		numbers = [size(models), size(clips), size(keys), size(joints), size(skinned)]
			.concat(models.join_map(|{ row, vertices, .. }| [row.first_vertex, vertices, row.first_joint, row.extent.to_bits()]))
			.concat(clips.join_map(|{ row, first_joint }| [row.samples, row.joints, first_joint, if (row.loops) 1 else 0, row.extent.to_bits()]))
		{ tool: packs, args: ["motion"], input: bytes_of(numbers).concat(keys).concat(joints).concat(skinned) }
	}

	## The output of `mesh`: the bytes of three slices, which overlap, and the place and length of
	## each in them.
	slices : List(U8) -> Try({ bytes : List(U8), vertices : (U64, U64), skinned : (U64, U64), indices : (U64, U64) }, [Broken])
	slices = |output| {
		number = |k| U32.from_le_bytes(output, 4 * k).map_ok(|n| n.to_u64()).map_err(|_| Broken)
		Ok({ bytes: output.drop_first(24), vertices: (number(0)?, number(1)?), skinned: (number(2)?, number(3)?), indices: (number(4)?, number(5)?) })
	}

	sound : List(U8), [Low, Normal, High, Exact] -> Encode.Run
	sound = |bytes, quality| {
		name = match quality {
			Low => "low"
			Normal => "normal"
			High => "high"
			Exact => "exact"
		}
		{ tool: "boink-sound", args: [name], input: bytes }
	}

	## The output of `sound`: the bytes for the pack, which are the file itself when Opus is not
	## smaller, the length, and a warning or "". `Refused` has the reason why the file is no sound.
	sound_of : List(U8) -> Try({ bytes : List(U8), ns : U64, warning : Str }, [Refused(Str), Broken])
	sound_of = |output| {
		form = U32.from_le_bytes(output, 0).map_err(|_| Broken)?
		ns = U64.from_le_bytes(output, 4).map_err(|_| Broken)?
		len = U32.from_le_bytes(output, 12).map_err(|_| Broken)?.to_u64()
		text = Str.from_utf8(output.sublist({ start: 16, len })).map_err(|_| Broken)?
		if form == 0 {
			return Err(Refused(text))
		}
		Ok({ bytes: output.drop_first(16 + len), ns, warning: text })
	}

	## The texels of the largest map of a material in the rectangle of its texture coordinates, or
	## 0 without a map.
	span : Coat.Material, Mesh.Rect, List({ number : U64, bytes : List(U8) }) -> { wide : F64, high : F64 }
	span = |coat, rect, images| {
		maps = [coat.base_map, coat.normal_map, coat.rough_map, coat.shade_map, coat.glow_map, Coat.weight_map(coat)].keep_oks(|m| m)
		sizes = images.keep_if(|i| maps.contains(i.number)).keep_oks(|i| Png.size(i.bytes))
		most = |side| sizes.fold(0.U64, |m, s| m.max(side(s))).to_f64()
		{ wide: most(|s| s.width) * (rect.u1 - rect.u0), high: most(|s| s.height) * (rect.v1 - rect.v0) }
	}
}

packs : Str
packs = "boink-pack"

size : List(_a) -> U32
size = |list| list.len().to_u32_wrap()

bytes_of : List(U32) -> List(U8)
bytes_of = |numbers| {
	start = List.with_capacity(4 * numbers.len())
	numbers.fold(start, |out, n| out.append(n.to_u8_wrap()).append(n.shr_zf_wrap(8).to_u8_wrap()).append(n.shr_zf_wrap(16).to_u8_wrap()).append(n.shr_zf_wrap(24).to_u8_wrap()))
}

mesh_numbers : Encode.Shape -> List(U32)
mesh_numbers = |{ row, vertices, indices, spans }| {
	most = |side| spans.fold(0.F64, |m, s| m.max(side(s)))
	(wide, high) = (most(|s| s.wide), most(|s| s.high))
	# The order of the triangles decides how glass blends. The levels of detail and hero skin are
	# ranges of the indices.
	ordered = row.kind == 2 or row.lods.len() > 1 or row.lods.any(|l| l.hero_count > 0)
	aspect = if (wide > 0 and high > 0) (256 * wide / high).max(1).min(65535).to_u32_wrap() else 256
	[vertices, indices, (if (row.skinned) 1 else 0) + (if (ordered) 2 else 0), grid_of(row.extent), normal_bits, bits_for(wide), bits_for(high), aspect]
}

normal_bits : U32
normal_bits = 10

# The bits of a texture coordinate for steps of a quarter of a texel.
bits_for : F64 -> U32
bits_for = |texels| {
	var $bits = 8.U32
	while $bits < 16 and (1.U64).shl_wrap($bits.to_u8_wrap()).to_f64() < 4 * texels {
		$bits = $bits + 1
	}
	$bits
}

# How many times the step of a position doubles. `Mesh.extent_for` gives the vertices steps of
# 1/32768 to 1/16384 of the size of the model, and four of them are too small to see. The result
# is at most 1/512 m, unless one step of the vertices is wider.
grid_of : F32 -> U32
grid_of = |extent| {
	step = extent.to_f64() / 32767
	if (4 * step <= widest_step) 2 else if (2 * step <= widest_step) 1 else 0
}

widest_step : F64
widest_step = 0.001953125

# Tests.

expect [0.F64, 64, 65, 1024, 1025, 100000].map(bits_for) == [8, 8, 9, 12, 13, 16]

expect [1.F64, 15.9, 16, 31, 32, 100].map(|size_| grid_of(Mesh.extent_for(size_))) == [2, 2, 1, 1, 0, 0]

expect bytes_of([1, 0x04030201]) == [1, 0, 0, 0, 1, 2, 3, 4]

expect Encode.slices(bytes_of([0, 2, 0, 0, 1, 1]).concat([8, 9])) == Ok({ bytes: [8, 9], vertices: (0, 2), skinned: (0, 0), indices: (1, 1) }) and Encode.slices([1, 2, 3]) == Err(Broken)

expect [Low, Normal, High, Exact].map(|q| Encode.sound([1], q)) == ["low", "normal", "high", "exact"].map(|name| { tool: "boink-sound", args: [name], input: [1] })

expect {
	reply = |form, text| bytes_of([form, 7, 1, text.count_utf8_bytes().to_u32_wrap()]).concat(text.to_utf8()).concat([8, 9])
	Encode.sound_of(reply(2, "loud")) == Ok({ bytes: [8, 9], ns: 4294967303, warning: "loud" }) and Encode.sound_of(reply(0, "no")) == Err(Refused("no")) and Encode.sound_of(reply(1, "").take_first(15)) == Err(Broken)
}

# The larger map of two counts, over the part of it that is used.
expect {
	image = |number, width, height| { number, bytes: Png.encode({ width, height, rgba: List.repeat(0, 4 * width * height) }) }
	coat = { ..Coat.plain, base_map: Ok(1), normal_map: Ok(2) }
	rect = { u0: 0.5, v0: 0, u1: 1, v1: 2 }
	Encode.span(coat, rect, [image(1, 4, 4), image(2, 8, 2), image(3, 16, 16)]) == { wide: 4, high: 8 } and Encode.span(Coat.plain, rect, [image(1, 4, 4)]) == { wide: 0, high: 0 }
}
