import Grid

## The index of a world that a bake cut into files (hostlib/pack/land.zig of roc-boink has the
## format): which cells have land, and where the bytes of a cell are. A file has 8 x 8 cells of one
## level, in blocks of 4 x 4.
Land :: { edge : F32, levels : List(Land.Level), folder : Str, bytes : List(U8) }.{

	## Engine: the cells of a level that have land, and its first file in the index.
	Level : { x : I32, z : I32, end_x : I32, end_z : I32, first : U64 }

	## `at` and `len` in the file, and the bytes after decoding.
	Place : { path : Str, at : U64, len : U64, size : U64 }

	## `path`: that of the index. Its files are in the same folder.
	read : Str, List(U8) -> Try(Land, [BadIndex])
	read = |path, bytes| {
		word = |n| word_at(bytes, n)
		if word(0) != magic or word(1) != 1 or word(3) > 16 {
			return Err(BadIndex)
		}
		(first_x, first_z) = (word(4).to_i32_wrap(), word(5).to_i32_wrap())
		(end_x, end_z) = (first_x.plus_wrap(word(6).to_i32_wrap()), first_z.plus_wrap(word(7).to_i32_wrap()))
		is_whole = [first_x, first_z, end_x, end_z].all(|n| n >= -524288 and n <= 524288) and first_x < end_x and first_z < end_z
		if !is_whole {
			return Err(BadIndex)
		}
		{ levels, count } = List.repeat({}, word(3).to_u64()).fold_with_index(
			{ levels: [], count: 0 },
			|acc, _, n| {
				span = Grid.pow2(n.to_u32_wrap())
				up = |v| 0 - floor_div(0 - v, span)
				level = { x: floor_div(first_x, span), z: floor_div(first_z, span), end_x: up(end_x), end_z: up(end_z), first: acc.count }
				{ levels: acc.levels.append(level), count: acc.count + across(level) * (group(level.end_z - 1) - group(level.z) + 1).to_u64_wrap() }
			},
		)
		if bytes.len() != 32 + 24 * count {
			return Err(BadIndex)
		}
		folder = path.split_on("/").drop_last(1).map(|part| "${part}/")
		Ok({ edge: F32.from_bits(word(2)), levels, folder: Str.join_with(folder, ""), bytes })
	}

	## Of a cell of level 0, in metres.
	edge : Land -> F32
	edge = |land| land.edge

	level_count : Land -> U64
	level_count = |land| land.levels.len()

	## The keys of all cells with land, sorted, for `Cells.Config.only`.
	keys : Land -> List(U64)
	keys = |{ levels, .. }| levels.fold_with_index([], |list, level, n| level_keys(list, level, n.to_u32_wrap(), level.x, level.z))

	## Where the answer of a cell is. `NoLand`: it is outside the world.
	place : Land, Grid.Cell -> Try(Land.Place, [NoLand])
	place = |{ levels, folder, bytes, edge: _ }, cell| {
		level = levels.get(cell.level.to_u64()).map_err(|_| NoLand)?
		if cell.y != 0 or cell.x < level.x or cell.x >= level.end_x or cell.z < level.z or cell.z >= level.end_z {
			return Err(NoLand)
		}
		(file_x, file_z) = ((group(cell.x) - group(level.x)).to_u64_wrap(), (group(cell.z) - group(level.z)).to_u64_wrap())
		row = 8 + 6 * (level.first + file_z * across(level) + file_x)
		(x, z) = (cell.x.to_u32_wrap().bitwise_and(7).to_u64(), cell.z.to_u32_wrap().bitwise_and(7).to_u64())
		block = z // 4 * 2 + x // 4
		size = |n| word_at(bytes, row + 2 + n).to_u64()
		before = [0, 1, 2].fold(0.U64, |sum, n| if (n < block) sum + size(n) else sum)
		# Slice `n` of a block starts at its byte `2 * n`.
		start = 2 * (z % 4 * 4 + x % 4)
		if size(block) <= start {
			return Err(NoLand)
		}
		Ok({ path: "${folder}${hex(word_at(bytes, row + 1))}${hex(word_at(bytes, row))}.cells", at: before + start, len: size(block) - start, size: answer_bytes })
	}
}

# "LAND".
magic : U32
magic = 0x444E_414C

# A lane answer of the package `terrain`: 40 bytes, then `data_bytes` and `mesh_bytes` of `Terrain`.
answer_bytes : U64
answer_bytes = 23940

word_at : List(U8), U64 -> U32
word_at = |bytes, n| U32.from_le_bytes(bytes, 4 * n) ?? 0

floor_div : I32, I32 -> I32
floor_div = |a, b| if (a < 0) (a - b + 1) // b else a // b

# The column or row of the file of a cell.
group : I32 -> I32
group = |cell| floor_div(cell, 8)

# The files in a row of a level.
across : Land.Level -> U64
across = |{ x, end_x, .. }| (group(end_x - 1) - group(x) + 1).to_u64_wrap()

level_keys : List(U64), Land.Level, U32, I32, I32 -> List(U64)
level_keys = |list, level, n, x, z|
	if z == level.end_z {
		list
	} else if x == level.end_x {
		level_keys(list, level, n, level.x, z + 1)
	} else {
		level_keys(list.append(Grid.key({ level: n, x, y: 0, z })), level, n, x + 1, z)
	}

hex : U32 -> Str
hex = |n| {
	digit = |shift| {
		d = n.shr_zf_wrap(shift).bitwise_and(15).to_u8_wrap()
		if (d < 10) '0' + d else 'a' + d - 10
	}
	Str.from_utf8([28, 24, 20, 16, 12, 8, 4, 0].map(digit)) ?? ""
}

# Tests. A world of 10 x 3 cells from (-5, -1) on, with 2 levels. Level 0 has 2 x 2 files and level 1,
# from (-3, -1) to (3, 1), has 2 x 2. File `n` has the name n + 1 and blocks of 100 * n + 40 bytes and more.

test_index : List(U8)
test_index = {
	files = [0.U32, 1, 2, 3, 4, 5, 6, 7].join_map(|n| [n + 1, 0xAB, 100 * n + 40, 100 * n + 41, 100 * n + 42, 100 * n + 43])
	[magic, 1, F32.to_bits(32), 2, (-5.I32).to_u32_wrap(), (-1.I32).to_u32_wrap(), 10, 3].concat(files).fold([], |out, n| n.to_u64().append_le_bytes_to(out, 4) ?? [])
}

test_land : Land
test_land = Land.read("a/vale/x.land", test_index) ?? crash "the index of the test"

expect test_land.level_count() == 2 and test_land.edge().to_bits() == F32.to_bits(32)

expect {
	at = |level, x, z| match test_land.place({ level, x, y: 0, z }) {
		Ok({ path, at: from, len, size: _ }) => "${path} ${from.to_str()} ${len.to_str()}"
		Err(NoLand) => "none"
	}
	# Cell (-5, -1) is cell (3, 3) of block (0, 1) of its file. Cell (4, 1) is cell (0, 1) of block (1, 0) of the last file.
	at(0, -5, -1) == "a/vale/000000ab00000001.cells 111 12" and at(0, 4, 1) == "a/vale/000000ab00000004.cells 348 333"
		and at(1, 2, 0) == "a/vale/000000ab00000008.cells 4 736"
		and [at(0, 5, 1), at(0, -6, 0), at(0, 0, 2), at(0, 0, -2), at(1, 3, 0), at(2, 0, 0)].all(|t| t == "none")
}

# Each cell with a key has a place, and the keys are sorted.
expect {
	keys = test_land.keys()
	sorted = keys.fold({ last: 0, ok: True }, |s, key| { last: key, ok: s.ok and key > s.last }).ok
	keys.len() == 30 + 6 * 2 and sorted and keys.all(|key| test_land.place(Grid.from_key(key)).is_ok())
}

# A cut index and one of another version.
expect [test_index.drop_last(1), test_index.set(4, 2) ?? [], [], test_index.set(24, 0) ?? []].all(|bytes| Land.read("x.land", bytes).is_err())
