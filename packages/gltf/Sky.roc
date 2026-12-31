import math.Math

## The light of a sky from a panorama: a `.hdr` file (Radiance), with the horizon in the middle row,
## north (-z) in the middle column and east (+x) right of it. `Stage.sky` takes the result.
##
## | Bytes | What |
## | --- | --- |
## | 144 | the matte light: 9 colours as 4 `F32`, for 1, y, z, x, xy, yz, 3zz - 1, xz and xx - yy of the normal |
## | 174,080 | the reflections: 4 levels of 128, 64, 32 and 16 texels a side, as 4 half floats, for the roughness 0, 1/4, 1/2 and 1 |
##
## A level is an octahedron, unfolded into a square with up in its middle. At each side, 1/32 of the
## square is a border that repeats what is over the edge, so the filter of the GPU sees no edge in any level.
Sky :: [].{

	bake : List(U8) -> Try(List(U8), [Refused(Str)])
	bake = |file| Ok(Sky.of(without_sun(read(file, 256)?), 128))

	## `side`: of level 0. The most rough levels take a coarser grid, because their light is smooth.
	of : Sky.Grid, U64 -> List(U8)
	of = |sky, side| {
		(fine, coarse) = (points(halved(sky)), points(halved(halved(sky))))
		first = square(side, |b, x, y, z| texel(b, seen(sky, x, y, z)))
		[(2, fine, 0.25), (4, coarse, 0.5), (8, coarse, 1)].fold(
			matte(points(sky)).concat(first),
			|out, (part, list, rough)| out.concat(square(side // part, |b, x, y, z| texel(b, mirrored(list, rough, x, y, z)))),
		)
	}

	## Linear colours, r, g and b, in rows from the top. The width is twice the height.
	Grid : { width : U64, light : List(F32) }
}

Colour : { r : F32, g : F32, b : F32 }

# A texel of a grid: the direction to it, the part of the sphere that it covers, and its light.
Point : { x : F32, y : F32, z : F32, part : F32, r : F32, g : F32, b : F32 }

pi : F32
pi = 3.14159265

# ---- The file

refused : Str -> [Refused(Str)]
refused = |text| Refused(text)

# The picture in cells: each is the mean of its texels.
read : List(U8), U64 -> Try(Sky.Grid, [Refused(Str)])
read = |file, most| {
	{ width, height, at } = head(file)?
	if width != 2 * height or width < 64 or width > 16384 {
		return Err(refused("the panorama has ${width.to_str()} x ${height.to_str()} pixels. The width must be twice the height, from 64 to 16384"))
	}
	wide = if (width >= most) most else 64
	high = wide // 2
	var $sums = List.repeat(0.F32, 3 * wide * high)
	var $counts = List.repeat(0.F32, wide * high)
	var $at = at
	var $y = 0.U64
	while $y < height {
		(row, next) = row_at(file, $at, width)?
		cells = $y * high // height * wide
		var $x = 0.U64
		while $x < width {
			cell = cells + $x * wide // width
			scale = power(row.get(3 * width + $x) ?? 0)
			$sums = plus($sums, 3 * cell, scale * (row.get($x) ?? 0).to_f32())
			$sums = plus($sums, 3 * cell + 1, scale * (row.get(width + $x) ?? 0).to_f32())
			$sums = plus($sums, 3 * cell + 2, scale * (row.get(2 * width + $x) ?? 0).to_f32())
			$counts = plus($counts, cell, 1)
			$x = $x + 1
		}
		$at = next
		$y = $y + 1
	}
	counts = $counts
	Ok({ width: wide, light: $sums.map_with_index(|sum, i| sum / (counts.get(i // 3) ?? 1)) })
}

plus : List(F32), U64, F32 -> List(F32)
plus = |list, i, more| {
	old = list.get(i) ?? 0
	list.set(i, old + more) ?? []
}

# The scale of the bytes r, g and b of a texel, from its fourth byte.
power : U8 -> F32
power = |e| if (e < 10) 0 else F32.from_bits((e.to_u32() - 9) * 8388608)

# The lines of text, an empty line, and the size.
head : List(U8) -> Try({ width : U64, height : U64, at : U64 }, [Refused(Str)])
head = |file| {
	broken = refused("the file is no Radiance panorama (`.hdr`)")
	if !file.starts_with("#?".to_utf8()) {
		return Err(broken)
	}
	text = file.take_first(65536)
	var $at = 0.U64
	while $at < text.len() and !(text.get($at) == Ok(10) and text.get($at + 1) == Ok(10)) {
		$at = $at + 1
	}
	line = text.drop_first($at + 2)
	end = line.find_first_index(|b| b == 10) ? |_| broken
	size = Str.from_utf8(line.take_first(end)) ? |_| broken
	match size.split_on(" ") {
		["-Y", high, "+X", wide] => {
			height = U64.from_str(high) ? |_| broken
			width = U64.from_str(wide) ? |_| broken
			Ok({ width, height, at: $at + 2 + end + 1 })
		}
		_ => Err(refused("the rows of the panorama are not from the top to the bottom and from left to right. Save it again with another program"))
	}
}

# The bytes of a row, all r, then all g, all b and all exponents, and the place of the next row.
row_at : List(U8), U64, U64 -> Try((List(U8), U64), [Refused(Str)])
row_at = |file, at, width| {
	short = refused("the panorama ends before its last row")
	byte = |i| file.get(i) ?? 0
	packed = byte(at) == 2 and byte(at + 1) == 2 and byte(at + 2).to_u64() * 256 + byte(at + 3).to_u64() == width
	if !packed {
		if byte(at) == 1 and byte(at + 1) == 1 and byte(at + 2) == 1 {
			return Err(refused("the panorama has the old packing of 1990. Save it again with another program"))
		}
		if at + 4 * width > file.len() {
			return Err(short)
		}
		part = |list, i| list.concat(List.repeat({}, width).map_with_index(|_, x| byte(at + 4 * x + i)))
		return Ok(([0, 1, 2, 3].fold(List.with_capacity(4 * width), part), at + 4 * width))
	}
	var $row = List.with_capacity(4 * width)
	var $at = at + 4
	while $row.len() < 4 * width {
		count = byte($at).to_u64()
		if count == 0 or $at + 1 >= file.len() {
			return Err(short)
		}
		if count > 128 {
			$row = $row.concat(List.repeat(byte($at + 1), count - 128))
			$at = $at + 2
		} else {
			$row = $row.concat(file.sublist({ start: $at + 1, len: count }))
			$at = $at + 1 + count
		}
	}
	if ($row.len() == 4 * width and $at <= file.len()) Ok(($row, $at)) else Err(short)
}

# ---- The light

# The sun is a light of its own in `Stage`, so no place of the map is brighter than 16 times the mean.
without_sun : Sky.Grid -> Sky.Grid
without_sun = |sky| {
	list = points(sky)
	most = 16 * list.fold(0.F32, |sum, p| sum + p.part * grey(p.r, p.g, p.b))
	light = list.fold(List.with_capacity(sky.light.len()), |out, p| {
		scale = if (grey(p.r, p.g, p.b) > most) most / grey(p.r, p.g, p.b) else 1
		out.append(p.r * scale).append(p.g * scale).append(p.b * scale)
	})
	{ ..sky, light }
}

grey : F32, F32, F32 -> F32
grey = |r, g, b| 0.2126 * r + 0.7152 * g + 0.0722 * b

# The parts of all points are 1 together.
points : Sky.Grid -> List(Point)
points = |{ width, light }| {
	height = width // 2
	turns = List.repeat({}, width).map_with_index(|_, x| 2 * pi * ((x.to_f32() + 0.5) / width.to_f32() - 0.5)).map(|a| (Math.sin(a), -Math.cos(a)))
	levels = List.repeat({}, height).map_with_index(|_, y| pi * (0.5 - (y.to_f32() + 0.5) / height.to_f32())).map(|a| (Math.sin(a), Math.cos(a)))
	all = width.to_f32() * levels.fold(0.F32, |sum, (_, flat)| sum + flat)
	value = |i| light.get(i) ?? 0
	List.repeat({}, width * height).map_with_index(|_, i| {
		(up, flat) = levels.get(i // width) ?? (0, 0)
		(east, south) = turns.get(i % width) ?? (0, 0)
		{ x: east * flat, y: up, z: south * flat, part: flat / all, r: value(3 * i), g: value(3 * i + 1), b: value(3 * i + 2) }
	})
}

# The grid with half the side, each cell the mean of 4.
halved : Sky.Grid -> Sky.Grid
halved = |{ width, light }| {
	wide = width // 2
	value = |i| light.get(i) ?? 0
	mean = |_, i| {
		(cell, c) = (i // 3, i % 3)
		from = 3 * (cell // wide * 2 * width + cell % wide * 2) + c
		0.25 * (value(from) + value(from + 3) + value(from + 3 * width) + value(from + 3 * width + 3))
	}
	{ width: wide, light: List.repeat({}, 3 * wide * (wide // 2)).map_with_index(mean) }
}

# The light from a direction, blended from 4 cells.
seen : Sky.Grid, F32, F32, F32 -> Colour
seen = |{ width, light }, x, y, z| {
	height = width // 2
	across = (Math.atan2({ x: -z, y: x }) / (2 * pi) + 0.5) * width.to_f32() - 0.5 + width.to_f32()
	down = ((0.5 - Math.atan2({ x: Math.sqrt(x * x + z * z), y }) / pi) * height.to_f32() - 0.5).max(0)
	(left, top) = (across.to_u64_wrap(), down.to_u64_wrap())
	(right_part, low_part) = (across - left.to_f32(), down - top.to_f32())
	cell = |i, j, c| light.get(3 * ((top + j).min(height - 1) * width + (left + i) % width) + c) ?? 0
	mixed = |c| (1 - low_part) * ((1 - right_part) * cell(0, 0, c) + right_part * cell(1, 0, c)) + low_part * ((1 - right_part) * cell(0, 1, c) + right_part * cell(1, 1, c))
	{ r: mixed(0), g: mixed(1), b: mixed(2) }
}

# The light that a surface reflects to an eye straight above it: the mean of the sky with the weight
# of GGX. Karis, "Real Shading in Unreal Engine 4", 2013, with a sum in place of samples.
mirrored : List(Point), F32, F32, F32, F32 -> Colour
mirrored = |list, rough, x, y, z| {
	less = rough * rough * rough * rough - 1
	sum = list.fold({ r: 0, g: 0, b: 0, all: 0 }, |s, p| {
		facing = x * p.x + y * p.y + z * p.z
		if facing <= 0 {
			s
		} else {
			d = 0.5 * (1 + facing) * less + 1
			part = p.part * facing / (d * d)
			{ r: s.r + part * p.r, g: s.g + part * p.g, b: s.b + part * p.b, all: s.all + part }
		}
	})
	{ r: sum.r / sum.all, g: sum.g / sum.all, b: sum.b / sum.all }
}

# The light on a matte surface as 9 colours. Ramamoorthi and Hanrahan, "An Efficient Representation
# for Irradiance Environment Maps", 2001. A white sky gives 1.
matte : List(Point) -> List(U8)
matte = |list| {
	terms : List((Point -> F32))
	terms = [
		|_| 1,
		|p| 2 * p.y,
		|p| 2 * p.z,
		|p| 2 * p.x,
		|p| 3.75 * p.x * p.y,
		|p| 3.75 * p.y * p.z,
		|p| 0.3125 * (3 * p.z * p.z - 1),
		|p| 3.75 * p.x * p.z,
		|p| 0.9375 * (p.x * p.x - p.y * p.y),
	]
	terms.fold([], |out, term| {
		sum = list.fold({ r: 0, g: 0, b: 0 }, |s, p| {
			part = p.part * term(p)
			{ r: s.r + part * p.r, g: s.g + part * p.g, b: s.b + part * p.b }
		})
		[sum.r, sum.g, sum.b, 0].fold(out, |b, v| b.concat(four(v.to_bits())))
	})
}

four : U32 -> List(U8)
four = |n| [n.to_u8_wrap(), n.shr_zf_wrap(8).to_u8_wrap(), n.shr_zf_wrap(16).to_u8_wrap(), n.shr_zf_wrap(24).to_u8_wrap()]

# ---- The square

# The texels of a level: `f` appends each one from its direction.
square : U64, (List(U8), F32, F32, F32 -> List(U8)) -> List(U8)
square = |side, f| List.repeat({}, side * side).fold_with_index(
	List.with_capacity(8 * side * side),
	|out, _, i| {
		place = |n| ((n.to_f32() + 0.5) / side.to_f32() * 2 - 1) / 0.9375
		(x, y, z) = direction(place(i % side), place(i // side))
		f(out, x, y, z)
	},
)

# The direction of a place in the square, whose sides are at -1 and 1. A place beyond a side is the
# one that is there when the square is folded.
direction : F32, F32 -> (F32, F32, F32)
direction = |a, b| {
	(a1, b1) = if (a.abs() > 1) (sign(a) * 2 - a, -b) else (a, b)
	(p, q) = if (b1.abs() > 1) (-a1, sign(b1) * 2 - b1) else (a1, b1)
	y = 1 - p.abs() - q.abs()
	(x, z) = if (y >= 0) (p, q) else ((1 - q.abs()) * sign(p), (1 - p.abs()) * sign(q))
	length = Math.sqrt(x * x + y * y + z * z)
	(x / length, y / length, z / length)
}

sign : F32 -> F32
sign = |v| if (v < 0) -1 else 1

texel : List(U8), Colour -> List(U8)
texel = |out, c| [half(c.r), half(c.g), half(c.b), 0x3C00].fold(out, |b, n| b.append(n.to_u8_wrap()).append(n.shr_zf_wrap(8).to_u8_wrap()))

# The nearest half float of a number from 0 on.
half : F32 -> U32
half = |v| {
	if v >= 65504 {
		0x7BFF
	} else if v < 0.00006103515625 {
		(v * 16777216 + 0.5).to_u32_wrap()
	} else {
		(v.to_bits() + 0x1000).shr_zf_wrap(13) - 0x1C000
	}
}

# ---- Tests

expect [0, 1, 0.5, 2, 65504, 100000, 0.00006103515625, 0.000000059604645, 0.7].map(half) == [0, 0x3C00, 0x3800, 0x4000, 0x7BFF, 0x7BFF, 0x0400, 1, 0x399A]

# A sky with one colour for each direction.
painted : U64, (Point -> Colour) -> Sky.Grid
painted = |width, f| {
	light = points({ width, light: [] }).fold([], |out, p| {
		c = f(p)
		out.append(c.r).append(c.g).append(c.b)
	})
	{ width, light }
}

near : F32, F32, F32 -> Bool
near = |a, b, most| (a - b).abs() <= most

# A white sky is white in each level, and its matte light is 1 in each direction.
expect {
	bytes = Sky.of(painted(64, |_| { r: 1, g: 1, b: 1 }), 16)
	number = |i| F32.from_bits(U32.from_le_bytes(bytes, 4 * i) ?? 0)
	texels = List.repeat({}, 16 * 16 + 8 * 8 + 4 * 4 + 2 * 2).map_with_index(|_, i| U64.from_le_bytes(bytes, 144 + 8 * i) ?? 0)
	bytes.len() == 144 + 8 * 340
		and texels.all(|t| t == 0x3C00_3C00_3C00_3C00)
		and near(number(0), 1, 0.0001)
		and List.repeat({}, 32).map_with_index(|_, i| number(4 + i)).all(|v| near(v, 0, 0.003) or v == 0)
}

# The directions of the square: up is in the middle, down is in the corners, and what is beyond a side
# is what is there when the square is folded.
expect {
	is = |(x, y, z), (a, b, c)| near(x, a, 0.0001) and near(y, b, 0.0001) and near(z, c, 0.0001)
	is(direction(0, 0), (0, 1, 0)) and is(direction(1, 1), (0, -1, 0)) and is(direction(1, 0), (1, 0, 0)) and is(direction(0, -1), (0, 0, -1))
		and [(1.1, 0.3), (-1.1, 0.3), (0.3, 1.1), (0.3, -1.1)].all(|(a, b)| {
			inside = if (a.abs() > 1) direction(sign(a) * 0.9, -b) else direction(-a, sign(b) * 0.9)
			is(direction(a, b), inside)
		})
}

# Red is east, green is up and blue is south, in the picture, in the matte light and in a rough
# reflection.
expect {
	sky = painted(64, |p| { r: p.x.max(0), g: p.y.max(0), b: p.z.max(0) })
	list = points(halved(sky))
	(east, up, south) = (seen(sky, 1, 0, 0), seen(sky, 0, 1, 0), seen(sky, 0, 0, 1))
	rough = |x, y, z| mirrored(list, 0.5, x, y, z)
	bytes = matte(list)
	number = |i| F32.from_bits(U32.from_le_bytes(bytes, 4 * i) ?? 0)
	near(east.r, 1, 0.01) and east.g < 0.05 and east.b < 0.05
		and near(up.g, 1, 0.01) and up.r < 0.05
		and near(south.b, 1, 0.01) and south.r < 0.05
		and rough(1, 0, 0).r > 0.8 and rough(-1, 0, 0).r < 0.05 and rough(0, 1, 0).g > 0.8 and rough(0, 0, 1).b > 0.8
		# The light of max(0, x) on a face to the east is 2/3 of the sky, and 0 on one to the west. The 9 numbers miss it by less than 0.05.
		and near(number(0) + number(12) - number(24) + number(32), 0.6667, 0.05)
		and near(number(0) - number(12) - number(24) + number(32), 0, 0.05)
}

# The sun is not in the map: its texel has 16 times the mean.
expect {
	sky = painted(64, |p| if (p.x > 0.99 and p.y.abs() < 0.06 and p.z > 0) { r: 5000, g: 5000, b: 5000 } else { r: 1, g: 1, b: 1 })
	most = without_sun(sky).light.fold(0.F32, |a, b| a.max(b))
	mean = points(sky).fold(0.F32, |sum, p| sum + p.part * p.r)
	file = hdr(Bool.False)
	bright = file.set(file.len() - 5, 160) ?? []
	near(most, 16 * mean, 0.01 * most) and most < 5000
		and Sky.bake(bright) != read(bright, 256).map_ok(|g| Sky.of(g, 128)) and Sky.bake(file) == read(file, 256).map_ok(|g| Sky.of(g, 128))
}

# The file: a packed picture and a plain one with equal texels give the same grid.
hdr : Bool -> List(U8)
hdr = |packed| {
	row = |y| {
		if packed {
			run = |v| [192, v]
			[2, 2, 0, 64].concat(run(128)).concat([64].concat(List.repeat({}, 64).map_with_index(|_, x| x.to_u8_wrap()))).concat(run(y)).concat(run(129))
		} else {
			List.repeat({}, 64).map_with_index(|_, x| [128, x.to_u8_wrap(), y, 129]).fold([], |out, t| out.concat(t))
		}
	}
	List.repeat({}, 32).map_with_index(|_, y| row(y.to_u8_wrap())).fold("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 32 +X 64\n".to_utf8(), |out, r| out.concat(r))
}

expect {
	(a, b) = (read(hdr(Bool.True), 256), read(hdr(Bool.False), 256))
	match (a, b) {
		(Ok(p), Ok(q)) => p == q and p.width == 64 and p.light.sublist({ start: 3 * (64 * 5 + 7), len: 3 }) == [1, 7 / 128, 5 / 128]
		_ => Bool.False
	}
}

expect {
	text = |file| match Sky.bake(file) {
		Ok(_) => ""
		Err(Refused(t)) => t
	}
	whole = hdr(Bool.True)
	flat = "#?RGBE\n\n-Y 64 +X 64\n".to_utf8()
	text([1, 2]).contains("no Radiance") and text(whole.drop_last(1)).contains("ends before") and text(hdr(Bool.False).drop_last(1)).contains("ends before") and text(flat).contains("twice the height")
		and text("#?RGBE\n\n+Y 32 +X 64\n".to_utf8()).contains("from the top") and text(whole.take_first(20)).contains("no Radiance")
}
