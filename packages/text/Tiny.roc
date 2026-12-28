import Art
import Script
import Sheet
import Shelf

## The built-in text source: a pixel font for ASCII and the icons, as distance fields. It
## answers a `Sheet.Request` like the text engine of a host, so all text takes one path.
##
## The unit is a pixel of the font. An em has 10 units, a character advances by 6, and an icon
## by 12. Any other character is drawn as a box.
Tiny :: [].{

	## The code point of icon 0, in the private use area.
	first_icon : U32
	first_icon = 0xE000

	raster : Sheet.Request -> { sheet : Sheet.Data, pixels : List(U8) }
	raster = |r| {
		# The lines of the art have no meaning.
		letters = Art.letters.replace_each("\n", "").to_utf8()
		icons = Art.icons.map(|art| art.to_utf8())
		unit = r.px.max(10).to_f32() / 10
		spread = r.spread.max(1)
		boxes = r.texts.map(|text| box_of(grid_of(letters, icons, text), unit, spread))
		side = side_for(boxes)
		(_, places) = boxes.fold(
			(Shelf.new(side), List.with_capacity(boxes.len())),
			|(s, all), b| {
				(s2, at) = s.put({ width: b.w, height: b.h }) ?? (s, { layer: 0, x: 0, y: 0 })
				(s2, all.append({ ..at, y: at.y + at.layer * (side + 1) }))
			},
		)
		height = boxes.map2(places, |b, at| at.y + b.h).fold(1, |a, b| a.max(b))
		var $pixels = List.repeat(0.U8, side.to_u64() * height.to_u64())
		var $i = 0.U64
		while $i < boxes.len() {
			match (boxes.get($i), places.get($i)) {
				(Ok(b), Ok(at)) => {
					$pixels = paint($pixels, b, unit, spread, side.to_u64() * at.y.to_u64() + at.x.to_u64(), side.to_u64(), 0)
				}
				_ => {}
			}
			$i = $i + 1
		}
		glyphs = boxes.map2(places, |b, at| { x: at.x, y: at.y, w: b.w, h: b.h, left: 0 - spread.to_f32(), top: b.grid.up.to_f32() * unit + spread.to_f32(), advance: b.grid.advance.to_f32() * unit })
		{ sheet: { width: side, height, ascent: 8 * unit, descent: 2 * unit, glyphs, kerns: [] }, pixels: $pixels }
	}
}

# The pixels of a text: `rows` rows of `cols`, 1 for ink. `up` rows lie above the baseline.
Grid : { cols : U64, rows : U64, up : U64, advance : U64, ink : List(U8) }

Patch : { grid : Grid, w : U32, h : U32 }

Shape : { cols : U64, rows : U64, up : U64, at : U64, art : [Letter, Icon(List(U8)), Unknown] }

shape_of : List(List(U8)), U32 -> Shape
shape_of = |icons, p|
	if p >= 32 and p < 127 {
		{ cols: 5, rows: 9, up: 7, at: 9 * (p.to_u64() - 32), art: Letter }
	} else {
		match icons.get(p.to_u64() - Tiny.first_icon.to_u64().min(p.to_u64())) {
			Ok(rows) if p >= Tiny.first_icon => { cols: 11, rows: 11, up: 9, at: 0, art: Icon(rows) }
			_ => { cols: 5, rows: 9, up: 7, at: 0, art: Unknown }
		}
	}

has_ink : List(U8), Shape, U64, U64 -> Bool
has_ink = |letters, s, x, y|
	match s.art {
		Letter => {
			digit = letters.get(s.at + y) ?? 48
			row = if (digit < 58) digit - 48 else digit - 55
			row.shr_zf_wrap(4 - x.to_u8_wrap()).bitwise_and(1) == 1
		}
		# A row of the art has 11 pixels and a line end.
		Icon(rows) => rows.get(12 * y + x) == Ok(35)
		Unknown => y < 7 and (x == 0 or x == 4 or y == 0 or y == 6)
	}

grid_of : List(U8), List(List(U8)), Str -> Grid
grid_of = |letters, icons, text| {
	shapes = Script.code_points(text).map(|p| shape_of(icons, p))
	advance = shapes.fold(0, |n, s| n + s.cols + 1)
	up = shapes.fold(7, |n, s| n.max(s.up))
	(cols, rows) = (advance.max(1) - 1, up + 2)
	var $ink = List.repeat(0.U8, cols * rows)
	var $left = 0.U64
	for s in shapes {
		var $y = 0.U64
		while $y < s.rows {
			var $x = 0.U64
			while $x < s.cols {
				if has_ink(letters, s, $x, $y) {
					$ink = $ink.set((up - s.up + $y) * cols + $left + $x, 1) ?? []
				}
				$x = $x + 1
			}
			$y = $y + 1
		}
		$left = $left + s.cols + 1
	}
	{ cols, rows, up, advance, ink: $ink }
}

box_of : Grid, F32, U32 -> Patch
box_of = |grid, unit, spread| {
	texels = |n| (n.to_f32() * unit).ceiling_to_u32_try() ?? 0
	{ grid, w: texels(grid.cols) + 2 * spread, h: texels(grid.rows) + 2 * spread }
}

# The side of a square that takes all boxes in rows: twice their area, and the widest box.
side_for : List(Patch) -> U32
side_for = |boxes| {
	area = boxes.fold(0.U64, |n, b| n + (b.w.to_u64() + 1) * (b.h.to_u64() + 1))
	var $side = 32.U32
	while $side.to_u64() * $side.to_u64() < 2 * area {
		$side = $side * 2
	}
	boxes.fold($side, |n, b| n.max(b.w).max(b.h))
}

# Write the field of `b` row by row from the pixel `at`.
paint : List(U8), Patch, F32, U32, U64, U64, U64 -> List(U8)
paint = |pixels, b, unit, spread, at, stride, i| {
	w = b.w.to_u64()
	if i >= w * b.h.to_u64() {
		pixels
	} else {
		centre = |n| (n.to_f32() + 0.5 - spread.to_f32()) / unit
		value = field(b.grid, centre(i % w), centre(i // w), spread.to_f32() / unit)
		paint(pixels.set(at + i // w * stride + i % w, value) ?? [], b, unit, spread, at, stride, i + 1)
	}
}

# The distance from (x, y) to the outline of the ink: 128 on it, 255 at `reach` inside of it.
field : Grid, F32, F32, F32 -> U8
field = |grid, x, y, reach| {
	(cx, cy) = (x.floor_to_i32_try() ?? 0, y.floor_to_i32_try() ?? 0)
	inside = is_inked(grid, cx, cy)
	r = reach.ceiling_to_i32_try() ?? 1
	var $best = reach * reach
	var $j = 0 - r
	while $j <= r {
		var $i = 0 - r
		while $i <= r {
			if is_inked(grid, cx + $i, cy + $j) != inside {
				dx = gap(x, cx + $i)
				dy = gap(y, cy + $j)
				$best = $best.min(dx * dx + dy * dy)
			}
			$i = $i + 1
		}
		$j = $j + 1
	}
	part = 127 * F32.sqrt($best) / reach
	(if (inside) 128 + part else 128 - part).round_to_u8_try() ?? 0
}

# The distance from `x` to the pixel from `cell` to `cell + 1` along one axis.
gap : F32, I32 -> F32
gap = |x, cell| (cell.to_f32() - x).max(x - cell.to_f32() - 1).max(0)

is_inked : Grid, I32, I32 -> Bool
is_inked = |g, x, y| {
	(col, row) = (x.to_u64_wrap(), y.to_u64_wrap())
	col < g.cols and row < g.rows and g.ink.get(row * g.cols + col) == Ok(1)
}

# ------------------------------------------------------------ tests

drawn : U32, U32, List(Str) -> { sheet : Sheet.Data, pixels : List(U8) }
drawn = |px, spread, texts| Tiny.raster({ family: "", weight: 400, px, spread, ink: Field, texts, pairs: [] })

# The byte of glyph `i` at a texel of its box.
texel : { sheet : Sheet.Data, pixels : List(U8) }, U64, U32, U32 -> U8
texel = |d, i, x, y| {
	g = d.sheet.glyphs.get(i) ?? { x: 0, y: 0, w: 0, h: 0, left: 0, top: 0, advance: 0 }
	d.pixels.get(((g.y + y) * d.sheet.width + g.x + x).to_u64()) ?? 0
}

# "I" with 1 texel to a pixel of the font: the stem is column 2, and rows 1 to 5 have only it.
expect {
	d = drawn(10, 3, ["I"])
	d.sheet.glyphs.map(|g| (g.w, g.h, g.left, g.top, g.advance)) == [(11, 15, -3, 10, 6)] and texel(d, 0, 3 + 2, 3 + 3) > 128 and texel(d, 0, 3, 3 + 3) < 128 and texel(d, 0, 0, 14) == 1
}

# The stem of "L" is on the left.
expect {
	d = drawn(10, 3, ["L"])
	texel(d, 0, 3, 3 + 3) > 128 and texel(d, 0, 3 + 4, 3 + 3) < 128
}

# The field falls to both sides of an outline by the same steps.
expect {
	d = drawn(40, 4, ["\u(E006)"])
	side = [0.U32, 1, 2, 3, 4, 5].map(|x| texel(d, 0, x, 26))
	side == [17, 49, 80, 112, 144, 176]
}

# No box leaves the sheet, no two boxes share a texel, and the sheet has all of its pixels.
expect {
	d = drawn(23, 5, Script.units("Hello, World! {|}~ 0123456789 \u(E000)\u(E014)é").map(|u| u.text))
	{ width, height, .. } = d.sheet
	apart = |a, b| a.x + a.w <= b.x or b.x + b.w <= a.x or a.y + a.h <= b.y or b.y + b.h <= a.y
	d.pixels.len() == width.to_u64() * height.to_u64() and d.sheet.glyphs.all(|g| g.x + g.w <= width and g.y + g.h <= height) and d.sheet.glyphs.map_with_index(|g, i| (g, i)).all(|(g, i)| d.sheet.glyphs.drop_first(i + 1).all(|o| apart(g, o)))
}

# An icon is higher than a letter, and a text of several characters is one box.
expect drawn(10, 1, ["A", "\u(E000)", "AB", ""]).sheet.glyphs.map(|g| (g.w, g.h, g.top, g.advance)) == [(7, 11, 8, 6), (13, 13, 10, 12), (13, 11, 8, 12), (2, 11, 8, 0)]

# A character that the font lacks is a box, and so are code points around the icons.
expect {
	box = |t| drawn(10, 2, [t]).pixels
	box("é") == box("日") and box("\u(DFF)") == box("\u(E015)") and box("é") != box("e") and box("é") != box(" ")
}

# Bad sizes are raised.
expect drawn(0, 0, ["A"]).sheet == drawn(10, 1, ["A"]).sheet

expect drawn(10, 1, []).sheet.glyphs.is_empty()
