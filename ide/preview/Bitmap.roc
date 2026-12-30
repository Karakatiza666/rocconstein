## A BMP file that the window can show at once. The window decodes its pictures between two frames,
## so a large one would stop it. The pixels of a file come from the loader of the host, and only the
## small bitmap goes to the window.
Bitmap := { width : U64, height : U64, scale : Scale, file : List(U8) }.{

	## `Up(n)`: each pixel is a square of `n` by `n`. `Down(n)`: one pixel for `n` by `n`.
	Scale : [Same, Up(U64), Down(U64)]

	Picture : { width : U64, height : U64, rgba : List(U8) }

	## The box of one line of text in a sheet of distances (`TextRaster`, ink `Field`).
	Line : { x : U64, y : U64, w : U64, h : U64 }

	Sheet : { width : U64, distances : List(U8), lines : List(Line) }

	## The picture on a chequered ground, so that transparent parts show. No side is longer than
	## `most`. Pixels grow and shrink in whole steps, so that pixel art stays sharp.
	of_picture : Picture, U64 -> Bitmap
	of_picture = |{ width, height, rgba }, most| {
		scale = scale_of(width.max(height), most)
		(w, h) = match scale {
			Same => (width, height)
			Up(n) => (width * n, height * n)
			Down(n) => ((width // n).max(1), (height // n).max(1))
		}
		var $file = header(w, h)
		var $y = h
		while $y > 0 {
			$y = $y - 1
			var $x = 0.U64
			while $x < w {
				ground = if (($x // square + $y // square) % 2 == 0) 236.U32 else 204
				colour = match scale {
					Same => mixed(rgba, $y * width + $x, ground)
					Up(n) => mixed(rgba, $y // n * width + $x // n, ground)
					Down(n) => {
						# Four pixels of the block are enough to keep thin lines.
						(left, top) = ($x * n, $y * n)
						(right, bottom) = ((left + n // 2).min(width - 1), (top + n // 2).min(height - 1))
						mean(
							mean(mixed(rgba, top * width + left, ground), mixed(rgba, top * width + right, ground)),
							mean(mixed(rgba, bottom * width + left, ground), mixed(rgba, bottom * width + right, ground)),
						)
					}
				}
				$file = $file.append(colour.b.to_u8_wrap()).append(colour.g.to_u8_wrap()).append(colour.r.to_u8_wrap()).append(255)
				$x = $x + 1
			}
		}
		{ width: w, height: h, scale, file: $file }
	}

	## Lines of text below each other, black on white.
	of_text : List(Sheet) -> Bitmap
	of_text = |sheets| {
		lines = sheets.join_map(|s| s.lines.map(|line| (s, line)))
		width = lines.fold(1.U64, |m, (_, line)| m.max(line.w))
		height = lines.fold(0.U64, |m, (_, line)| m + line.h).max(1)
		var $file = header(width, height)
		for (sheet, line) in lines.rev() {
			var $y = line.h
			while $y > 0 {
				$y = $y - 1
				var $x = 0.U64
				while $x < width {
					distance = if ($x < line.w) sheet.distances.get((line.y + $y) * sheet.width + line.x + $x) ?? 0 else 0
					grey = 255 - ink(distance)
					$file = $file.append(grey).append(grey).append(grey).append(255)
					$x = $x + 1
				}
			}
		}
		{ width, height, scale: Same, file: if (lines.is_empty()) $file.append(255).append(255).append(255).append(255) else $file }
	}

	## The `spread` of the sheets for `of_text`, in pixels.
	spread : U32
	spread = 2
}

# The side of a square of the ground, in pixels.
square : U64
square = 8

Colour : { r : U32, g : U32, b : U32 }

mixed : List(U8), U64, U32 -> Colour
mixed = |rgba, pixel, ground| {
	at = 4 * pixel
	channel = |i| rgba.get(at + i).map_ok(|n| n.to_u32()) ?? 0
	alpha = channel(3)
	over = |i| (channel(i) * alpha + ground * (255 - alpha)) // 255
	{ r: over(0), g: over(1), b: over(2) }
}

mean : Colour, Colour -> Colour
mean = |a, b| { r: (a.r + b.r) // 2, g: (a.g + b.g) // 2, b: (a.b + b.b) // 2 }

scale_of : U64, U64 -> Bitmap.Scale
scale_of = |side, most| {
	if side > most {
		Down((side + most - 1) // most)
	} else {
		n = (most // side.max(1)).min(16)
		if (n > 1) Up(n) else Same
	}
}

# How black a pixel is: 128 is on the outline, and a pixel is 128 / spread steps.
ink : U8 -> U8
ink = |distance| {
	steps = distance.to_i32() * 2 * 255 // 128 - 2 * 255 + 128
	steps.max(0).min(255).to_u8_wrap()
}

# The headers of a file with 32 bits for a pixel and the top row first.
header : U64, U64 -> List(U8)
header = |width, height| {
	size = 4 * width * height
	words : List(U8), List(U64) -> List(U8)
	words = |bytes, numbers| numbers.fold(bytes, |out, n| n.append_le_bytes_to(out, 4) ?? out)
	name = List.with_capacity(54 + size).append('B').append('M')
	# The bottom row is first: a negative height, for the top row first, stops the window.
	# 0x20_0001: one plane of 32 bits.
	words(name, [54 + size, 0, 54, 40, width, height, 0x20_0001, 0, size, 2835, 2835, 0, 0])
}

pixel_of : Bitmap, U64, U64 -> List(U8)
pixel_of = |b, x, y| b.file.sublist({ start: 54 + 4 * ((b.height - 1 - y) * b.width + x), len: 3 })

expect header(3, 2).len() == 54
expect [scale_of(24, 640), scale_of(640, 640), scale_of(641, 640), scale_of(8192, 640), scale_of(400, 640)] == [Up(16), Same, Down(2), Down(13), Same]

# A red pixel and a transparent one, each a square of 16 by 16. The bytes are b, g, r.
expect {
	b = Bitmap.of_picture({ width: 2, height: 1, rgba: [255, 0, 0, 255, 9, 9, 9, 0] }, 64)
	(b.width, b.height, b.scale) == (32, 16, Up(16)) and b.file.len() == 54 + 4 * 32 * 16
		and pixel_of(b, 0, 0) == [0, 0, 255] and pixel_of(b, 15, 15) == [0, 0, 255] and pixel_of(b, 16, 0) == [236, 236, 236] and pixel_of(b, 24, 0) == [204, 204, 204]
}

# Black and white columns become grey.
expect {
	row = [0, 0, 0, 255, 255, 255, 255, 255]
	b = Bitmap.of_picture({ width: 4, height: 2, rgba: row.concat(row).concat(row).concat(row) }, 2)
	(b.width, b.height) == (2, 1) and pixel_of(b, 1, 0) == [127, 127, 127]
}

expect [0, 64, 128, 192, 255].map(ink) == [0, 0, 128, 255, 255]

# Two lines of a sheet, the second one shorter.
expect {
	b = Bitmap.of_text([{ width: 2, distances: [255, 0, 255, 9], lines: [{ x: 0, y: 0, w: 2, h: 1 }, { x: 0, y: 1, w: 1, h: 1 }] }])
	(b.width, b.height) == (2, 2) and [pixel_of(b, 0, 0), pixel_of(b, 1, 0), pixel_of(b, 0, 1), pixel_of(b, 1, 1)] == [[0, 0, 0], [255, 255, 255], [0, 0, 0], [255, 255, 255]]
}
