import assets.Pack

## A texture of a pack for the encoder of pictures, and what the encoder gives back. The encoder is
## the tool `boink-pack` of roc-boink (hostlib/pack/tool.zig, which has the format). It reads the
## PNG and JPEG files, scales them and joins their channels.
Texture :: [].{

	## What the texels are, for the formats and the loss of the encoder (`Pack.SheetFormat`).
	Role : [Colour, Normal, Mask, Pixels]

	## A picture file in a rectangle of the texture. `channels`: which channels it gives, 1 red,
	## 2 green, 4 blue and 8 alpha. Its outer texels go on for `edge` texels around the rectangle, at most 15.
	## `turned_alpha` in `channels`: alpha gets 255 minus red of the file.
	## `id` is `Files.id_of(bytes)`.
	Part : { channels : U32, left : U64, top : U64, width : U64, height : U64, edge : U64, id : Str, bytes : List(U8) }

	## `fill` is the texel where no part is, with red in the lowest byte. `levels`: down to one
	## texel, or only the first one.
	Spec : { role : Texture.Role, width : U64, height : U64, levels : [All, One], fill : U32, parts : List(Texture.Part) }

	turned_alpha : U32
	turned_alpha = 256

	## The number of mip levels.
	levels_of : Texture.Spec -> U32
	levels_of = |{ width, height, levels, .. }| {
		var $side = if (levels == One) 1 else width.max(height)
		var $levels = 1.U32
		while $side > 1 {
			$side = $side // 2
			$levels = $levels + 1
		}
		$levels
	}

	## Equal textures have the same key and need one run.
	key_of : Texture.Spec -> Str
	key_of = |spec| {
		numbers = |list| Str.join_with(list.map(|n| n.to_str()), " ")
		parts = spec.parts.map(|p| "${p.channels.to_str()} ${numbers([p.left, p.top, p.width, p.height, p.edge])} ${p.id}")
		"${name_of(spec.role)} ${numbers([spec.width, spec.height])} ${Texture.levels_of(spec).to_str()} ${spec.fill.to_str()} ${Str.join_with(parts, " ")}"
	}

	## The textures without the repeated ones.
	unique : List(Texture.Spec) -> List(Texture.Spec)
	unique = |specs| specs.fold(
		{ keys: [], list: [] },
		|{ keys, list }, spec| {
			key = Texture.key_of(spec)
			if (keys.contains(key)) { keys, list } else { keys: keys.append(key), list: list.append(spec) }
		},
	).list

	## One run of the tool.
	run : Texture.Spec -> { tool : Str, args : List(Str), input : List(U8) }
	run = |spec| {
		small = |n| n.to_u32_wrap()
		parts = spec.parts.join_map(|p| [p.channels + 16 * small(p.edge), small(p.left), small(p.top), small(p.width), small(p.height), small(p.bytes.len())])
		numbers = [small(spec.width), small(spec.height), Texture.levels_of(spec), first_small(spec), spec.fill, small(spec.parts.len())].concat(parts)
		start = List.with_capacity(4 * numbers.len() + spec.parts.fold(0.U64, |sum, p| sum + p.bytes.len()))
		head = numbers.fold(start, |out, n| out.append(n.to_u8_wrap()).append(n.shr_zf_wrap(8).to_u8_wrap()).append(n.shr_zf_wrap(16).to_u8_wrap()).append(n.shr_zf_wrap(24).to_u8_wrap()))
		{ tool: "boink-pack", args: ["picture", name_of(spec.role)], input: spec.parts.fold(head, |out, p| out.concat(p.bytes)) }
	}

	## The slices in the output of a run, each with its size: that of the small levels, when a sheet
	## of this size has them, and that of all levels. `Unreadable`: the number of the part whose
	## file is damaged.
	slices : Texture.Spec, List(U8) -> Try({ small : List({ bytes : List(U8), size : U64 }), whole : { bytes : List(U8), size : U64 } }, [Unreadable(U64)])
	slices = |spec, output| {
		len = (U32.from_le_bytes(output, 0) ?? 0).to_u64()
		if output.len() <= 4 {
			return Err(Unreadable(len))
		}
		first = first_small(spec)
		small = { bytes: output.sublist({ start: 4, len }), size: bytes_from(spec, first) }
		Ok({ small: if (first == 0) [] else [small], whole: { bytes: output.drop_first(4 + len), size: bytes_from(spec, 0) } })
	}
}

name_of : Texture.Role -> Str
name_of = |role| match role {
	Colour => "colour"
	Normal => "normal"
	Mask => "mask"
	Pixels => "pixels"
}

# The first of the levels that load before the others, or 0 when all of them load at once.
first_small : Texture.Spec -> U32
first_small = |spec| {
	level = Pack.small_level(spec.width.to_u32_wrap(), spec.height.to_u32_wrap())
	if (level < Texture.levels_of(spec)) level else 0
}

# 4 bytes for each texel of the levels from `first` on.
bytes_from : Texture.Spec, U32 -> U64
bytes_from = |spec, first| {
	side = |full, level| full.shr_zf_wrap(level.to_u8_wrap()).max(1)
	var $bytes = 0.U64
	var $level = first
	while $level < Texture.levels_of(spec) {
		$bytes = $bytes + 4 * side(spec.width, $level) * side(spec.height, $level)
		$level = $level + 1
	}
	$bytes
}

# Tests.

test_spec : Texture.Spec
test_spec = { role: Mask, width: 128, height: 32, levels: All, fill: 0xFF000001, parts: [{ channels: 6, left: 1, top: 2, width: 3, height: 4, edge: 0, id: "a", bytes: [9, 8] }, { channels: 1, left: 0, top: 0, width: 128, height: 32, edge: 2, id: "b", bytes: [7] }] }

expect [(1, 1), (1024, 16), (5, 8192)].map(|(width, height)| Texture.levels_of({ ..test_spec, width, height })) == [1, 11, 14] and Texture.levels_of({ ..test_spec, levels: One }) == 1

expect {
	{ args, input, .. } = Texture.run(test_spec)
	word = |k| U32.from_le_bytes(input, 4 * k) ?? 0
	args == ["picture", "mask"] and List.repeat(0.U64, 18).map_with_index(|_, k| word(k)) == [128, 32, 8, 1, 0xFF000001, 2, 6, 1, 2, 3, 4, 2, 33, 0, 0, 128, 32, 1] and input.drop_first(72) == [9, 8, 7]
}

# The levels behind the first one have 64 x 16, 32 x 8, 16 x 4, 8 x 2, 4 x 1, 2 x 1 and 1 x 1 texels.
expect Texture.slices(test_spec, [2, 0, 0, 0, 5, 6, 7]) == Ok({ small: [{ bytes: [5, 6], size: 4 * 1367 }], whole: { bytes: [7], size: 4 * (4096 + 1367) } })

expect Texture.slices({ ..test_spec, levels: One }, [0, 0, 0, 0, 5]) == Ok({ small: [], whole: { bytes: [5], size: 4 * 4096 } }) and Texture.slices(test_spec, [1, 0, 0, 0]) == Err(Unreadable(1))

# Only equal textures are one.
expect {
	part = |channels, id| { channels, left: 0, top: 0, width: 1, height: 1, edge: 0, id, bytes: [] }
	spec = |role, parts| { ..test_spec, role, parts }
	list = [spec(Colour, [part(1, "a")]), spec(Mask, [part(1, "a")]), spec(Colour, [part(2, "a")]), spec(Colour, [part(1, "b")]), spec(Colour, [part(1, "a")])]
	Texture.unique(list) == list.take_first(4)
}

# A normal map without a file and a white one differ only in their texel.
expect {
	spec = |fill| { role: Normal, width: 1, height: 1, levels: One, fill, parts: [] }
	Texture.unique([spec(1), spec(2), spec(1)]).len() == 2
}
