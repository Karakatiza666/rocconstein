import math.Vec3

## The names of the cells of a world. A cell of level `l` has the edge `edge * 2^l`, where `edge`
## is the edge of level 0. `y` is 0 in a flat world.
Grid :: [].{
	Cell : { x : I32, y : I32, z : I32, level : U32 }

	## One number for a cell. Keys sort by level, then y, z and x. 20 bits for each axis and 4 for
	## the level: x, y and z from -524,288 to 524,287, levels 0 to 15.
	key : Grid.Cell -> U64
	key = |c| c.level.to_u64() * 0x1000_0000_0000_0000 + biased(c.y) * 0x100_0000_0000 + biased(c.z) * 0x10_0000 + biased(c.x)

	from_key : U64 -> Grid.Cell
	from_key = |k| {
		x: unbiased(k % 0x10_0000),
		y: unbiased(k // 0x100_0000_0000 % 0x10_0000),
		z: unbiased(k // 0x10_0000 % 0x10_0000),
		level: (k // 0x1000_0000_0000_0000).to_u32_wrap(),
	}

	## The cell of a level that holds a point. `edge`: of level 0. A point past the range of the
	## keys gives a cell at its border, and a point that is not a number gives the cell 0.
	cell_at : F32, U32, Vec3.Vec3 -> Grid.Cell
	cell_at = |edge, level, p| {
		size = edge * pow2(level).to_f32()
		{ x: index_of(p.x, size), y: index_of(p.y, size), z: index_of(p.z, size), level }
	}

	## The cell of the next coarser level that holds `c`.
	parent : Grid.Cell -> Grid.Cell
	parent = |c| { x: halve(c.x), y: halve(c.y), z: halve(c.z), level: c.level + 1 }

	## The corner of `c` with the least coordinates, relative to that corner of `from`. The
	## subtraction is on integers, so it is exact far from the origin. `edge`: of level 0.
	offset : F32, Grid.Cell, Grid.Cell -> Vec3.Vec3
	offset = |edge, c, from| {
		axis = |a, b| (a.to_i64() * pow2(c.level).to_i64() - b.to_i64() * pow2(from.level).to_i64()).to_f32() * edge
		{ x: axis(c.x, from.x), y: axis(c.y, from.y), z: axis(c.z, from.z) }
	}

	## `2^level`, for levels up to 15.
	pow2 : U32 -> I32
	pow2 = |level| if (level == 0) 1 else 2 * pow2(level - 1)
}

lowest : I32
lowest = -524288

highest : I32
highest = 524287

clamp : I32 -> I32
clamp = |v| if (v < lowest) lowest else if (v > highest) highest else v

biased : I32 -> U64
biased = |v| (clamp(v) - lowest).to_u32_wrap().to_u64()

unbiased : U64 -> I32
unbiased = |v| v.to_u32_wrap().to_i32_wrap() + lowest

index_of : F32, F32 -> I32
index_of = |v, size| clamp((v / size).floor_to_i32_try() ?? 0)

halve : I32 -> I32
halve = |v| if (v < 0) (v - 1) // 2 else v // 2

# ------------------------------------------------------------ tests

same : Grid.Cell, Grid.Cell -> Bool
same = |a, b| a == b

corners : List(Grid.Cell)
corners = [
	{ x: 0, y: 0, z: 0, level: 0 },
	{ x: -524288, y: 524287, z: -1, level: 15 },
	{ x: 524287, y: -524288, z: 1, level: 3 },
	{ x: 5, y: 0, z: -7, level: 1 },
]

expect corners.all(|c| same(Grid.from_key(Grid.key(c)), c))

# Keys sort by level, then y, z and x.
expect {
	key = |x, y, z, level| Grid.key({ x, y, z, level })
	key(9, 0, 0, 0) < key(-9, 0, 1, 0) and key(0, 0, 9, 0) < key(0, 1, -9, 0) and key(0, 9, 0, 0) < key(0, -9, 0, 1)
}

expect {
	at = |x| Grid.cell_at(32, 0, { x, y: 0, z: -0.5 })
	same(at(31.9), { x: 0, y: 0, z: -1, level: 0 }) and at(32).x == 1 and at(-32).x == -1 and at(-32.1).x == -2
}

expect Grid.cell_at(32, 2, { x: -1, y: 0, z: 129 }).x == -1 and Grid.cell_at(32, 2, { x: -1, y: 0, z: 129 }).z == 1

# Past the range of the keys a cell stays at the border.
expect Grid.cell_at(1, 0, { x: 10000000, y: -10000000, z: 0 }).x == 524287 and Grid.cell_at(1, 0, { x: 10000000, y: -10000000, z: 0 }).y == -524288

expect [-4, -3, -2, -1, 0, 1, 2, 3].map(|x| Grid.parent({ x, y: 0, z: 0, level: 0 }).x) == [-2, -2, -1, -1, 0, 0, 1, 1]

# The offset is exact at 500,000 cells, where `F32` positions are not.
expect {
	far = { x: 500000, y: 0, z: -500000, level: 0 }
	o = Grid.offset(32, { x: 250001, y: 0, z: -250000, level: 1 }, far)
	back = Grid.offset(32, far, { x: 250001, y: 0, z: -250000, level: 1 })
	o.x == 64 and o.y == 0 and o.z == 0 and back.x == -64 and back.z == 0
}
