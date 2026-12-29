import Names

## The ground of a world from height pictures. The tool `boink-pack` of roc-boink cuts it into the
## cells and levels of the package `terrain` (hostlib/pack/land.zig, which has the format).
Land :: [].{

	## `file`: a grey PNG with 16 bits, or a folder with equal tiles named `X_Z.png`, counted from 0
	## from the north west corner. The world lies around the origin, with a cell for each 32 texels.
	Spec : { file : Str, how : Land.How }

	## `low`, `high`: the metres of black and of white. `spacing`: the metres from one texel to the
	## next. `error`: the most metres by which a height may be wrong, 1/32 of `spacing` without it.
	## Give a smaller one for flat beaches, where the line of the water shows each step. Coarser
	## levels double it. `paint`: the materials of `Terrain.Config`, number 0 without it.
	How : { low : F32, high : F32, spacing : F32, error ?: F32, paint ?: [Map(Str), Rules(List(Land.Rule))] }

	## `Map` names a grey PNG of the same size, or a folder with tiles, with the number of the
	## material as grey. Of `Rules` the first one that holds gives the material of a texel: over the
	## height `above`, under `below`, and with a slope over `steeper` (1 is 45 degrees). Where none
	## holds, the material is 0.
	Rule : { material : U32, above ?: F32, below ?: F32, steeper ?: F32 }

	File : { path : Str, bytes : List(U8) }

	Problem : { file : Str, text : Str }

	## `path`: of the index, in the assets of the app. `edge`: of a cell of level 0 in metres.
	Baked : { name : Str, from : Str, path : Str, edge : F32, levels : U32, files : List(Land.File) }

	## Whether a file belongs to a land, and is no image of its own.
	owns : Land.Spec, Str -> Bool
	owns = |land, path| under(land.file, path) or match land.how.?paint {
		Ok(Map(map)) => under(map, path)
		_ => False
	}

	## The run of the tool. `files`: those of the folder of the pack.
	run : Land.Spec, List(Land.File) -> Try({ args : List(Str), input : List(U8) }, Land.Problem)
	run = |{ file, how }, files| {
		heights = tiles_of(file, files)?
		(maps, rules) = match how.?paint {
			Ok(Map(map)) => (tiles_of(map, files)?, [])
			Ok(Rules(list)) => ([], list)
			Err(MissingField) => ([], [])
		}
		match rules.find_first(|r| r.material > 63) {
			Ok(r) => return Err({ file, text: "The option `paint` has the material ${r.material.to_str()}. The highest one is 63." })
			Err(_) => {}
		}
		tiles = heights.concat(maps)
		metres = [how.low, how.high, how.spacing, how.?error ?? how.spacing / 32].map(|m| m.to_bits())
		counts = [heights, maps].map(|list| size_of(list)).append(rules.len().to_u32_wrap())
		places = tiles.join_map(|t| [t.x, t.z, size_of(t.bytes)])
		painted = rules.join_map(|r| [r.material, (r.?above ?? lowest).to_bits(), (r.?below ?? highest).to_bits(), (r.?steeper ?? -1).to_bits()])
		numbers = metres.concat(counts).concat(places).concat(painted)
		room = List.with_capacity(4 * numbers.len() + tiles.fold(0.U64, |sum, t| sum + t.bytes.len()))
		head = numbers.fold(room, |out, n| n.to_u64().append_le_bytes_to(out, 4) ?? [])
		Ok({ args: ["land"], input: tiles.fold(head, |out, t| out.concat(t.bytes)) })
	}

	## The files of a land from the output of its run. `pack`: the name of the pack, `folder`: its folder.
	baked : { pack : Str, folder : Str }, Land.Spec, List(Land.File), List(U8) -> Try(Land.Baked, Land.Problem)
	baked = |{ pack, folder }, land, files, output| {
		word = |n| U32.from_le_bytes(output, 4 * n) ?? 0
		size = |n| word(n).to_u64()
		# The tool gives only the status and a number when something is wrong.
		if output.len() < 16 {
			return Err(problem_of(land, files, word(0), size(1)))
		}
		(index_len, count) = (size(2), size(3))
		index_at = 16 + 4 * count
		index = output.sublist({ start: index_at, len: index_len })
		index_word = |n| U32.from_le_bytes(index, 4 * n) ?? 0
		base = "${pack}/"
		(cells, _) = List.repeat({}, count).fold_with_index(
			(List.with_capacity(count + 1), index_at + index_len),
			|(list, at), _, n| {
				len = size(4 + n)
				path = "${base}${hex(index_word(8 + 6 * n + 1))}${hex(index_word(8 + 6 * n))}.cells"
				# Equal files, such as those of a flat sea, have the same name.
				next = if (list.any(|f| f.path == path)) list else list.append({ path, bytes: output.sublist({ start: at, len }) })
				(next, at + len)
			},
		)
		path = "${base}${hex(checksum(index))}.land"
		own = Names.value(land.file.drop_prefix("${folder}/").drop_suffix(".png"))
		Ok({ name: own, from: land.file, path, edge: F32.from_bits(index_word(2)), levels: index_word(3), files: cells.append({ path, bytes: index }) })
	}
}

lowest : F32
lowest = -1e30

highest : F32
highest = 1e30

size_of : List(a) -> U32
size_of = |list| list.len().to_u32_wrap()

# Whether `path` is the file `name`, or lies in the folder `name`.
under : Str, Str -> Bool
under = |name, path| path == name or path.starts_with("${name}/")

Tile : { x : U32, z : U32, path : Str, bytes : List(U8) }

# The tiles of a picture, row by row.
tiles_of : Str, List(Land.File) -> Try(List(Tile), Land.Problem)
tiles_of = |name, files|
	match files.keep_if(|f| under(name, f.path)) {
		[] => Err({ file: "", text: "A land names `${name}`, which does not exist." })
		[{ path, bytes }] if path == name => Ok([{ x: 0, z: 0, path, bytes }])
		list => {
			tiles = list.map_try(
				|{ path, bytes }|
					match path.drop_prefix("${name}/").drop_suffix(".png").split_on("_").map(U32.from_str) {
						[Ok(x), Ok(z)] if path.ends_with(".png") => Ok({ x, z, path, bytes })
						_ => Err({ file: path, text: "The files in the folder of a land are tiles, named by column and row such as `3_0.png`." })
					},
			)?
			Ok(tiles.sort_with(|a, b| if (a.z < b.z or (a.z == b.z and a.x < b.x)) Before else if (a.z == b.z and a.x == b.x) Same else After))
		}
	}

# The codes of `Status` in land.zig.
problem_of : Land.Spec, List(Land.File), U32, U64 -> Land.Problem
problem_of = |{ file, how }, files, code, n| {
	map = match how.?paint {
		Ok(Map(name)) => name
		_ => file
	}
	tile = |name, i| match tiles_of(name, files) {
		Ok(tiles) => tiles.get(i).map_ok(|t| t.path) ?? name
		Err(_) => name
	}
	match code {
		1 => { file: tile(file, n), text: "This is not a PNG with 16 bits. Heights need them: with 8 bits the ground has steps." }
		2 => { file: tile(map, n), text: "This is not a PNG." }
		3 => { file, text: "Tile ${(n + 1).to_str()} of `${file}` or `${map}` has another size than the first one." }
		4 => { file, text: "The tiles of `${file}` or `${map}` do not fill a rectangle: place ${(n + 1).to_str()}, row by row, has none or two." }
		5 => { file: map, text: "The materials do not have as many texels as the heights." }
		6 => { file: map, text: "A texel has a material above 63." }
		_ => { file, text: "The heights, `spacing`, `error` or the size of this land are past the limits. `high` is not under `low`, `spacing` and `error` are above 0, a world has at most 268 million texels, and a height at most 4 million times twice the `error`." }
	}
}

# FNV-1a, 32 bits.
checksum : List(U8) -> U32
checksum = |bytes| bytes.fold(0x811C_9DC5.U32, |h, b| h.bitwise_xor(b.to_u32()).times_wrap(0x0100_0193))

hex : U32 -> Str
hex = |n| {
	digit = |shift| {
		d = n.shr_zf_wrap(shift).bitwise_and(15).to_u8_wrap()
		if (d < 10) '0' + d else 'a' + d - 10
	}
	Str.from_utf8([28, 24, 20, 16, 12, 8, 4, 0].map(digit)) ?? ""
}

# Tests.

vale : Land.Spec
vale = { file: "art/vale/vale", how: { low: 0, high: 400, spacing: 2, paint: Rules([{ material: 5, above: 92 }, { material: 4, steeper: 0.5 }]) } }

vale_files : List(Land.File)
vale_files = [{ path: "art/vale/vale/1_0.png", bytes: [2, 2] }, { path: "art/vale/vale/0_0.png", bytes: [1] }, { path: "art/vale/tree.glb", bytes: [9] }]

words : List(U32) -> List(U8)
words = |list| list.fold([], |out, n| n.to_u64().append_le_bytes_to(out, 4) ?? [])

bits : List(F32) -> List(U32)
bits = |list| list.map(|x| x.to_bits())

expect {
	{ args, input } = Land.run(vale, vale_files) ?? { args: [], input: [] }
	places : List(U32)
	places = [2, 0, 2, 0, 0, 1, 1, 0, 2]
	rules : List(U32)
	rules = [5].concat(bits([92, 1e30, -1])).concat([4]).concat(bits([-1e30, 1e30, 0.5]))
	args == ["land"] and input == words(bits([0, 400, 2, 0.0625]).concat(places).concat(rules)).concat([1, 2, 2])
}

expect vale_files.map(|f| Land.owns(vale, f.path)) == [True, True, False] and Land.owns({ ..vale, how: { ..vale.how, paint: Map("art/vale/ground.png") } }, "art/vale/ground.png")

# The files get the names of the index, and two equal ones are one file.
expect {
	index = words([0x444E_414C, 1, (F32.to_bits(64)), 2, 0, 0, 1, 1, 0xAB, 1, 0, 0, 0, 0, 0xAB, 1, 0, 0, 0, 0])
	output = words([0, 0, index.len().to_u32_wrap(), 2, 3, 3]).concat(index).concat([7, 7, 7, 7, 7, 7])
	match Land.baked({ pack: "vale", folder: "art/vale" }, vale, vale_files, output) {
		Ok({ name, path, edge, levels, files, from: _ }) => {
			paths = files.map(|f| f.path)
			name == "vale" and edge.to_bits() == (F32.to_bits(64)) and levels == 2 and paths == ["vale/00000001000000ab.cells", path] and path.ends_with(".land")
				and files.map(|f| f.bytes) == [[7, 7, 7], index]
		}
		Err(_) => False
	}
}

# A mistake names the file that it is about.
expect {
	at = |code, n| match Land.baked({ pack: "vale", folder: "art/vale" }, vale, vale_files, words([code, n])) {
		Err(p) => p.file
		Ok(_) => "no problem"
	}
	missing = |files| match Land.run(vale, files) {
		Err(p) => "${p.file}: ${p.text}"
		Ok(_) => ""
	}
	at(1, 1) == "art/vale/vale/1_0.png" and at(7, 0) == "art/vale/vale" and missing([]).contains("does not exist")
		and missing([{ path: "art/vale/vale/a.png", bytes: [] }]).starts_with("art/vale/vale/a.png: ")
}
