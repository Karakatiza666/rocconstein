import assets.Pack
import gltf.Bake

import "../../examples/cove/art/knight/knight.glb" as knight_file : List(U8)
import "../../examples/cove/art/knight/sword.glb" as sword_file : List(U8)
import "../../examples/cove/art/props/kit.glb" as kit_file : List(U8)

Cove :: [].{}

# The packs without the encoders: each picture is a slice of one byte.
packed : Str, List({ path : Str, bytes : List(U8) }) -> Bake.Packed
packed = |name, files| {
	input : Bake.Input
	input = { name, folder: "art", files, options: { files: files.map(|f| { file: f.path, how: { kit: f.path == "art/kit.glb" } }) } }
	outputs = Bake.runs(input).map(|r| if (r.args.first() == Ok("picture")) [0, 0, 0, 0, 1] else [])
	match Bake.pack(input, outputs) {
		Ok(p) => p
		Err(problems) => {
			crash Str.join_with(problems.map(|p| "${p.file}: ${p.text}"), ", ")
		}
	}
}

packs : List(Bake.Packed)
packs = [
	packed("knight", [{ path: "art/knight.glb", bytes: knight_file }, { path: "art/sword.glb", bytes: sword_file }]),
	packed("props", [{ path: "art/kit.glb", bytes: kit_file }]),
]

# The bytes of a sheet in blocks of 1 byte for a texel, with all levels.
bytes_of : Pack.Sheet -> U64
bytes_of = |s| {
	var $sum = 0.U64
	var $side = (s.width.to_u64(), s.height.to_u64())
	while $side.0 > 0 or $side.1 > 0 {
		(w, h) = $side
		$sum = $sum + 16 * ((w.max(1) + 3) // 4) * ((h.max(1) + 3) // 4)
		$side = (w // 2, h // 2)
	}
	$sum * s.layers.to_u64()
}

expect {
	total = packs.fold(0.U64, |sum, p| p.entry.sheets.fold(sum, |n, s| n + bytes_of(s)))
	total <= 3 * 1024 * 1024
}

# The kinds: the knight has only colours. The kit has a `Pbr` set of textures that repeat, one of rectangles, and a
# `Colour` set.
expect {
	sheets = packs.map(|p| p.entry.sheets.map(|sheet| (sheet.variants.map(|v| v.format), sheet.width, sheet.layers)))
	pbr = |pages| [([Colour], 256, pages), ([Normal], 256, pages), ([Mask], 256, pages)]
	sheets == [[([Colour], 1024.U32, 1.U32)], pbr(3).concat(pbr(1)).append(([Colour], 256, 2))]
}
